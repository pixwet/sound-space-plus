extends Reference

# Reads the map formats that are ZIP archives:
# .rhm (rhythia.com): "map" (JSON), "audio" and, optionally, "cover"
# .phxm (Rhythia rewrite): "metadata.json", "objects.phxmo" (notes), "audio.mp3"/"audio.ogg" and, optionally, "cover.png"
# Rhythia Plus keeps its maps as folders with the files of a .phxm, which can be read as well.
# Maps are loaded as MAP_RAW songs; call convert_to_sspm() on the result to store them.

const MAX_MAP_SIZE = 64 * 1024 * 1024
const MAX_ENTRY_SIZE = 512 * 1024 * 1024
const MAX_COORD = 1000.0

# Returns a Song, or a String describing what went wrong.
# The audio is written to audio_path, which has to stay around until the song is converted.
static func load_song(path:String, audio_path:String):
	var file:File = File.new()
	var entries
	if Directory.new().dir_exists(path): entries = _list_folder(path)
	elif file.open(path, File.READ) != OK: return "Could not open the file"
	else: entries = _read_entries(file)
	var info = entries
	if !(entries is String):
		if entries.has("objects.phxmo"): info = _read_phxm(file, entries)
		elif entries.has("map"): info = _read_rhm(file, entries)
		else: info = "Not a map (no map data inside)"
	file.close()
	if info is String: return info
	
	if info.audio == null: return "The map has no audio"
	if Globals.audioLoader.get_format(info.audio) == "unknown": return "The map's audio format is not supported"
	if info.notes.size() == 0: return "The map has no notes"
	info.notes.sort_custom(NoteSorter, "compare")
	
	if file.open(audio_path, File.WRITE) != OK: return "Could not write the map's audio"
	file.store_buffer(info.audio)
	file.close()
	
	var title:String = info.title if info.title != "" else path.get_file().get_basename()
	var mappers:PoolStringArray = PoolStringArray()
	if info.mappers is Array:
		for m in info.mappers:
			if m is String and m.strip_edges() != "": mappers.append(_one_line(m))
	if mappers.size() == 0: mappers.append("Unknown")
	
	var creator:String = mappers.join(" & ")
	var song:Song = Song.new(make_id(creator + "_" + title), title, creator)
	song.songType = Globals.MAP_RAW
	song.musicFile = audio_path
	song.notes = info.notes
	song.note_count = info.notes.size()
	song.last_ms = info.notes[-1][2]
	
	# 0 is "N/A" in these formats and -1 is "N/A" in the game
	if typeof(info.difficulty) == TYPE_REAL:
		song.difficulty = int(clamp(info.difficulty - 1, Globals.DIFF_UNKNOWN, Globals.DIFF_AMOGUS))
	if info.difficulty_name != "": song.custom_data = {difficulty_name = info.difficulty_name}
	
	if info.cover != null and Globals.imageLoader.get_format(info.cover) != "unknown":
		var cover:Texture = Globals.imageLoader.load_buffer(info.cover)
		if cover and cover.get_width() > 0 and cover.get_height() > 0:
			song.cover = cover
			song.has_cover = true
	
	return song

# Returns only the audio of a map, or null if it has none
static func load_audio(path:String):
	var file:File = File.new()
	if file.open(path, File.READ) != OK: return null
	var audio = null
	var entries = _read_entries(file)
	if entries is Dictionary:
		var names:Array = ["audio", "audio.mp3", "audio.ogg"]
		if entries.has("map") and !entries.has("audio"):
			var data = _read_json(file, entries, "map")
			if data != null: names = [_text(data, "AudioFileName")]
		for name in names:
			audio = _read_entry(file, entries, name, MAX_ENTRY_SIZE)
			if audio != null: break
	file.close()
	return audio

static func _read_rhm(file:File, entries:Dictionary):
	var data = _read_json(file, entries, "map")
	if data == null: return "Not a valid .rhm (map data is damaged)"
	
	var audio = _read_entry(file, entries, "audio", MAX_ENTRY_SIZE)
	if audio == null: audio = _read_entry(file, entries, _text(data, "AudioFileName"), MAX_ENTRY_SIZE)
	var cover = _read_entry(file, entries, "cover", MAX_ENTRY_SIZE)
	if cover == null: cover = _read_entry(file, entries, _text(data, "ImagePath"), MAX_ENTRY_SIZE)
	
	var notes:Array = []
	if data.get("Notes") is Array:
		for n in data.Notes:
			if !(n is Dictionary): continue
			var time = n.get("Time")
			var x = n.get("X")
			var y = n.get("Y")
			if typeof(time) == TYPE_REAL and typeof(x) == TYPE_REAL and typeof(y) == TYPE_REAL:
				_add_note(notes, x, y, time)
	
	var title:String = _text(data, "Title")
	return {
		title = title if title != "" else _text(data, "SongName"),
		mappers = data.get("Mappers"),
		difficulty = data.get("Difficulty"),
		difficulty_name = _text(data, "CustomDifficultyName"),
		notes = notes, audio = audio, cover = cover
	}

static func _read_phxm(file:File, entries:Dictionary):
	var data = _read_json(file, entries, "metadata.json")
	var objects = _read_entry(file, entries, "objects.phxmo", MAX_MAP_SIZE)
	if data == null or objects == null: return "Not a valid .phxm (map data is missing or damaged)"
	
	# uint32 object type count, uint32 note count, then the notes. The other object types aren't used by any map.
	var buffer:StreamPeerBuffer = StreamPeerBuffer.new()
	buffer.data_array = objects
	if buffer.get_size() < 8: return "Not a valid .phxm (notes are damaged)"
	buffer.seek(4)
	var count:int = buffer.get_u32()
	if count * 7 > buffer.get_available_bytes(): return "Not a valid .phxm (notes are damaged)"
	var notes:Array = []
	for _i in range(count):
		if buffer.get_available_bytes() < 7: return "Not a valid .phxm (notes are damaged)"
		var time:int = buffer.get_u32()
		var x:float
		var y:float
		if buffer.get_u8() != 0:
			if buffer.get_available_bytes() < 8: return "Not a valid .phxm (notes are damaged)"
			x = buffer.get_float()
			y = buffer.get_float()
		else:
			x = buffer.get_u8() - 1
			y = buffer.get_u8() - 1
		# The grid is centered on 0 with Y going up; the game's starts at 0 with Y going down
		_add_note(notes, x + 1, 1 - y, time)
	
	var artist:String = _text(data, "Artist")
	var title:String = _text(data, "Title")
	var extension:String = _text(data, "AudioExt")
	return {
		title = "%s - %s" % [artist, title] if artist != "" and title != "" else title,
		mappers = data.get("Mappers"),
		difficulty = data.get("Difficulty"),
		difficulty_name = _text(data, "DifficultyName"),
		notes = notes,
		audio = _read_entry(file, entries, "audio." + extension, MAX_ENTRY_SIZE),
		cover = _read_entry(file, entries, "cover.png", MAX_ENTRY_SIZE)
	}

static func _add_note(notes:Array, x:float, y:float, time:float):
	if is_nan(x) or is_nan(y) or abs(x) > MAX_COORD or abs(y) > MAX_COORD: return
	if time < 0 or time > 0x7fffffff: return
	# "+ 0.0" turns the -0 these files are full of into 0
	notes.append([x + 0.0, y + 0.0, time])

static func _read_json(file:File, entries:Dictionary, name:String):
	var bytes = _read_entry(file, entries, name, MAX_MAP_SIZE)
	if bytes == null: return null
	var parsed:JSONParseResult = JSON.parse(bytes.get_string_from_utf8().trim_prefix(char(0xfeff)))
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else null

# Ids are used as file names, so only keep characters that are safe everywhere
static func make_id(text:String) -> String:
	var allowed:String = "abcdefghijklmnopqrstuvwxyz0123456789-"
	var out:String = ""
	for c in text.to_lower():
		if allowed.find(c) != -1: out += c
		elif out != "" and !out.ends_with("_"): out += "_"
	out = out.left(100).trim_suffix("_")
	if out == "": out = "map_" + text.md5_text().left(12)
	return out

static func _one_line(text:String) -> String:
	return text.replace("\r", " ").replace("\n", " ").strip_edges()

static func _text(data:Dictionary, key:String) -> String:
	var value = data.get(key)
	return _one_line(value) if value is String else ""

class NoteSorter:
	static func compare(a, b):
		if a[2] != b[2]: return a[2] < b[2]
		if a[1] != b[1]: return a[1] < b[1]
		return a[0] < b[0]

# The same as _read_entries(), but for a folder: every entry is the path of a file
static func _list_folder(path:String) -> Dictionary:
	var entries:Dictionary = {}
	var dir:Directory = Directory.new()
	if dir.open(path) != OK: return entries
	dir.list_dir_begin(true, true)
	var name:String = dir.get_next()
	while name != "":
		if !dir.current_is_dir(): entries[name] = path.plus_file(name)
		name = dir.get_next()
	dir.list_dir_end()
	return entries

# ZIP reading: Godot 3 can't open archives on its own

static func _read_entries(file:File):
	var length:int = file.get_len()
	if length < 22: return "Not a map (file is too small)"
	
	# The end record sits in the last 22 bytes, unless the archive has a comment
	var tail_start:int = int(max(0, length - 22 - 0xffff))
	file.seek(length - 22)
	var end:int = length - 22
	if file.get_32() != 0x06054b50:
		file.seek(tail_start)
		var tail:PoolByteArray = file.get_buffer(length - tail_start)
		end = -1
		for i in range(tail.size() - 22, -1, -1):
			if tail[i] == 0x50 and tail[i+1] == 0x4b and tail[i+2] == 5 and tail[i+3] == 6:
				end = tail_start + i
				break
		if end == -1: return "Not a map (not a ZIP archive)"
	
	file.seek(end + 10)
	var count:int = file.get_16()
	file.seek(end + 16)
	var position:int = file.get_32()
	
	var entries:Dictionary = {}
	for _i in range(count):
		if position + 46 > length: return "The map file is damaged"
		file.seek(position)
		if file.get_32() != 0x02014b50: return "The map file is damaged"
		file.seek(position + 8)
		var flags:int = file.get_16()
		var method:int = file.get_16()
		file.seek(position + 16)
		var crc:int = file.get_32()
		var packed:int = file.get_32()
		var size:int = file.get_32()
		var name_length:int = file.get_16()
		var extra_length:int = file.get_16()
		var comment_length:int = file.get_16()
		file.seek(position + 42)
		var offset:int = file.get_32()
		var name:String = file.get_buffer(name_length).get_string_from_utf8()
		entries[name] = {
			encrypted = (flags & 1) == 1,
			method = method, crc = crc, packed = packed, size = size, offset = offset
		}
		position += 46 + name_length + extra_length + comment_length
	return entries

# Returns the entry's bytes, or null if it's missing or unreadable
static func _read_entry(file:File, entries:Dictionary, name:String, max_size:int):
	if name == "" or !entries.has(name): return null
	if entries[name] is String:
		var single:File = File.new()
		if single.open(entries[name], File.READ) != OK: return null
		var size:int = single.get_len()
		var content = single.get_buffer(size) if size > 0 and size <= max_size else null
		single.close()
		return content
	var e:Dictionary = entries[name]
	if e.encrypted or e.size == 0 or e.size > max_size: return null
	if e.offset + 30 + e.packed > file.get_len(): return null
	
	file.seek(e.offset)
	if file.get_32() != 0x04034b50: return null
	file.seek(e.offset + 26)
	var name_length:int = file.get_16()
	var extra_length:int = file.get_16()
	file.seek(e.offset + 30 + name_length + extra_length)
	var data:PoolByteArray = file.get_buffer(e.packed)
	if data.size() != e.packed: return null
	
	if e.method == 0: return data
	if e.method != 8: return null
	
	# Godot only inflates complete streams, so wrap the raw data as gzip.
	# The archive has the checksum gzip needs, which means damaged files are caught too.
	var gzip:PoolByteArray = PoolByteArray([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])
	gzip.append_array(data)
	for value in [e.crc, e.size]:
		for shift in [0, 8, 16, 24]: gzip.append((value >> shift) & 0xff)
	var out:PoolByteArray = gzip.decompress(e.size, File.COMPRESSION_GZIP)
	return out if out.size() == e.size else null
