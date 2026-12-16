extends Node

# Finds the recorded replays of a song and works out the result of each one.
# Replays only store single hits and misses, so summaries are cached to not read every file again.

signal loaded
signal removed

const CACHE_PATH = "user://replay_cache.json"
const CACHE_VERSION = 2
const FRAME_BUDGET_MS = 8 # Time spent reading per frame, so the menu stays smooth

var song:Song
var attempts:Array = [] # Newest first
var ready:bool = false

var cache:Dictionary = {}
var cache_changed:bool = false
var request:int = 0
var name_regex:RegEx = RegEx.new()

func _init():
	name_regex.compile("^(\\d+)-(\\d+)-(\\d+)_(\\d+)-(\\d+)-(\\d+)\\.sspre$")

func _ready():
	var file:File = File.new()
	if file.open(Globals.p(CACHE_PATH), File.READ) != OK: return
	var json:JSONParseResult = JSON.parse(file.get_as_text())
	file.close()
	if json.error == OK and json.result is Dictionary and json.result.get("version") == CACHE_VERSION:
		if json.result.get("replays") is Dictionary: cache = json.result.replays

func load_song(new_song:Song):
	request += 1
	var this_request:int = request
	song = new_song
	attempts = []
	ready = false
	if !song: return
	
	var found:Array = []
	var prefix:String = song.id + "."
	var folder:String = Globals.p("user://replays")
	var dir:Directory = Directory.new()
	if dir.open(folder) == OK:
		dir.list_dir_begin(true)
		var name:String = dir.get_next()
		while name != "":
			if name.begins_with(prefix):
				var date:RegExMatch = name_regex.search(name.substr(prefix.length()))
				if date: found.append([name, date])
			name = dir.get_next()
		dir.list_dir_end()
	
	var result:Array = []
	var started:int = OS.get_ticks_msec()
	for f in found:
		if OS.get_ticks_msec() - started > FRAME_BUDGET_MS:
			yield(get_tree(), "idle_frame")
			if this_request != request: return # Another song was selected
			started = OS.get_ticks_msec()
		var summary = _summarize(folder.plus_file(f[0]), f[0])
		if summary == null: continue
		var date:Array = []
		for i in range(1, 7): date.append(int(f[1].get_string(i)))
		result.append({
			path = folder.plus_file(f[0]),
			date = "%04d-%02d-%02d %02d:%02d:%02d" % date,
			state = summary.state,
			hits = int(summary.hits),
			misses = int(summary.misses),
			total = int(summary.hits + summary.misses),
			combo = int(summary.combo),
			pauses = int(summary.pauses),
			passed = !summary.giveup and summary.hits + summary.misses >= song.note_count,
			input_flags = int(summary.get("input_flags", 0)),
			input_scale = float(summary.get("input_scale", -1))
		})
	result.sort_custom(self, "_newest_first")
	attempts = result
	ready = true
	_save_cache()
	emit_signal("loaded")

# The replay of the personal best with the current modifiers, or null if it wasn't recorded
func find_best():
	if !ready or !song or song != Rhythia.selected_song: return null
	var pb:Dictionary = Rhythia.get_best()
	if pb.size() == 0: return null
	var state:String = Rhythia.generate_pb_str(true)
	var best = null
	for a in attempts:
		if a.state != state or a.hits != pb.hit_notes or a.total != pb.total_notes: continue
		if a.pauses != pb.pauses or a.passed != pb.has_passed: continue
		if a.combo == pb.max_combo: return a
		if best == null: best = a # Old personal bests have no combo
	return best

# Moves the replay to the system's trash, so it can still be brought back. Returns whether that worked.
func remove(attempt:Dictionary) -> bool:
	if OS.move_to_trash(ProjectSettings.globalize_path(attempt.path)) != OK: return false
	attempts.erase(attempt)
	cache.erase(attempt.path.get_file())
	cache_changed = true
	_save_cache()
	emit_signal("removed")
	return true

# Opens the file manager with the replay selected, or at least its folder
func show_in_file_manager(attempt:Dictionary):
	var path:String = ProjectSettings.globalize_path(attempt.path)
	if OS.has_feature("Windows"):
		OS.execute("explorer.exe", ["/select," + path.replace("/", "\\")], false)
		return
	if OS.has_feature("X11"):
		var uri:String = "file://" + path.percent_encode().replace("%2F", "/")
		var args:Array = [
			"--session", "--dest=org.freedesktop.FileManager1", "--type=method_call", "/org/freedesktop/FileManager1",
			"org.freedesktop.FileManager1.ShowItems", "array:string:" + uri, "string:"
		]
		if OS.execute("dbus-send", args, true) == 0: return
	OS.shell_open(path.get_base_dir())

func watch(attempt:Dictionary):
	var menu:Node = get_viewport().get_node("Menu")
	if menu.black_fade_target: return # Already leaving the menu
	Rhythia.replay = Replay.new()
	Rhythia.replaying = true
	Rhythia.replay_path = attempt.path
	menu.black_fade_target = true
	yield(get_tree().create_timer(0.35), "timeout")
	get_tree().change_scene("res://scenes/loaders/songload.tscn")

func _newest_first(a:Dictionary, b:Dictionary) -> bool:
	return a.date > b.date

func _save_cache():
	if !cache_changed: return
	cache_changed = false
	var file:File = File.new()
	if file.open(Globals.p(CACHE_PATH), File.WRITE) != OK: return
	file.store_string(JSON.print({version = CACHE_VERSION, replays = cache}))
	file.close()

# Returns null for replays that can't be played: damaged, unfinished, or without a single note
func _summarize(path:String, name:String):
	var file:File = File.new()
	if file.open(path, File.READ) != OK: return null
	var size:int = file.get_len()
	var summary = cache.get(name)
	if !(summary is Dictionary) or summary.get("size") != size:
		summary = _read(file, size)
		summary.size = size
		cache[name] = summary
		cache_changed = true
	file.close()
	return summary if summary.get("state") != null else null

func _read(file:File, size:int) -> Dictionary:
	if file.get_buffer(4) != Replay.file_sig: return {}
	var version:int = file.get_16()
	if version < 2 or version > Replay.current_sv: return {}
	var reserved_low:int = file.get_32()
	var input_scale:float = Replay.read_input_scale(reserved_low, file.get_32())
	if version >= 4: file.get_line() # Device id
	file.get_line() # Replay id
	var state:String = file.get_line()
	var position:int = file.get_position()
	if version >= 3: position += 33 # Camera and note settings
	if position + 9 > size: return {}
	file.seek(position)
	var input_flags:int = file.get_8() # What it was played with
	position += 5 # That byte, length
	file.seek(position)
	if file.get_32() == 0: return {} # The game was closed before the attempt ended
	position += 4
	
	var hits:int = 0
	var misses:int = 0
	var streak:int = 0
	var combo:int = 0
	var pauses:int = 0
	var giveup:bool = false
	while position < size:
		file.seek(position)
		var kind:int = file.get_8()
		if kind == Globals.RS_END: break
		position += 5
		if kind == Globals.RS_CURSOR: position += 8
		elif kind == Globals.RS_HIT:
			hits += 1
			streak += 1
			if streak > combo: combo = streak
		elif kind == Globals.RS_MISS:
			misses += 1
			streak = 0
		elif kind == Globals.RS_PAUSE: pauses += 1
		elif kind == Globals.RS_GIVEUP: giveup = true
	if hits + misses == 0: return {}
	return {state = state, hits = hits, misses = misses, combo = combo, pauses = pauses, giveup = giveup, input_flags = input_flags, input_scale = input_scale}
