extends Reference

# How often and when each map was played, for sorting the map list.
# Kept in user://play_stats.json. The first time, it is worked out from the recorded replays.

const PATH = "user://play_stats.json"
const KEY = "play_stats"

# id -> {plays, last (unix time)}
static func all() -> Dictionary:
	if Globals.has_meta(KEY): return Globals.get_meta(KEY)
	var stats:Dictionary = {}
	var file:File = File.new()
	if file.open(Globals.p(PATH), File.READ) == OK:
		var json:JSONParseResult = JSON.parse(file.get_as_text())
		file.close()
		if json.error == OK and json.result is Dictionary: stats = json.result
	else:
		stats = _from_replays()
		_save(stats)
	Globals.set_meta(KEY, stats)
	return stats

static func plays(id:String) -> int:
	return int(all().get(id, {}).get("plays", 0))

static func last_played(id:String) -> int:
	return int(all().get(id, {}).get("last", 0))

static func record(id:String):
	var stats:Dictionary = all()
	var entry:Dictionary = stats.get(id, {plays = 0, last = 0})
	entry.plays = int(entry.plays) + 1
	entry.last = OS.get_unix_time()
	stats[id] = entry
	_save(stats)

static func _save(stats:Dictionary):
	var file:File = File.new()
	if file.open(Globals.p(PATH), File.WRITE) != OK: return
	file.store_string(JSON.print(stats))
	file.close()

# Replays are named "<map id>.<year>-<month>-<day>_<hour>-<minute>-<second>.sspre", in local time
static func _from_replays() -> Dictionary:
	var stats:Dictionary = {}
	var regex:RegEx = RegEx.new()
	regex.compile("^(.+)\\.(\\d+)-(\\d+)-(\\d+)_(\\d+)-(\\d+)-(\\d+)\\.sspre$")
	var bias:int = OS.get_time_zone_info().bias * 60
	var dir:Directory = Directory.new()
	if dir.open(Globals.p("user://replays")) != OK: return stats
	dir.list_dir_begin(true, true)
	var name:String = dir.get_next()
	while name != "":
		var found:RegExMatch = regex.search(name)
		if found:
			var time:int = OS.get_unix_time_from_datetime({
				year = int(found.get_string(2)), month = int(found.get_string(3)), day = int(found.get_string(4)),
				hour = int(found.get_string(5)), minute = int(found.get_string(6)), second = int(found.get_string(7))
			}) - bias
			var entry:Dictionary = stats.get(found.get_string(1), {plays = 0, last = 0})
			entry.plays += 1
			entry.last = max(entry.last, time)
			stats[found.get_string(1)] = entry
		name = dir.get_next()
	dir.list_dir_end()
	return stats
