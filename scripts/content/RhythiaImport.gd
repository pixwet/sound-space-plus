extends Node

# Brings maps, replays and settings over from Rhythia Plus, or from the original Rhythia, which stores them the same way.
# Nothing in the other game's folder is changed.

signal progress(text, done, total)
signal finished(result)

const MapInstaller = preload("res://scripts/content/MapInstaller.gd")
const RhythiaReplay = preload("res://scripts/content/RhythiaReplay.gd")

const FOLDERS = [["RhythiaPlus", "Rhythia Plus"], ["Rhythia", "Rhythia"]]
const MAPS_PATH = "user://rhythia_import.json"
const SETTINGS_PATH = "user://rhythia_import_settings.tmp"
const BACKUP_PROFILE = "before_import"
const MAP_EXTENSIONS = ["phxm", "rhm", "sspm"]

# Their settings that only have another name here
const SAME_SETTINGS = {
	AbsoluteSensitivity = "absolute_scale", AbsoluteInput = "absolute_mode", CursorDrift = "enable_drift_cursor",
	ApproachRate = "approach_rate", ApproachDistance = "spawn_distance", Pushback = "do_note_pushback", FoV = "fov",
	NoteOpacity = "note_opacity", CursorScale = "cursor_scale", CursorRotation = "cursor_spin", CursorTrail = "cursor_trail",
	TrailTime = "trail_time", SimpleHUD = "simple_hud", HitPopups = "score_popup", MissPopups = "show_miss_effect",
	EnableHitSound = "play_hit_snd", EnableMissSound = "play_miss_snd", EnableMenuMusic = "play_menu_music",
	AutoplayJukebox = "auto_preview_song", LocalOffset = "music_offset", RecordReplays = "record_replays",
	PitchLock = "retain_song_pitch", AutoRestartOnDeath = "restart_on_death", HalfGhost = "half_ghost", HighlightNextNote = "highlight_next_note", Fullscreen = "window_fullscreen"
}
# Their bundled meshes exist here as well
const MESHES = {square = "ssp_square", squircle = "ssp_rounded", cube = "ssp_block", plane = "ssp_realplane"}

var folder:String = ""
var cancelled:bool = false
var map_ids:Dictionary = {} # Map folder -> [song id, when the map was changed]
var date_regex:RegEx = RegEx.new()

func _init():
	date_regex.compile("(\\d{4})-(\\d\\d)-(\\d\\d)T(\\d\\d)[:_](\\d\\d)[:_](\\d\\d)")

# --- Finding the data

# Returns [folder, name of the game], or null
static func find_folder():
	var data_dir:String = OS.get_user_data_dir().get_base_dir()
	for f in FOLDERS:
		var path:String = _follow_pointer(data_dir.plus_file(f[0]))
		if has_data(path): return [path, f[1]]
	return null

# The other game can keep its data somewhere else and leave a note where that is
static func _follow_pointer(path:String) -> String:
	var file:File = File.new()
	if file.open(path.plus_file("user_folder_path.txt"), File.READ) != OK: return path
	var text:String = file.get_as_text()
	file.close()
	for line in text.split("\n"):
		if !line.begins_with("CurrentDir:"): continue
		var moved:String = line.trim_prefix("CurrentDir:").strip_edges().replace("\\", "/")
		if moved != "" and Directory.new().dir_exists(moved): return moved
	return path

static func has_data(path:String) -> bool:
	var dir:Directory = Directory.new()
	return path != "" and (dir.dir_exists(path.plus_file("profiles")) or dir.dir_exists(path.plus_file("replays")))

static func list_maps(path:String) -> Array:
	var found:Array = []
	var pending:Array = [path.plus_file("maps")]
	while pending.size() != 0:
		var current:String = pending.pop_back()
		for name in _list(current, true):
			var sub:String = current.plus_file(name)
			if File.new().file_exists(sub.plus_file("metadata.json")): found.append(sub)
			else: pending.append(sub)
		for name in _list(current, false):
			if name.get_extension().to_lower() in MAP_EXTENSIONS: found.append(current.plus_file(name))
	return found

static func list_replays(path:String) -> Array:
	var found:Array = []
	for name in _list(path.plus_file("replays"), false):
		if name.get_extension().to_lower() == "phxr": found.append(path.plus_file("replays").plus_file(name))
	return found

static func _list(path:String, folders:bool) -> Array:
	var names:Array = []
	var dir:Directory = Directory.new()
	if dir.open(path) != OK: return names
	dir.list_dir_begin(true, true)
	var name:String = dir.get_next()
	while name != "":
		# Names starting with a dot belong to unfinished imports
		if dir.current_is_dir() == folders and !name.begins_with("."): names.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	names.sort()
	return names

# --- Maps and replays

func cancel():
	cancelled = true

# Emits finished with what was done
func import_content(from:String):
	folder = from
	cancelled = false
	var result:Dictionary = {maps = 0, known_maps = 0, failed_maps = 0, replays = 0, known_replays = 0, empty_replays = 0, failed_replays = 0}
	var saved = _read_json(Globals.p(MAPS_PATH))
	map_ids = saved if saved != null else {}
	
	var maps:Array = list_maps(folder)
	for i in range(maps.size()):
		if cancelled: break
		emit_signal("progress", "Maps", i, maps.size())
		yield(get_tree(), "idle_frame")
		_import_map(maps[i], result)
	_save_map_ids()
	
	var replays:Array = list_replays(folder)
	for i in range(replays.size()):
		if cancelled: break
		emit_signal("progress", "Replays", i, replays.size())
		yield(get_tree(), "idle_frame")
		_import_replay(replays[i], result)
	yield(get_tree(), "idle_frame")
	emit_signal("finished", result)

func _import_map(path:String, result:Dictionary):
	var name:String = path.get_file()
	if name.get_extension().to_lower() in MAP_EXTENSIONS: name = name.get_basename()
	var changed:int = _changed(path)
	if map_ids.has(name) and map_ids[name] is Array and int(map_ids[name][1]) == changed and _song(map_ids[name][0]):
		result.known_maps += 1
		return
	var known:int = Rhythia.registry_song.items.size()
	var was_online = Rhythia.registry_song.idx_id.find(name)
	if was_online != -1: was_online = Rhythia.registry_song.items[was_online].is_online
	else: was_online = false
	var song = MapInstaller.install(path, name)
	if song is String:
		print("[Import] %s: %s" % [path, song])
		result.failed_maps += 1
		return
	map_ids[name] = [song.id, changed]
	if song != Rhythia.selected_song: song.discard_notes() # There can be hundreds of maps
	if was_online or Rhythia.registry_song.items.size() > known: result.maps += 1
	else: result.known_maps += 1

func _changed(path:String) -> int:
	var file:File = File.new()
	if file.file_exists(path): return file.get_modified_time(path)
	return int(max(file.get_modified_time(path.plus_file("metadata.json")), file.get_modified_time(path.plus_file("objects.phxmo"))))

func _song(id:String):
	var i:int = Rhythia.registry_song.idx_id.find(id)
	if i == -1 or Rhythia.registry_song.items[i].is_online: return null
	return Rhythia.registry_song.items[i]

func _import_replay(path:String, result:Dictionary):
	var replay = RhythiaReplay.read(path)
	if replay is String:
		if replay == RhythiaReplay.EMPTY: result.empty_replays += 1
		else:
			print("[Import] %s: %s" % [path, replay])
			result.failed_replays += 1
		return
	var song = _song(map_ids[replay.map][0]) if map_ids.has(replay.map) else _song(replay.map)
	if !song:
		print("[Import] %s: the map isn't installed" % path)
		result.failed_replays += 1
		return
	var date:Dictionary = _replay_date(path)
	if File.new().file_exists(RhythiaReplay.path_for(song, date)):
		result.known_replays += 1
		return
	var error:String = RhythiaReplay.convert_for(replay, song, date)
	if error == "": result.replays += 1
	else:
		print("[Import] %s: %s" % [path, error])
		result.failed_replays += 1

# In local time, like this game's replays. The other game names them in UTC.
func _replay_date(path:String) -> Dictionary:
	var seconds:int = File.new().get_modified_time(path)
	var found:Array = date_regex.search_all(path.get_file())
	if found.size() != 0:
		var parts:Dictionary = {}
		var names:Array = ["year", "month", "day", "hour", "minute", "second"]
		for i in range(names.size()): parts[names[i]] = int(found[-1].get_string(i + 1))
		seconds = OS.get_unix_time_from_datetime(parts)
	return OS.get_datetime_from_unix_time(seconds + OS.get_time_zone_info().bias * 60)

func _save_map_ids():
	var file:File = File.new()
	if file.open(Globals.p(MAPS_PATH), File.WRITE) != OK: return
	file.store_string(JSON.print(map_ids))
	file.close()

# --- Settings

# Copies note colors and meshes, then applies the settings. The current ones stay as a profile.
# The menu has to be loaded again right after, as its boxes still hold the old values.
func import_settings(from:String) -> bool:
	folder = from
	var profile = _read_profile()
	if profile == null: return false
	_import_colorsets()
	_import_meshes()
	var settings:Dictionary = convert_settings(profile)
	
	Rhythia.save_settings()
	var dir:Directory = Directory.new()
	var backup:String = Globals.p("user://%s.settings.json")
	var n:int = 1
	var name:String = BACKUP_PROFILE
	while dir.file_exists(backup % name):
		n += 1
		name = "%s_%d" % [BACKUP_PROFILE, n]
	if dir.copy(Globals.p("user://settings.json"), backup % name) != OK: return false
	
	# Settings that aren't in the file stay as they are
	var file:File = File.new()
	if file.open(Globals.p(SETTINGS_PATH), File.WRITE) != OK: return false
	file.store_string(JSON.print(settings))
	file.close()
	Rhythia.load_saved_settings(Globals.p(SETTINGS_PATH))
	dir.remove(Globals.p(SETTINGS_PATH))
	Rhythia.save_settings()
	return true

func _read_profile():
	var name:String = "default"
	var file:File = File.new()
	if file.open(folder.plus_file("current_profile.txt"), File.READ) == OK:
		name = file.get_as_text().strip_edges()
		file.close()
	var profile = _read_json(folder.plus_file("profiles").plus_file(name + ".json"))
	return profile if profile != null else _read_json(folder.plus_file("profiles/default.json"))

# Returns the settings in the format of settings.json
func convert_settings(profile:Dictionary) -> Dictionary:
	var out:Dictionary = {}
	for key in SAME_SETTINGS:
		var value = profile.get(key)
		if typeof(value) == TYPE_BOOL or typeof(value) == TYPE_REAL: out[SAME_SETTINGS[key]] = value
	
	var fov:float = _number(profile, "FoV", 70)
	if fov <= 0: fov = 70
	# Their sensitivity follows the field of view
	if _has(profile, "Sensitivity"): out.sensitivity = stepify(profile.Sensitivity / 2.16 * fov / 70, 0.001)
	if _has(profile, "CameraParallax"): out.parallax = stepify(profile.CameraParallax / 0.025, 0.01)
	if _has(profile, "NoteSize"): out.note_size = stepify(profile.NoteSize / 0.875, 0.001)
	if _has(profile, "FadeIn"): out.fade_length = clamp(profile.FadeIn / 100, 0, 1)
	if _number(profile, "TrailTime", 1) <= 0: out.erase("trail_time")
	if _number(profile, "TrailDetail", 0) >= 10: out.trail_detail = int(profile.TrailDetail) # Was something else in old versions
	if profile.get("WindowMode") is String: out.window_fullscreen = profile.WindowMode != "Windowed"
	if profile.get("LockFPS") == false: out.target_fps = 0
	elif profile.get("LockFPS") == true: out.target_fps = int(_number(profile, "FPS", 0))
	if profile.get("NextNoteColor") is String and profile.NextNoteColor.is_valid_html_color():
		out.next_note_color = profile.NextNoteColor.trim_prefix("#").left(6) # Leaves out the alpha
	if _has(profile, "FovKick"):
		out.hit_fov = profile.FovKick > 0
		if out.hit_fov:
			out.hit_fov_additive = true
			out.hit_fov_exponential = false
			out.hit_fov_amplifier = profile.FovKick
	if _has(profile, "VolumeMaster"): _convert_volume(profile, out)
	
	if profile.get("NoteColors") is String:
		var id:String = _colorset_id(profile.NoteColors + ".txt")
		if Rhythia.registry_colorset.idx_id.has(id): out.selected_colorset = id
	if profile.get("NoteMesh") is String:
		var id:String = MESHES.get(profile.NoteMesh, _mesh_id(profile.NoteMesh + ".obj"))
		if Rhythia.registry_mesh.idx_id.has(id): out.selected_mesh = id
	return out

# They mix the master volume into every other one, here it is applied on top
func _convert_volume(profile:Dictionary, out:Dictionary):
	var channels:Dictionary = {
		music_volume = ["VolumeMusic", 70], hit_volume = ["VolumeHitSound", 80], miss_volume = ["VolumeMissSound", 80],
		fail_volume = ["VolumeSFX", 80], pb_volume = ["VolumeSFX", 80]
	}
	var loudness:Dictionary = {}
	var master:float = AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Master"))
	for c in channels:
		var volume:float = clamp(_number(profile, channels[c][0], 50) / 100, 0, 1)
		var all:float = clamp(profile.VolumeMaster / 100, 0, 1)
		loudness[c] = -80 + channels[c][1] * pow(volume, 0.1) * pow(all, 0.1) if volume > 0 and all > 0 else -80
		master = max(master, loudness[c]) # Keeps every channel at 100% or less
	out.master_volume = master
	for c in loudness: out[c] = max(loudness[c] - master, -80)

func _import_colorsets():
	for name in _list(folder.plus_file("colorsets"), false):
		if name.get_extension().to_lower() != "txt" or name == "default.txt": continue
		var target:String = Rhythia.user_colorset_dir.plus_file(name)
		var file:File = File.new()
		if !file.file_exists(target):
			if file.open(folder.plus_file("colorsets").plus_file(name), File.READ) != OK: continue
			var text:String = file.get_as_text()
			file.close()
			var lines:PoolStringArray = PoolStringArray()
			for part in text.replace(",", "\n").split("\n", false):
				var color:String = part.strip_edges().trim_prefix("#")
				if !color.is_valid_html_color(): continue
				if color.length() == 8: color = color.substr(6, 2) + color.left(6) # Alpha comes first in this engine
				lines.append(color)
			if lines.size() == 0 or file.open(target, File.WRITE) != OK: continue
			file.store_string(lines.join("\n"))
			file.close()
		Rhythia.load_color_txt(target, _colorset_id(name))

func _import_meshes():
	var dir:Directory = Directory.new()
	for name in _list(folder.plus_file("meshes"), false):
		if name.get_extension().to_lower() != "obj" or MESHES.has(name.get_basename()): continue
		var target:String = Rhythia.user_mesh_dir.plus_file(name)
		if dir.file_exists(target): continue
		if dir.copy(folder.plus_file("meshes").plus_file(name), target) != OK: continue
		Rhythia.registry_mesh.add_item(NoteMesh.new(_mesh_id(name), name.get_basename() + " (custom)", target, "???"))

# The ids these files get when the game loads them
static func _colorset_id(name:String) -> String:
	return "custom_" + name.to_lower().md5_text()

static func _mesh_id(name:String) -> String:
	return "ugc_" + name.to_lower().replace(" ", "_")

static func _has(data:Dictionary, key:String) -> bool:
	return typeof(data.get(key)) == TYPE_REAL

static func _number(data:Dictionary, key:String, default:float) -> float:
	return data[key] if _has(data, key) else default

static func _read_json(path:String):
	var file:File = File.new()
	if file.open(path, File.READ) != OK: return null
	var json:JSONParseResult = JSON.parse(file.get_as_text())
	file.close()
	return json.result if json.error == OK and json.result is Dictionary else null
