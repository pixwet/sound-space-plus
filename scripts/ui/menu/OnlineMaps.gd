extends Control

# Searches the maps on rhythia.com and on the community server Rhythia Plus uses,
# and installs them straight into the game

const MapInstaller = preload("res://scripts/content/MapInstaller.gd")
const CommunityCatalog = preload("res://scripts/content/CommunityCatalog.gd")
const UI_THEME = preload("res://uitheme.tres")
const PLACEHOLDER = preload("res://assets/images/ui/placeholder_dark.jpg")

enum { SOURCE_ALL, SOURCE_RHYTHIA, SOURCE_COMMUNITY }
const SOURCES = ["All", "rhythia.com", "Community"]
const API_URL = "https://production.rhythia.com/api/getBeatmaps"
const PAGE_SIZE = 50
const INSTALLED_PATH = "user://rhythia_maps.json"
const DOWNLOAD_PATH = "user://rhythia_map.part"
const PREVIEW_PATH = "user://rhythia_preview.part"
const PREVIEW_START = 0.4 # Skip the intro, like the Play page does
const PREVIEW_CACHE_SIZE = 8
const STATE = "online_maps_state"
# What to bring back as it was when the menu loads again
const KEPT = [
	"source", "page", "page_count", "descending", "maps", "community_found", "page_starts",
	"rhythia_pages", "rhythia_total", "rhythia_error", "cover_cache", "preview_streams"
]

const STATUSES = [["All statuses", ""], ["Ranked", "RANKED"], ["Approved", "APPROVED"], ["Qualified", "QUALIFIED"], ["Unranked", "UNRANKED"]]
const SORTS = [
	[["Newest", "newest"], ["Star rating", "starRating"], ["Length", "length"]],
	[["Newest", "newest"], ["Most played", "playCount"], ["Most liked", "likeRatio"], ["Star rating", "starRating"], ["Length", "length"]],
	[["Newest", "newest"], ["Star rating", "starRating"], ["Difficulty", "difficulty"], ["Length", "length"]]
]
const DIFFICULTIES = ["N/A", "Easy", "Medium", "Hard", "Logic", "Tasukete"]
const DIFFICULTY_COLORS = [Color("ffffff"), Color("77f379"), Color("fff832"), Color("e24479"), Color("9d6eff"), Color("8b93ff")]

const MAX_STARS = 20
const NO_STAR_LIMIT = 100 # Some maps are rated above what the filter goes up to
const COVER_REQUESTS = 4
const COVER_DISTANCE = 300 # Covers load this far around the visible part of the list
const CARD_WIDTH = 520
const STALL_SECONDS = 30.0
const MAX_MAP_BYTES = 512 * 1024 * 1024

var text_color:Color = Color(0.898039, 0.94902, 1)
var dim_color:Color = Color(0.69, 0.69, 0.74)

var source:int = SOURCE_ALL
var catalog:CommunityCatalog
var catalog_error:String = ""
var community_found:Array = [] # Indexes of the matching maps in the catalog

# For the combined list: each page starts where the one before it ended in both lists
var rhythia_pages:Dictionary = {}
var rhythia_total:int = 0
var rhythia_error:String = ""
var page_starts:Array = []

var page:int = 1
var page_count:int = 1
var descending:bool = true
var searched:bool = false
var restored = null # The search from before the menu was loaded again, until the page is opened

var maps:Array = []
var cards:Dictionary = {} # map id -> {button, map}
var installed:Dictionary = {} # map id -> song id

var queue:Array = []
var current = null
var installing:bool = false
var last_bytes:int = 0
var stalled_for:float = 0

var preview_http:HTTPRequest
var preview_player:AudioStreamPlayer
var previewing = null # The map being loaded or played
var preview_loading:bool = false
var preview_bytes:int = 0
var preview_stalled_for:float = 0
var preview_streams:Dictionary = {} # map id -> [stream, start]
var preview_file_id:String = "" # The map whose file is at PREVIEW_PATH

var cover_queue:Array = []
var cover_cache:Dictionary = {}

var url_regex:RegEx = RegEx.new()

var search_http:HTTPRequest
var download_http:HTTPRequest
var search_timer:Timer

var source_buttons:Array = []
var difficulty_box:MenuButton
var notable_box:CheckBox
var source_controls:Array = [] # [control, the sources it works with]
var search_box:LineEdit
var author_box:LineEdit
var tags_box:LineEdit
var status_box:OptionButton
var sort_box:OptionButton
var direction_button:Button
var min_stars:SpinBox
var max_stars:SpinBox
var explicit_box:CheckBox
var message:Label
var page_label:Label
var prev_button:Button
var next_button:Button
var scroll:ScrollContainer
var grid:GridContainer

func _ready():
	url_regex.compile("^https://(([a-z0-9-]+\\.)*rhythia\\.com|rhythia-api\\.nyarw\\.moe)/")
	
	search_http = HTTPRequest.new()
	search_http.timeout = 30
	add_child(search_http)
	search_http.connect("request_completed", self, "_on_search_completed")
	
	download_http = HTTPRequest.new()
	download_http.max_redirects = 0
	download_http.download_chunk_size = 1024 * 1024
	download_http.body_size_limit = MAX_MAP_BYTES
	add_child(download_http)
	download_http.connect("request_completed", self, "_on_download_completed")
	
	preview_http = HTTPRequest.new()
	preview_http.max_redirects = 0
	preview_http.download_chunk_size = 1024 * 1024
	preview_http.body_size_limit = MAX_MAP_BYTES
	add_child(preview_http)
	preview_http.connect("request_completed", self, "_on_preview_completed")
	preview_player = AudioStreamPlayer.new()
	preview_player.bus = "Music"
	add_child(preview_player)
	preview_player.connect("finished", self, "_on_preview_finished")
	
	for _i in range(COVER_REQUESTS):
		var http:HTTPRequest = HTTPRequest.new()
		http.timeout = 30
		http.max_redirects = 0
		http.body_size_limit = 16 * 1024 * 1024
		add_child(http)
		http.connect("request_completed", self, "_on_cover_completed", [http])
		http.set_meta("url", "")
	
	search_timer = Timer.new()
	search_timer.one_shot = true
	search_timer.wait_time = 0.5
	add_child(search_timer)
	search_timer.connect("timeout", self, "search")
	
	# Kept outside of the menu, so playing a map doesn't load the list again
	catalog = Online.get_node_or_null("CommunityCatalog")
	if !catalog:
		catalog = CommunityCatalog.new()
		catalog.name = "CommunityCatalog"
	catalog.connect("updated", self, "_on_catalog_updated")
	catalog.connect("progress", self, "_on_catalog_progress")
	catalog.connect("failed", self, "_on_catalog_failed")
	
	_load_installed()
	if Online.has_meta(STATE): restored = Online.get_meta(STATE)
	if restored != null:
		for name in KEPT: set(name, restored[name])
	_build_ui()
	if restored != null: _restore_filters()
	connect("visibility_changed", self, "_on_visibility_changed")
	connect("resized", self, "_update_columns")

func _exit_tree():
	if searched: _keep_search()
	if !catalog.is_inside_tree(): catalog.free() # The page was never opened

func _process(delta:float):
	_process_preview(delta)
	if current == null or installing: return
	var bytes:int = download_http.get_downloaded_bytes()
	if bytes != last_bytes:
		last_bytes = bytes
		stalled_for = 0
		_update_card(current.id)
	else:
		stalled_for += delta
		if stalled_for > STALL_SECONDS:
			download_http.cancel_request()
			_finish_download("The download stopped responding")

func _on_visibility_changed():
	if !is_visible_in_tree():
		stop_preview()
		return
	if !catalog.is_inside_tree(): Online.add_child(catalog)
	else: catalog.refresh()
	if restored != null: _restore_search()
	elif !searched: search()
	else:
		for id in cards: _update_card(id) # Maps can be deleted from the Play page

# --- Playing a map loads the menu again, so the search is kept outside of it

func _keep_search():
	var state:Dictionary = {
		texts = [search_box.text, author_box.text, tags_box.text],
		status = status_box.selected,
		sort = sort_box.selected,
		stars = [min_stars.value, max_stars.value],
		explicit = explicit_box.pressed,
		notable = notable_box.pressed,
		difficulties = _picked_difficulties(),
		scroll = scroll.scroll_vertical,
		changed = !search_timer.is_stopped(), # The filters were changed, but not searched with yet
		loading = search_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED,
		catalog_version = catalog.version,
		catalog_ready = catalog.ready
	}
	for name in KEPT: state[name] = get(name)
	Online.set_meta(STATE, state)

func _restore_filters():
	var boxes:Array = [search_box, author_box, tags_box]
	for i in range(boxes.size()): boxes[i].text = restored.texts[i]
	status_box.select(restored.status)
	sort_box.select(restored.sort)
	min_stars.value = restored.stars[0]
	max_stars.value = restored.stars[1]
	search_timer.stop() # Started by the star filters
	direction_button.text = "Descending" if descending else "Ascending"
	explicit_box.set_pressed_no_signal(restored.explicit)
	notable_box.set_pressed_no_signal(restored.notable)
	for i in restored.difficulties: difficulty_box.get_popup().set_item_checked(i, true)
	_update_difficulty_text()

func _restore_search():
	var state:Dictionary = restored
	restored = null
	searched = true
	# The Community results are positions in its list, which can have changed since
	var outdated:bool = source != SOURCE_RHYTHIA and (state.catalog_version != catalog.version or state.catalog_ready != catalog.ready)
	if state.changed or outdated: search()
	elif state.loading: search(true)
	else:
		_show_maps(state.scroll)
		_update_message()

# --- Layout

func _build_ui():
	theme = UI_THEME
	var root:VBoxContainer = VBoxContainer.new()
	root.set_anchors_and_margins_preset(Control.PRESET_WIDE, Control.PRESET_MODE_MINSIZE, 12)
	root.add_constant_override("separation", 8)
	add_child(root)
	
	var top:HBoxContainer = _row(root)
	var group:ButtonGroup = ButtonGroup.new()
	for i in range(SOURCES.size()):
		var tab:Button = _button(top, SOURCES[i])
		tab.rect_min_size.y = 34
		tab.toggle_mode = true
		tab.group = group
		tab.pressed = i == source
		var chosen:StyleBoxFlat = tab.get_stylebox("normal").duplicate()
		chosen.bg_color = Color("6ff1ff")
		tab.add_stylebox_override("pressed", chosen)
		tab.connect("pressed", self, "_on_source_selected", [i])
		source_buttons.append(tab)
	search_box = _line_edit(top, "Search maps...", 3)
	author_box = _line_edit(top, "Mapper", 1)
	tags_box = _line_edit(top, "Tags", 1)
	
	var filters:HBoxContainer = _row(root)
	status_box = _option(filters, STATUSES)
	sort_box = _option(filters, SORTS[source])
	direction_button = _button(filters, "Descending")
	direction_button.connect("pressed", self, "_on_direction_pressed")
	var stars_label:Label = _label(filters, "Stars", text_color)
	min_stars = _spin(filters, 0)
	var dash_label:Label = _label(filters, "-", text_color)
	max_stars = _spin(filters, MAX_STARS)
	explicit_box = _check_box(filters, "Explicit")
	
	difficulty_box = MenuButton.new()
	difficulty_box.flat = false
	difficulty_box.rect_min_size = Vector2(130, 32)
	difficulty_box.hint_tooltip = "Pick one or more difficulties"
	_pad(difficulty_box)
	for c in ["font_color", "font_color_hover", "font_color_pressed", "font_color_focus"]:
		difficulty_box.add_color_override(c, Color.black)
	var popup:PopupMenu = difficulty_box.get_popup()
	popup.hide_on_checkable_item_selection = false
	for n in DIFFICULTIES: popup.add_check_item(n)
	popup.connect("index_pressed", self, "_on_difficulty_pressed")
	filters.add_child(difficulty_box)
	notable_box = _check_box(filters, "Notable mappers")
	
	source_controls = [
		[tags_box, [SOURCE_RHYTHIA]], [status_box, [SOURCE_RHYTHIA]], [explicit_box, [SOURCE_ALL, SOURCE_RHYTHIA]],
		[difficulty_box, [SOURCE_COMMUNITY]], [notable_box, [SOURCE_COMMUNITY]]
	]
	_update_source()
	
	var reset:Button = _button(filters, "Reset")
	reset.connect("pressed", self, "_on_reset_pressed")
	
	var spacer:Control = Control.new()
	spacer.size_flags_horizontal = SIZE_EXPAND_FILL
	filters.add_child(spacer)
	prev_button = _button(filters, "<")
	prev_button.connect("pressed", self, "_change_page", [-1])
	page_label = _label(filters, "", text_color)
	page_label.rect_min_size.x = 80
	page_label.align = Label.ALIGN_CENTER
	next_button = _button(filters, ">")
	next_button.connect("pressed", self, "_change_page", [1])
	
	message = _label(root, "", dim_color)
	
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.scroll_horizontal_enabled = false
	root.add_child(scroll)
	grid = GridContainer.new()
	grid.size_flags_horizontal = SIZE_EXPAND_FILL
	grid.add_constant_override("hseparation", 8)
	grid.add_constant_override("vseparation", 8)
	scroll.add_child(grid)
	scroll.get_v_scrollbar().connect("value_changed", self, "_on_scrolled")
	_update_columns()
	_update_pages()

func _row(parent:Control) -> HBoxContainer:
	var row:HBoxContainer = HBoxContainer.new()
	row.add_constant_override("separation", 8)
	parent.add_child(row)
	return row

func _label(parent:Control, text:String, color:Color) -> Label:
	var label:Label = Label.new()
	label.text = text
	label.add_color_override("font_color", color)
	parent.add_child(label)
	return label

func _button(parent:Control, text:String) -> Button:
	var button:Button = Button.new()
	button.text = text
	button.rect_min_size = Vector2(34, 32)
	button.focus_mode = FOCUS_NONE
	_pad(button)
	parent.add_child(button)
	return button

# The theme's buttons have no space around their text
func _pad(button:Button):
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style:StyleBox = UI_THEME.get_stylebox(state, "Button").duplicate()
		style.content_margin_left = 10
		style.content_margin_right = 10
		button.add_stylebox_override(state, style)

func _line_edit(parent:Control, placeholder:String, ratio:float) -> LineEdit:
	var box:LineEdit = LineEdit.new()
	box.placeholder_text = placeholder
	box.clear_button_enabled = true
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.size_flags_stretch_ratio = ratio
	box.rect_min_size.y = 34
	box.connect("text_changed", self, "_on_text_changed")
	box.connect("text_entered", self, "_on_text_entered")
	parent.add_child(box)
	return box

func _check_box(parent:Control, text:String) -> CheckBox:
	var box:CheckBox = CheckBox.new()
	box.text = text
	box.focus_mode = FOCUS_NONE
	for c in ["font_color", "font_color_hover", "font_color_pressed", "font_color_focus", "font_color_hover_pressed"]:
		box.add_color_override(c, text_color)
	for c in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		box.add_stylebox_override(c, StyleBoxEmpty.new())
	box.connect("toggled", self, "_on_filter_changed")
	parent.add_child(box)
	return box

func _option(parent:Control, options:Array) -> OptionButton:
	var box:OptionButton = OptionButton.new()
	for o in options: box.add_item(o[0])
	box.rect_min_size = Vector2(130, 32)
	box.focus_mode = FOCUS_NONE
	_pad(box)
	box.connect("item_selected", self, "_on_filter_changed")
	parent.add_child(box)
	return box

func _spin(parent:Control, value:float) -> SpinBox:
	var box:SpinBox = SpinBox.new()
	box.max_value = MAX_STARS
	box.step = 0.5
	box.value = value
	box.connect("value_changed", self, "_on_text_changed")
	parent.add_child(box)
	return box

func _update_columns():
	if grid: grid.columns = int(max(1, floor((rect_size.x - 24) / CARD_WIDTH)))

func _update_source():
	for c in source_controls: c[0].visible = source in c[1]
	var last_sort:String = sort_box.get_item_text(sort_box.selected) if sort_box.selected != -1 else ""
	sort_box.clear()
	for o in SORTS[source]: sort_box.add_item(o[0])
	sort_box.select(0)
	for i in range(SORTS[source].size()):
		if SORTS[source][i][0] == last_sort: sort_box.select(i)
	min_stars.hint_tooltip = "Community maps have no star rating. It's taken from rhythia.com where known and estimated (~) otherwise." if source != SOURCE_RHYTHIA else ""
	max_stars.hint_tooltip = min_stars.hint_tooltip
	_update_difficulty_text()

func _picked_difficulties() -> Array:
	var picked:Array = []
	for i in range(DIFFICULTIES.size()):
		if difficulty_box.get_popup().is_item_checked(i): picked.append(i)
	return picked

func _update_difficulty_text():
	var names:PoolStringArray = PoolStringArray()
	for i in _picked_difficulties(): names.append(DIFFICULTIES[i])
	difficulty_box.text = names.join(", ") if names.size() != 0 else "Any difficulty"

func _update_pages():
	page_label.text = "%d / %d" % [page, page_count]
	prev_button.disabled = page <= 1
	next_button.disabled = page >= page_count

# --- Search

func _on_source_selected(index:int):
	if index == source: return
	source = index
	_update_source()
	maps = []
	_show_maps()
	_on_filter_changed()

func _on_difficulty_pressed(index:int):
	difficulty_box.get_popup().toggle_item_checked(index)
	_update_difficulty_text()
	search_timer.start() # Several are often picked in a row

func _on_text_changed(_v=null):
	search_timer.start()

func _on_text_entered(_v=null):
	_on_filter_changed()

func _on_filter_changed(_v=null):
	page = 1
	search()

func _on_direction_pressed():
	descending = !descending
	direction_button.text = "Descending" if descending else "Ascending"
	_on_filter_changed()

func _on_reset_pressed():
	for box in [search_box, author_box, tags_box]: box.text = ""
	status_box.select(0)
	sort_box.select(0)
	min_stars.value = 0
	max_stars.value = MAX_STARS
	descending = true
	direction_button.text = "Descending"
	explicit_box.set_pressed_no_signal(false)
	notable_box.set_pressed_no_signal(false)
	for i in range(DIFFICULTIES.size()): difficulty_box.get_popup().set_item_checked(i, false)
	_update_difficulty_text()
	_on_filter_changed()

func _change_page(by:int):
	page = int(clamp(page + by, 1, page_count))
	search(true)

func search(keep_page:bool=false):
	searched = true
	search_timer.stop()
	search_http.cancel_request()
	if !keep_page:
		page = 1
		rhythia_pages = {}
		rhythia_total = 0
		rhythia_error = ""
		page_starts = [{rhythia = 0, community = 0, seen = {}}]
		community_found = []
		if source != SOURCE_RHYTHIA and catalog.ready:
			community_found = catalog.find(
				search_box.text.strip_edges(), author_box.text.strip_edges(), _low_stars(), _high_stars(),
				_picked_difficulties() if source == SOURCE_COMMUNITY else [], source == SOURCE_COMMUNITY and notable_box.pressed,
				_sort(), descending
			)
	
	if source == SOURCE_COMMUNITY: _show_community()
	elif source == SOURCE_ALL: _show_combined()
	else: _request_rhythia(page)

func _sort() -> String:
	return SORTS[source][sort_box.selected][1]

func _low_stars() -> float:
	return min(min_stars.value, max_stars.value)

func _high_stars() -> float:
	var high:float = max(min_stars.value, max_stars.value)
	return NO_STAR_LIMIT if high >= MAX_STARS else high

# --- Community: everything happens in the local list

func _show_community():
	var first:int = (page - 1) * PAGE_SIZE
	maps = []
	for i in range(first, min(first + PAGE_SIZE, community_found.size())): maps.append(_community_map(community_found[i]))
	page_count = int(max(1, ceil(community_found.size() / float(PAGE_SIZE))))
	_show_maps()
	_update_message()

func _on_catalog_progress(_loaded:int, _total:int):
	if !catalog.ready: _update_message()

func _on_catalog_updated(moved:bool):
	catalog_error = ""
	# Don't pull the list away from someone who is further down in it
	if searched and source != SOURCE_RHYTHIA and (moved or (page == 1 and scroll.scroll_vertical == 0)): search()

func _on_catalog_failed(reason:String):
	catalog_error = reason
	if !catalog.ready and source != SOURCE_RHYTHIA: _update_message()

func _catalog_state() -> String:
	if catalog.ready: return ""
	if catalog_error != "": return "Community unavailable: " + catalog_error
	if catalog.total > 0: return "Loading the Community list, only needed once: %d%%" % int(100.0 * catalog.pages.size() * catalog.PAGE_SIZE / catalog.total)
	return "Loading the Community list..."

func _update_message():
	var parts:PoolStringArray = PoolStringArray()
	if source != SOURCE_COMMUNITY:
		if rhythia_error != "": parts.append("rhythia.com unavailable: " + rhythia_error)
		else: parts.append("%s maps on rhythia.com" % Globals.comma_sep(rhythia_total) if rhythia_total != 0 else "No maps found on rhythia.com")
	if source != SOURCE_RHYTHIA:
		if !catalog.ready: parts.append(_catalog_state())
		else: parts.append("%s maps in Community" % Globals.comma_sep(community_found.size()) if community_found.size() != 0 else "No maps found in Community")
	message.text = parts.join("     ")

# --- All: both lists merged in the chosen order

func _show_combined():
	var position:Dictionary = page_starts[page - 1].duplicate(true)
	var sort:String = _sort()
	var found:Array = []
	var rhythia = null
	var community = null
	var more:bool = false
	while true:
		if rhythia == null and rhythia_error == "" and (rhythia_total == 0 and !rhythia_pages.has(1) or position.rhythia < rhythia_total):
			var number:int = int(position.rhythia / PAGE_SIZE) + 1
			if !rhythia_pages.has(number):
				_request_rhythia(number) # Comes back here once it's loaded
				return
			var index:int = int(position.rhythia) % PAGE_SIZE
			if index < rhythia_pages[number].size(): rhythia = rhythia_pages[number][index]
			else: rhythia_total = int(position.rhythia) # Shorter than announced
		if community == null and position.community < community_found.size():
			community = _community_map(community_found[position.community])
		if rhythia == null and community == null: break
		if found.size() == PAGE_SIZE:
			more = true
			break
		
		var next:Dictionary
		if community == null or (rhythia != null and _comes_first(rhythia, community, sort)):
			next = rhythia
			rhythia = null
			position.rhythia += 1
		else:
			next = community
			community = null
			position.community += 1
		# Many Community maps are copies from rhythia.com; whichever comes first is shown
		if next.rhythia_id != "":
			if position.seen.has(next.rhythia_id): continue
			position.seen[next.rhythia_id] = true
		found.append(next)
	
	if page_starts.size() == page: page_starts.append(position)
	maps = found
	page_count = int(max(page + 1, ceil((rhythia_total + community_found.size()) / float(PAGE_SIZE)))) if more else page
	_show_maps()
	_update_message()

func _comes_first(a:Dictionary, b:Dictionary, sort:String) -> bool:
	var key:String = {newest = "created", starRating = "stars", length = "length"}[sort]
	return a[key] >= b[key] if descending else a[key] <= b[key]

# --- rhythia.com

func _request_rhythia(number:int):
	message.text = "Searching..."
	var body:Dictionary = {
		session = "",
		page = number,
		textFilter = search_box.text.strip_edges(),
		authorFilter = author_box.text.strip_edges(),
		tagsFilter = tags_box.text.strip_edges() if source == SOURCE_RHYTHIA else "",
		minStars = _low_stars(),
		maxStars = _high_stars(),
		status = STATUSES[status_box.selected][1] if source == SOURCE_RHYTHIA else "",
		sort = _sort(),
		sortDirection = "desc" if descending else "asc",
		showExplicit = explicit_box.pressed
	}
	search_http.set_meta("page", number)
	var result:int = search_http.request(API_URL, ["Content-Type: application/json"], true, HTTPClient.METHOD_POST, JSON.print(body))
	if result != OK: call_deferred("_search_failed", "could not start the request (%s)" % result)

func _search_failed(reason:String):
	rhythia_error = reason
	if source == SOURCE_ALL: # Still show what the other source has
		_show_combined()
		return
	maps = []
	page_count = page
	_show_maps()
	_update_message()

func _on_search_completed(result:int, code:int, _headers:PoolStringArray, body:PoolByteArray):
	if result != HTTPRequest.RESULT_SUCCESS:
		_search_failed("can't connect (%s)" % result)
		return
	var json:JSONParseResult = JSON.parse(body.get_string_from_utf8())
	if code != 200 or json.error != OK or !(json.result is Dictionary):
		_search_failed("unexpected answer (HTTP %s)" % code)
		return
	if json.result.get("error"):
		_search_failed(str(json.result.error).left(200))
		return
	
	var found:Array = []
	if json.result.get("beatmaps") is Array:
		for m in json.result.beatmaps:
			if m is Dictionary and m.get("id") != null and m.get("beatmapFile") is String: found.append(_parse_map(m))
	rhythia_total = int(_number(json.result, "total"))
	catalog.save_stars()
	if source == SOURCE_ALL:
		rhythia_pages[search_http.get_meta("page")] = found
		call_deferred("_show_combined") # May need the next page, and this request only counts as finished after this signal
		return
	maps = found
	page_count = int(max(1, ceil(rhythia_total / float(PAGE_SIZE))))
	_show_maps()
	_update_message()

func _parse_map(m:Dictionary) -> Dictionary:
	var cover = m.get("image")
	if m.get("previewImage") is Dictionary and m.previewImage.get("small") is String:
		cover = m.previewImage.small
	var length:int = int(_number(m, "length") / 1000)
	var status:String = _string(m, "status", "UNRANKED")
	var stars:float = _number(m, "starRating")
	catalog.learn_stars(str(m.id), stars)
	return {
		source = SOURCE_RHYTHIA,
		rhythia_id = str(m.id),
		created = _string(m, "created_at", "").left(19),
		stars = stars,
		id = str(m.id), # JSON numbers are floats, but str() leaves out the ".0"
		title = _string(m, "title", "Untitled"),
		mapper = _string(m, "ownerUsername", "Unknown"),
		length = _number(m, "length"),
		file = m.beatmapFile,
		audio = "", # Only available as part of the map
		cover = cover.replace(" ", "%20") if cover is String else "",
		difficulty = int(clamp(_number(m, "difficulty"), 0, DIFFICULTY_COLORS.size() - 1)),
		details = "%.2f stars   %d:%02d   %s plays   %s" % [
			stars, length / 60, length % 60, Globals.comma_sep(int(_number(m, "playcount"))), status.capitalize()
		]
	}

func _community_map(index:int) -> Dictionary:
	var m:Array = catalog.maps[index]
	var flags:int = int(m[CommunityCatalog.FLAGS])
	var address:String = "%s/maps/%s/" % [CommunityCatalog.URL, m[CommunityCatalog.ID].percent_encode()]
	var audio:String = ""
	if flags & CommunityCatalog.HAS_CLIP: audio = address + "preview"
	elif flags & CommunityCatalog.HAS_AUDIO: audio = address + "audio"
	var difficulty:int = int(m[CommunityCatalog.DIFFICULTY])
	var difficulty_name:String = m[CommunityCatalog.DIFFICULTY_NAME]
	var seconds:int = int(m[CommunityCatalog.LENGTH] / 1000)
	return {
		source = SOURCE_COMMUNITY,
		rhythia_id = m[CommunityCatalog.RHYTHIA_ID],
		created = m[CommunityCatalog.CREATED],
		stars = catalog.stars[index],
		length = m[CommunityCatalog.LENGTH],
		id = "community:" + m[CommunityCatalog.ID], # Keeps the ids of the two sources apart
		title = m[CommunityCatalog.TITLE],
		mapper = m[CommunityCatalog.MAPPER],
		file = address + "file",
		audio = audio,
		audio_is_clip = (flags & CommunityCatalog.HAS_CLIP) != 0,
		cover = address + "cover/256" if flags & CommunityCatalog.HAS_COVER else "",
		difficulty = difficulty,
		details = "%s%.2f stars   %d:%02d   %s notes   %s" % [
			"" if catalog.exact_stars[index] else "~", catalog.stars[index], seconds / 60, seconds % 60,
			Globals.comma_sep(int(m[CommunityCatalog.NOTES])), difficulty_name if difficulty_name != "" else DIFFICULTIES[difficulty]
		]
	}

func _string(data:Dictionary, key:String, default:String) -> String:
	var value = data.get(key)
	return value.replace("\n", " ") if value is String and value != "" else default

func _number(data:Dictionary, key:String, default:float=0) -> float:
	var value = data.get(key)
	return value if typeof(value) == TYPE_REAL or typeof(value) == TYPE_INT else default

# --- Cards

func _show_maps(scroll_to:int=0):
	stop_preview()
	cards = {}
	cover_queue = []
	for n in grid.get_children():
		grid.remove_child(n)
		n.queue_free()
	for m in maps: _add_card(m)
	scroll.scroll_vertical = 0
	_update_pages()
	# The cards get their positions at the end of the frame
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	if scroll_to != 0:
		scroll.scroll_vertical = scroll_to
		return # Scrolling loads the covers
	_load_covers()

func _add_card(map:Dictionary):
	var color:Color = DIFFICULTY_COLORS[map.difficulty]
	var style:StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.07, 0.1, 0.85)
	style.border_color = color
	style.border_width_left = 4
	style.set_corner_radius_all(6)
	style.content_margin_left = 12
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	var card:PanelContainer = PanelContainer.new()
	card.add_stylebox_override("panel", style)
	card.size_flags_horizontal = SIZE_EXPAND_FILL
	card.mouse_filter = MOUSE_FILTER_PASS
	
	var row:HBoxContainer = _row(card)
	row.mouse_filter = MOUSE_FILTER_PASS
	var cover:TextureRect = TextureRect.new()
	cover.rect_min_size = Vector2(72, 72)
	cover.expand = true
	cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	cover.rect_clip_content = true
	cover.texture = PLACEHOLDER
	cover.mouse_filter = MOUSE_FILTER_PASS
	row.add_child(cover)
	
	var info:VBoxContainer = VBoxContainer.new()
	info.size_flags_horizontal = SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGN_CENTER
	info.mouse_filter = MOUSE_FILTER_PASS
	row.add_child(info)
	var title:Label = _label(info, map.title, text_color)
	title.clip_text = true
	title.hint_tooltip = map.title
	title.mouse_filter = MOUSE_FILTER_PASS
	var mapper:Label = _label(info, map.mapper if source != SOURCE_ALL else "%s   (%s)" % [map.mapper, SOURCES[map.source]], dim_color)
	mapper.clip_text = true
	var details:Label = _label(info, map.details, color)
	details.clip_text = true
	
	var listen:Button = _button(row, "Listen")
	listen.rect_min_size = Vector2(76, 36)
	listen.size_flags_vertical = SIZE_SHRINK_CENTER
	listen.hint_tooltip = "Listen to the music without installing the map"
	listen.connect("pressed", self, "_on_listen_pressed", [map])
	var button:Button = _button(row, "")
	button.rect_min_size = Vector2(120, 36)
	button.size_flags_vertical = SIZE_SHRINK_CENTER
	button.connect("pressed", self, "_on_card_pressed", [map])
	
	grid.add_child(card)
	cards[map.id] = {button = button, listen = listen, map = map}
	_update_card(map.id)
	
	if cover_cache.has(map.cover): cover.texture = cover_cache[map.cover]
	elif url_regex.search(map.cover): cover_queue.append([map.cover, cover])

func _update_card(id:String):
	if !cards.has(id): return
	var button:Button = cards[id].button
	if current != null and current.id == id:
		button.disabled = installing
		var total:int = download_http.get_body_size()
		if installing: button.text = "Installing..."
		elif total > 0: button.text = "Cancel (%d%%)" % int(100.0 * last_bytes / total)
		else: button.text = "Cancel"
	elif queue.has(cards[id].map) or _is_queued(id):
		button.disabled = false
		button.text = "Queued"
	else:
		button.disabled = false
		button.text = "Play" if _installed_song(id) else "Download"

func _is_queued(id:String) -> bool:
	for m in queue:
		if m.id == id: return true
	return false

func _on_card_pressed(map:Dictionary):
	var song = _installed_song(map.id)
	if current != null and current.id == map.id:
		download_http.cancel_request()
		_finish_download("")
	elif _is_queued(map.id):
		for i in range(queue.size() - 1, -1, -1):
			if queue[i].id == map.id: queue.remove(i)
		_update_card(map.id)
	elif song: focus_song(song)
	else:
		queue.append(map)
		_update_card(map.id)
		_next_download()

# --- Music previews

func _on_listen_pressed(map:Dictionary):
	var was_this:bool = previewing != null and previewing.id == map.id
	stop_preview()
	if was_this: return
	previewing = map
	_silence_menu(true)
	
	var song = _installed_song(map.id)
	if preview_streams.has(map.id): _play_preview(preview_streams[map.id][0], preview_streams[map.id][1])
	elif song: _play_preview(song.stream(), PREVIEW_START)
	else:
		var url:String = map.audio if map.audio != "" else map.file
		if !url_regex.search(url):
			_fail_preview("The music is hosted on an unknown server")
			return
		preview_loading = true
		preview_bytes = 0
		preview_stalled_for = 0
		if map.audio == "":
			preview_file_id = ""
			preview_http.download_file = Globals.p(PREVIEW_PATH)
		else: preview_http.download_file = ""
		_update_listen()
		var result:int = preview_http.request(url)
		if result != OK: _fail_preview("Could not start the download (%s)" % result)

func _on_preview_completed(result:int, code:int, _headers:PoolStringArray, body:PoolByteArray):
	if previewing == null or !preview_loading: return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail_preview("Could not load the music (%s, HTTP %s)" % [result, code])
		return
	preview_loading = false
	var audio = body
	if previewing.audio == "":
		preview_http.download_file = "" # Closes the file
		preview_file_id = previewing.id
		audio = MapInstaller.read_audio(Globals.p(PREVIEW_PATH))
	if audio == null or Globals.audioLoader.get_format(audio) == "unknown":
		_fail_preview("The map's music can't be played")
		return
	var stream = Globals.audioLoader.load_buffer(audio)
	if !(stream is AudioStream) or stream.get_length() <= 0:
		_fail_preview("The map's music can't be played")
		return
	stream.loop = false
	var start:float = 0.0 if previewing.get("audio_is_clip", false) else PREVIEW_START
	if preview_streams.size() >= PREVIEW_CACHE_SIZE: preview_streams.erase(preview_streams.keys()[0])
	preview_streams[previewing.id] = [stream, start]
	_play_preview(stream, start)

func _play_preview(stream:AudioStream, start:float):
	preview_player.stream = stream
	preview_player.volume_db = -45
	preview_player.play(stream.get_length() * start)
	_update_listen()

# Also arrives a frame late after stop(), when the next preview may have already begun
func _on_preview_finished():
	if !preview_loading and !preview_player.playing: stop_preview()

func _process_preview(delta:float):
	if previewing == null: return
	if preview_loading:
		var bytes:int = preview_http.get_downloaded_bytes()
		if bytes != preview_bytes:
			preview_bytes = bytes
			preview_stalled_for = 0
			_update_listen()
		else:
			preview_stalled_for += delta
			if preview_stalled_for > STALL_SECONDS: _fail_preview("The download stopped responding")
	elif preview_player.playing:
		preview_player.volume_db = min(preview_player.volume_db + delta * 75, Rhythia.music_volume_db)

func stop_preview():
	if previewing == null: return
	var id:String = previewing.id
	previewing = null
	if preview_loading:
		preview_loading = false
		preview_http.cancel_request()
		preview_http.download_file = ""
	preview_player.stop()
	preview_player.stream = null
	_silence_menu(false)
	_update_listen(id)

func _fail_preview(reason:String):
	var title:String = previewing.title
	stop_preview()
	Globals.notify(Globals.NOTIFY_ERROR, "%s\n%s" % [title, reason], "No preview")

func _silence_menu(silent:bool):
	var menu:Node = $"/root/Menu/Main/Maps/Results/Results/RS/H1/Info/Control/PreviewMusic"
	menu.get_node("Song").stream_paused = silent
	menu.get_node("MenuSong").stream_paused = silent

func _update_listen(id:String=""):
	if id == "" and previewing != null: id = previewing.id
	if !cards.has(id): return
	var button:Button = cards[id].listen
	if previewing == null or previewing.id != id: button.text = "Listen"
	elif preview_loading:
		var total:int = preview_http.get_body_size()
		button.text = "%d%%" % int(100.0 * preview_bytes / total) if total > 0 else "..."
	else: button.text = "Stop"

# --- Covers

var scroll_handled:bool = true
func _on_scrolled(_v=null):
	if !scroll_handled: return
	scroll_handled = false
	# The cards only move at the end of the frame
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	scroll_handled = true
	_load_covers()

# Only for the cards on screen and close to it, to not flood the servers
func _take_visible_cover():
	var area:Rect2 = scroll.get_global_rect().grow(COVER_DISTANCE)
	for i in range(cover_queue.size()):
		var cover = cover_queue[i][1]
		if is_instance_valid(cover) and area.intersects(cover.get_global_rect()):
			var next:Array = cover_queue[i]
			cover_queue.remove(i)
			return next
	return null

func _load_covers():
	for http in get_children():
		if !(http is HTTPRequest) or !http.has_meta("url") or http.get_meta("url") != "": continue
		var next = _take_visible_cover()
		if next == null: return
		http.set_meta("url", next[0])
		http.set_meta("target", weakref(next[1]))
		if http.request(next[0]) != OK: http.set_meta("url", "")

func _on_cover_completed(result:int, code:int, _headers:PoolStringArray, body:PoolByteArray, http:HTTPRequest):
	var url:String = http.get_meta("url")
	var target = http.get_meta("target").get_ref()
	http.set_meta("url", "")
	if result == HTTPRequest.RESULT_SUCCESS and code == 200 and Globals.imageLoader.get_format(body) != "unknown":
		var texture:Texture = Globals.imageLoader.load_buffer(body)
		if texture and texture.get_width() > 0:
			if cover_cache.size() >= 200: cover_cache.clear()
			cover_cache[url] = texture
			if target: target.texture = texture
	# The request only counts as finished after this signal
	call_deferred("_load_covers")

# --- Downloads

func _next_download():
	if current != null or queue.size() == 0: return
	current = queue.pop_front()
	last_bytes = 0
	stalled_for = 0
	_update_card(current.id)
	if !url_regex.search(current.file):
		call_deferred("_finish_download", "The map is hosted on an unknown server")
		return
	if preview_file_id == current.id: # Already fetched to listen to it
		preview_file_id = ""
		var dir:Directory = Directory.new()
		if dir.rename(Globals.p(PREVIEW_PATH), Globals.p(DOWNLOAD_PATH)) == OK:
			_install_current()
			return
	download_http.download_file = Globals.p(DOWNLOAD_PATH)
	var result:int = download_http.request(current.file)
	if result != OK: call_deferred("_finish_download", "Could not start the download (%s)" % result)

func _on_download_completed(result:int, code:int, _headers:PoolStringArray, _body:PoolByteArray):
	if current == null: return
	if result != HTTPRequest.RESULT_SUCCESS:
		_finish_download("Download failed (%s)" % result)
		return
	if code != 200:
		_finish_download("Download failed (HTTP %s)" % code)
		return
	_install_current()

func _install_current():
	# Converting blocks for a moment, so show what's going on first
	installing = true
	_update_card(current.id)
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	
	var song = MapInstaller.install(Globals.p(DOWNLOAD_PATH))
	if song is String:
		_finish_download(song)
		return
	installed[current.id] = song.id
	_save_installed()
	_finish_download("", song)

# An empty error without a song means the download was cancelled
func _finish_download(error:String, song=null):
	if current == null: return
	var map:Dictionary = current
	current = null
	installing = false
	download_http.download_file = "" # Closes the file
	var dir:Directory = Directory.new()
	dir.remove(Globals.p(DOWNLOAD_PATH))
	_update_card(map.id)
	
	if error != "":
		print("[Online maps] %s (%s): %s" % [map.title, map.id, error])
		Globals.notify(Globals.NOTIFY_ERROR, "%s\n%s" % [map.title, error], "Map not installed")
	elif song:
		if queue.size() == 0: focus_song(song)
		else:
			_refresh_list()
			Globals.notify(Globals.NOTIFY_SUCCEED, map.title, "Map installed")
	_next_download()

func _refresh_list():
	var list = $"/root/Menu/Main/Maps/MapRegistry/S/VBoxContainer"
	list.prepare_songs()
	list.build_list()
	return list

# Opens the Play page with the song selected and scrolled to
func focus_song(song:Song):
	if $"/root/Menu".black_fade_target: return # Already leaving the menu
	stop_preview()
	var list = _refresh_list()
	Rhythia.select_song(song)
	list.switch_to_play_screen()
	$"/root/Menu/Main/Maps/Results".visible = true

# --- Installed maps

func _load_installed():
	var file:File = File.new()
	if file.open(Globals.p(INSTALLED_PATH), File.READ) != OK: return
	var json:JSONParseResult = JSON.parse(file.get_as_text())
	file.close()
	if json.error == OK and json.result is Dictionary: installed = json.result

func _save_installed():
	var file:File = File.new()
	if file.open(Globals.p(INSTALLED_PATH), File.WRITE) != OK: return
	file.store_string(JSON.print(installed))
	file.close()

func _installed_song(id:String):
	if !installed.has(id): return null
	var i:int = Rhythia.registry_song.idx_id.find(installed[id])
	if i == -1 or Rhythia.registry_song.items[i].is_online: return null
	return Rhythia.registry_song.items[i]
