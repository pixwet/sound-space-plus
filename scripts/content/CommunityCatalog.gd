extends Node

# A local copy of the community server's map list.
# The server can't filter by stars (it has none), so searching happens here instead.

signal progress(loaded, total)
signal updated(moved) # moved: the maps are no longer at the same indexes
signal failed(reason)

const URL = "https://rhythia-api.nyarw.moe"
const CATALOG_PATH = "user://community_maps.json"
const STARS_PATH = "user://rhythia_stars.json"
const VERSION = 1
const PAGE_SIZE = 100 # The most the server gives at once
const REQUESTS = 4
const REFRESH_SECONDS = 1800

enum { ID, RHYTHIA_ID, TITLE, MAPPER, DIFFICULTY, DIFFICULTY_NAME, STATUS, LENGTH, NOTES, CREATED, FLAGS }
enum { HAS_COVER = 1, HAS_CLIP = 2, HAS_AUDIO = 4, NOTABLE = 8 }

var maps:Array = [] # Oldest first, each one an array in the order above
var stars:Array = [] # Same order as maps
var exact_stars:Array = [] # Whether the rating is from rhythia.com and not an estimate
var search_texts:Array = []
var ready:bool = false
var version:int = 0 # Goes up when maps are no longer at the same indexes
var syncing:bool = false
var last_sync:int = -REFRESH_SECONDS

var known_stars:Dictionary = {} # rhythia.com id -> rating
var stars_changed:bool = false # Not saved yet
var stars_learned:bool = false # Not used yet

var thread:Thread = Thread.new()
var id_regex:RegEx = RegEx.new()
var https:Array = []
var pending:Array = [] # Offsets that still have to be fetched
var active:int = 0
var pages:Dictionary = {}
var keep:int = 0 # How many of the maps we have stay
var total:int = 0

func _init():
	# Maps copied from rhythia.com have their id there at the end of their name
	id_regex.compile("(?:^|__)(\\d+)(?:-\\d+)?$")

func _ready():
	pause_mode = PAUSE_MODE_PROCESS
	for _i in range(REQUESTS):
		var http:HTTPRequest = HTTPRequest.new()
		http.timeout = 40
		http.set_meta("offset", -1)
		add_child(http)
		http.connect("request_completed", self, "_on_page_loaded", [http])
		https.append(http)
	syncing = true
	thread.start(self, "_load_files")

func _exit_tree():
	if thread.is_active(): thread.wait_to_finish()

# Called whenever the page is opened; only asks the server now and then
func refresh():
	if syncing or OS.get_ticks_msec() / 1000 - last_sync < REFRESH_SECONDS: return
	_start_sync()

# --- Files. These run on the thread.

func _load_files(_v=null):
	var found:Array = []
	var data = _read_json(CATALOG_PATH)
	if data != null and data.get("version") == VERSION and data.get("maps") is Array: found = data.maps
	var found_stars = _read_json(STARS_PATH)
	call_deferred("_on_files_loaded", found, found_stars if found_stars != null else {})

func _save_files(_v=null):
	var file:File = File.new()
	if file.open(Globals.p(CATALOG_PATH), File.WRITE) == OK:
		file.store_string(JSON.print({version = VERSION, maps = maps}))
		file.close()
	call_deferred("_on_files_saved")

func _read_json(path:String):
	var file:File = File.new()
	if file.open(Globals.p(path), File.READ) != OK: return null
	var json:JSONParseResult = JSON.parse(file.get_as_text())
	file.close()
	return json.result if json.error == OK and json.result is Dictionary else null

func _on_files_loaded(found:Array, found_stars:Dictionary):
	thread.wait_to_finish()
	for id in known_stars: found_stars[id] = known_stars[id]
	known_stars = found_stars
	maps = found
	if maps.size() != 0: _prepare(true)
	_start_sync()

func _on_files_saved():
	thread.wait_to_finish()

# --- Sync

func _start_sync():
	syncing = true
	pages = {}
	# The oldest maps come first, so new ones only add to the end. Start on a page we already have to check that.
	var first:int = int(max(0, maps.size() / PAGE_SIZE - 1)) * PAGE_SIZE
	keep = first
	total = 0
	pending = [first]
	active = 0
	_request_pages()

func _request_pages():
	for http in https:
		if pending.size() == 0: return
		if http.get_meta("offset") != -1: continue
		var offset:int = pending.pop_front()
		http.set_meta("offset", offset)
		active += 1
		var result:int = http.request("%s/maps?limit=%d&offset=%d&sortBy=createdAt&sortDirection=asc" % [URL, PAGE_SIZE, offset])
		if result != OK:
			http.set_meta("offset", -1)
			_fail("could not start the request (%s)" % result)
			return

func _on_page_loaded(result:int, code:int, _headers:PoolStringArray, body:PoolByteArray, http:HTTPRequest):
	var offset:int = http.get_meta("offset")
	http.set_meta("offset", -1)
	if offset == -1 or !syncing: return
	active -= 1
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail("can't connect to the community server (%s, HTTP %s)" % [result, code])
		return
	var json:JSONParseResult = JSON.parse(body.get_string_from_utf8())
	if json.error != OK or !(json.result is Dictionary) or !(json.result.get("maps") is Array):
		_fail("unexpected answer from the community server")
		return
	
	var rows:Array = []
	for m in json.result.maps:
		if m is Dictionary and m.get("id") is String: rows.append(_parse(m))
	
	if total == 0: # The first page of this sync
		total = int(json.result.get("total", 0))
		if offset > 0 and !_matches(rows, offset):
			# Maps were removed, so nothing is where it was
			keep = 0
			total = 0
			pending = [0]
			call_deferred("_request_pages") # The request only counts as finished after this signal
			return
		for o in range(offset + PAGE_SIZE, total, PAGE_SIZE): pending.append(o)
	pages[offset] = rows
	emit_signal("progress", min(keep + pages.size() * PAGE_SIZE, total), total)
	
	if pending.size() != 0: call_deferred("_request_pages")
	elif active == 0: _finish_sync()

func _matches(rows:Array, offset:int) -> bool:
	for i in range(min(PAGE_SIZE, maps.size() - offset)):
		if i >= rows.size() or rows[i][ID] != maps[offset + i][ID]: return false
	return true

func _finish_sync():
	var found:Array = maps.slice(0, keep - 1) if keep > 0 else []
	var seen:Dictionary = {}
	for m in found: seen[m[ID]] = true
	var offsets:Array = pages.keys()
	offsets.sort()
	for o in offsets:
		for m in pages[o]:
			if seen.has(m[ID]): continue
			seen[m[ID]] = true
			found.append(m)
	var changed:bool = found.size() != maps.size() or pages.size() > 2
	pages = {}
	syncing = false
	last_sync = OS.get_ticks_msec() / 1000
	if !changed: return
	maps = found
	_prepare(keep == 0)
	if !thread.is_active(): thread.start(self, "_save_files")

func _fail(reason:String):
	syncing = false
	pending = []
	pages = {}
	active = 0
	for http in https:
		http.cancel_request()
		http.set_meta("offset", -1)
	emit_signal("failed", reason)

func _parse(m:Dictionary) -> Array:
	var names:PoolStringArray = PoolStringArray()
	var flags:int = 0
	if m.get("mappers") is Array:
		for mapper in m.mappers:
			if !(mapper is Dictionary): continue
			names.append(_text(mapper, "name", "Unknown"))
			if mapper.get("isNotable") == true: flags |= NOTABLE
	if m.get("covers") is Dictionary and m.covers.get("256") is String: flags |= HAS_COVER
	if m.get("previewUrl") is String: flags |= HAS_CLIP
	if m.get("audioUrl") is String: flags |= HAS_AUDIO
	var artist:String = _text(m, "artist", "")
	var title:String = _text(m, "title", "Untitled")
	var found:RegExMatch = id_regex.search(_text(m, "legacyId", ""))
	return [
		m.id,
		found.get_string(1) if found else "",
		("%s - %s" % [artist, title] if artist != "" else title).left(300),
		names.join(", ") if names.size() != 0 else "Unknown",
		int(clamp(_number(m, "difficulty"), 0, 5)),
		_text(m, "difficultyName", "").left(60),
		_text(m, "status", "UNRANKED"),
		int(_number(m, "length")),
		int(_number(m, "noteCount")),
		_text(m, "createdAt", "").left(19),
		flags
	]

func _text(data:Dictionary, key:String, default:String) -> String:
	var value = data.get(key)
	return value.replace("\n", " ").strip_edges() if value is String and value != "" else default

func _number(data:Dictionary, key:String) -> float:
	var value = data.get(key)
	return value if typeof(value) == TYPE_REAL else 0.0

func _prepare(moved:bool):
	stars = []
	exact_stars = []
	search_texts = []
	exact_stars.resize(maps.size())
	stars.resize(maps.size())
	search_texts.resize(maps.size())
	for i in range(maps.size()):
		var m:Array = maps[i]
		exact_stars[i] = known_stars.has(m[RHYTHIA_ID])
		stars[i] = known_stars[m[RHYTHIA_ID]] if exact_stars[i] else estimate_stars(m[NOTES], m[LENGTH], m[DIFFICULTY])
		search_texts[i] = (m[TITLE] + "\n" + m[MAPPER]).to_lower()
	ready = maps.size() != 0
	if moved: version += 1
	emit_signal("updated", moved)

# --- Stars

# Fitted to 820 maps that are on both sites: off by 0.9 stars on average, 7 of 10 are within one star
const STARS_BY_DIFFICULTY = [-3.84, -4.37, -4.49, -4.23, -3.84, -2.21]
static func estimate_stars(notes:float, length_ms:float, difficulty:int) -> float:
	var seconds:float = max(length_ms / 1000.0, 5)
	var density:float = min(notes / seconds, 40)
	return clamp(3.0 * sqrt(density) - 0.21 * density + 0.348 * log(seconds) + STARS_BY_DIFFICULTY[difficulty], 0, 20)

# Ratings seen in rhythia.com's results replace the estimates for the same maps, starting with the next search
func learn_stars(id:String, rating:float):
	if rating <= 0 or known_stars.get(id) == rating: return
	known_stars[id] = rating
	stars_changed = true
	stars_learned = true

func save_stars():
	if !stars_changed or (!ready and syncing): return # Not before the saved ones are loaded
	stars_changed = false
	var file:File = File.new()
	if file.open(Globals.p(STARS_PATH), File.WRITE) != OK: return
	file.store_string(JSON.print(known_stars))
	file.close()

# --- Search

# Returns the indexes of the matching maps. Sorts: newest, starRating, difficulty, length
func find(text:String, mapper:String, low:float, high:float, difficulties:Array, notable:bool, sort:String, descending:bool) -> Array:
	if stars_learned:
		stars_learned = false
		for i in range(maps.size()):
			if !known_stars.has(maps[i][RHYTHIA_ID]): continue
			stars[i] = known_stars[maps[i][RHYTHIA_ID]]
			exact_stars[i] = true
	text = text.to_lower()
	mapper = mapper.to_lower()
	var found:Array = []
	for i in range(maps.size()):
		if stars[i] < low or stars[i] > high: continue
		if text != "" and search_texts[i].find(text) == -1: continue
		var m:Array = maps[i]
		if mapper != "" and m[MAPPER].to_lower().find(mapper) == -1: continue
		if difficulties.size() != 0 and !difficulties.has(int(m[DIFFICULTY])): continue
		if notable and !(int(m[FLAGS]) & NOTABLE): continue
		match sort:
			"starRating": found.append(Vector2(stars[i], i)) # Sorts by x, then y, and much faster than arrays
			"difficulty": found.append(Vector2(m[DIFFICULTY], i))
			"length": found.append(Vector2(m[LENGTH], i))
			_: found.append(i)
	if sort != "newest":
		found.sort()
		for i in range(found.size()): found[i] = int(found[i].y)
	if descending: found.invert()
	return found
