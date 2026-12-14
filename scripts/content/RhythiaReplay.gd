extends Reference

# Converts replays of Rhythia and Rhythia Plus (.phxr, versions 1 and 2) to this game's .sspre

const HASH_SIZE = 32
const FRAME_SIZE = 12
const MODS = {
	NoFail = "m_nofail", Ghost = "m_ghost", Chaos = "m_chaos", Earthquake = "m_earthquake", Flashlight = "m_flashlight",
	Hardrock = "m_hardrock", SuddenDeath = "m_sd", HFlip = "m_mirror_x", VFlip = "m_mirror_y"
}
# These change which notes there are or who played, so the recording can't be shown here
const UNSUPPORTED_MODS = ["Autoplay", "Reverse"]
const STATUS_PASSED = 0
const EMPTY = "The replay has no notes" # Left before the first one

# Returns a Dictionary, or a String describing what went wrong
static func read(path:String):
	var file:File = File.new()
	if file.open(path, File.READ) != OK: return "Could not open the replay"
	var size:int = file.get_len() - HASH_SIZE
	if size < 100:
		file.close()
		return "The replay is damaged"
	var content:PoolByteArray = file.get_buffer(size)
	var expected:PoolByteArray = file.get_buffer(HASH_SIZE)
	file.close()
	var hashing:HashingContext = HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(content)
	if hashing.finish() != expected: return "The replay is damaged"
	
	var data:StreamPeerBuffer = StreamPeerBuffer.new()
	data.data_array = content
	if data.get_data(4)[1] != PoolByteArray([0x70, 0x68, 0x78, 0x72]): return "Not a replay"
	var version:int = data.get_u8()
	if version != 1 and version != 2: return "The replay's version is not supported"
	
	var r:Dictionary = {}
	r.speed = data.get_double()
	r.start_from = data.get_double()
	r.approach_rate = data.get_double()
	r.approach_distance = data.get_double()
	r.fade_in = data.get_double()
	data.get_16() # Fade out, pushback
	r.parallax = data.get_double()
	r.fov = data.get_double()
	data.get_double() # Note size
	data.get_double() # Sensitivity
	r.status = data.get_u8()
	if !(r.speed > 0): return "The replay is damaged"
	
	var strings:Array = []
	for i in range(3):
		if i == 2: r.note_count = data.get_64()
		var length:int = data.get_u32()
		if length > data.get_available_bytes(): return "The replay is damaged"
		strings.append("" if length == 0 else data.get_data(length)[1].get_string_from_utf8())
	r.mods = Array(strings[0].split("_", false))
	r.map = strings[1].trim_suffix(".phxm")
	
	var frame_count:int = data.get_64()
	if frame_count < 2: return "The replay has no cursor movement"
	if frame_count > data.get_available_bytes() / FRAME_SIZE: return "The replay is damaged"
	var frames:PoolVector3Array = PoolVector3Array()
	for _i in range(frame_count):
		var time:float = data.get_float()
		var x:float = data.get_float()
		frames.append(Vector3(x, data.get_float(), time))
	r.frames = frames
	
	r.first_note = data.get_64()
	var judged:int = data.get_64()
	if r.first_note < 0 or judged < 0 or r.first_note + judged > r.note_count: return "The replay is damaged"
	if judged > data.get_available_bytes(): return "The replay is damaged"
	if judged == 0: return EMPTY
	var hits:Array = []
	for _i in range(judged): hits.append(data.get_u8() != 255)
	r.hits = hits
	
	var skips:Array = []
	var skip_count:int = data.get_64()
	if skip_count < 0 or skip_count > data.get_available_bytes() / 4: return "The replay is damaged"
	for _i in range(skip_count): skips.append(data.get_float())
	r.skips = skips
	return r

# Where the replay goes. date is in local time, as from OS.get_datetime().
static func path_for(song:Song, date:Dictionary) -> String:
	return Globals.p("user://replays/%s.sspre" % _id(song, date))

static func _id(song:Song, date:Dictionary) -> String:
	return "%s.%s-%s-%s_%s-%s-%s" % [song.id, date.year, date.month, date.day, date.hour, date.minute, date.second]

# Writes the replay for a song. Returns what went wrong, or an empty String.
static func convert_for(r:Dictionary, song:Song, date:Dictionary) -> String:
	if song.note_count != r.note_count: return "The replay is of another version of the map"
	for mod in UNSUPPORTED_MODS:
		if r.mods.has(mod): return "The modifier %s is not supported" % mod
	var file:File = File.new()
	
	# The health rules differ. Without Nofail, a run that went on could end early here.
	var complete:bool = r.first_note + r.hits.size() >= r.note_count
	var died:int = _death(r.hits, r.mods.has("SuddenDeath"))
	var parts:Array = [_speed(r.speed), "hitw:55", "hbox:1.14", "ar:1"]
	if r.start_from > 0: parts.append("so:%f" % r.start_from)
	for mod in r.mods:
		if MODS.has(mod) and !parts.has(MODS[mod]): parts.append(MODS[mod])
	if died != -1 and (died < r.hits.size() - 1 or r.status == STATUS_PASSED) and !parts.has("m_nofail"):
		parts.append("m_nofail")
	parts.sort()
	var gave_up:bool = !(complete and r.status == STATUS_PASSED) and (died == -1 or parts.has("m_nofail"))
	
	if file.open(path_for(song, date), File.WRITE) != OK: return "Could not write the replay"
	file.store_buffer(Replay.file_sig)
	file.store_16(Replay.current_sv)
	file.store_64(0)
	file.store_line("imported")
	file.store_line(_id(song, date))
	file.store_line(PoolStringArray(parts).join(";"))
	file.store_float(r.approach_rate)
	file.store_float(r.approach_distance)
	file.store_float(clamp(r.fade_in / 100, 0, 1))
	file.store_float(r.parallax / 0.025)
	file.store_float(0)
	file.store_float(0)
	file.store_float(r.fov)
	file.store_8(1 if r.mods.has("Spin") else 0)
	file.store_float(0)
	file.store_8(0)
	var counts:int = file.get_position()
	file.store_32(0)
	file.store_32(0)
	
	# Notes before the start of a practice run don't exist in this game, so counting starts after them
	for i in range(r.hits.size()):
		file.store_8(Globals.RS_HIT if r.hits[i] else Globals.RS_MISS)
		file.store_32(i)
	
	# Here time is real time since 3 seconds before the start. Skipped breaks are played in full.
	var start:float = r.start_from - 3000 * r.speed
	var last:int = 0
	var written:int = 0
	for frame in r.frames:
		var time:int = int((frame.z - start) / r.speed)
		if time < last: continue
		last = time
		file.store_8(Globals.RS_CURSOR)
		file.store_32(time)
		# The grid is centered on 0 with Y going up; here it starts at 0 with Y going down
		file.store_float(frame.x + 1)
		file.store_float(1 - frame.y)
		written += 1
	if gave_up:
		# The last misses only count once their hit window is over
		last += 200
		file.store_8(Globals.RS_GIVEUP)
		file.store_32(last)
	file.store_8(Globals.RS_END)
	file.seek(counts)
	file.store_32(last)
	file.store_32(r.hits.size() + written + (2 if gave_up else 1))
	file.close()
	return ""

static func _speed(speed:float) -> String:
	var names:Array = ["s:=", "s:---", "s:--", "s:-", "s:+", "s:++", "s:+++", "", "s:++++"]
	for i in range(names.size()):
		if names[i] != "" and abs(Globals.speed_multi[i] - speed) < 0.0005: return names[i]
	var short:String = "%.2f" % speed
	return "s:c" + (short if abs(float(short) - speed) < 0.0001 else "%.5f" % speed)

# The index of the miss that ends the run with this game's health rules, or -1
static func _death(hits:Array, sudden_death:bool) -> int:
	var most:float = 1.0 if sudden_death else 5.0
	var energy:float = most
	for i in range(hits.size()):
		energy = min(energy + 0.5, most) if hits[i] else energy - 1
		if energy <= 0: return i
	return -1
