extends Reference

# Puts .sspm, .rhm and .phxm files into the map folder and registers them

const MapArchiveReader = preload("res://scripts/content/MapArchiveReader.gd")
# Formats this game can't play directly and converts to .sspm ("rhxm" is a common misspelling)
const ARCHIVE_EXTENSIONS = ["rhm", "phxm", "rhxm"]

# Returns the registered Song, or a String describing what went wrong.
# A map that is already installed is returned as is. New maps get the preferred id, if it can be used.
static func install(path:String, preferred_id:String=""):
	var copy:bool = false
	var temp_audio:String = Globals.p("user://map_install.audio")
	var song
	if is_archive(path) or Directory.new().dir_exists(path):
		song = MapArchiveReader.load_song(path, temp_audio)
		if song is String: return song
	else:
		song = Song.new()
		var result = song.load_from_sspm(path)
		if result is String: return result
		if result == null or song.is_broken: return "The map's audio is missing or damaged"
		# The id becomes a file name, so never use one that isn't valid
		if !song.is_valid_id(song.id): song.id = MapArchiveReader.make_id(song.id)
		else: copy = song.songType == Globals.MAP_SSPM2
	
	var dir:Directory = Directory.new()
	if preferred_id != "" and preferred_id != song.id and song.is_valid_id(preferred_id):
		var existing = _find(song.id)
		if existing and !existing.is_online and _same_map(existing, song):
			dir.remove(temp_audio)
			return existing
		song.id = preferred_id
		copy = false
	var base_id:String = song.id
	var n:int = 1
	while true:
		var existing = _find(song.id)
		if existing and !existing.is_online:
			if _same_map(existing, song):
				dir.remove(temp_audio)
				return existing
		elif !dir.file_exists(Globals.p("user://maps/%s.sspm") % song.id):
			break
		n += 1
		song.id = "%s_%s" % [base_id, n]
	
	if copy and song.id == base_id: # Already in the right format
		var target:String = Globals.p("user://maps/%s.sspm") % song.id
		var err:int = dir.copy(path, target)
		if err != OK: return "Could not copy the map (%s)" % err
		song.load_from_sspm(target)
	else:
		var result = song.convert_to_sspm()
		dir.remove(temp_audio)
		if result != "Converted!": return result
	
	# The built-in map database can list the same map; that entry becomes the installed one
	var listed = _find(song.id)
	if listed:
		listed.load_from_sspm(song.filePath)
		return listed
	Rhythia.registry_song.add_item(song)
	return song

# Returns the audio of a map file that isn't installed, or null if it can't be read
static func read_audio(path:String):
	if is_archive(path): return MapArchiveReader.load_audio(path)
	var song:Song = Song.new()
	if !(song.load_from_sspm(path) is Song) or song.is_broken: return null
	return song.get_music_buffer()

# The extension isn't always right, so go by the content
static func is_archive(path:String) -> bool:
	var file:File = File.new()
	if file.open(path, File.READ) != OK: return false
	var magic:PoolByteArray = file.get_buffer(4)
	file.close()
	return magic == PoolByteArray([0x50, 0x4b, 0x03, 0x04])

static func _find(id:String):
	var i:int = Rhythia.registry_song.idx_id.find(id)
	return Rhythia.registry_song.items[i] if i != -1 else null

static func _same_map(a:Song, b:Song) -> bool:
	return a.note_count == b.note_count and a.difficulty == b.difficulty and abs(a.last_ms - b.last_ms) < 2
