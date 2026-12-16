extends Control

# Lists every recorded attempt at the selected song

const ReplayIndex = preload("res://scripts/content/ReplayIndex.gd")
const UI_THEME = preload("res://uitheme.tres")
const MAX_ROWS = 200
const SORTS = ["Newest first", "Best first"]
const GRADES = [[1.0, "SS", "ffd6fb"], [0.98, "S", "91fffa"], [0.95, "A", "91ff92"], [0.90, "B", "e7ffc0"], [0.85, "C", "fcf7b3"], [0.80, "D", "fcd0b3"], [0.0, "F", "ff8282"]]
const MODS = {
	mod_extra_energy = "Extra Energy", mod_no_regen = "No Regen", mod_mirror_x = "Mirror X", mod_mirror_y = "Mirror Y",
	mod_nearsighted = "Nearsighted", mod_ghost = "Ghost", mod_sudden_death = "Sudden Death", mod_chaos = "Chaos",
	mod_earthquake = "Earthquake", mod_flashlight = "Flashlight", mod_hardrock = "Hard Rock", mod_nofail = "Nofail",
	invert_mouse = "Invert Mouse"
}

var text_color:Color = Color(0.898039, 0.94902, 1)
var dim_color:Color = Color(0.69, 0.69, 0.74)

var index:ReplayIndex
var title:Label
var message:Label
var sort_box:OptionButton
var rows:VBoxContainer
var scroll:ScrollContainer

func _ready():
	index = ReplayIndex.new()
	add_child(index)
	index.connect("loaded", self, "_on_loaded")
	_build_ui()
	Rhythia.connect("selected_song_changed", self, "_on_song_changed")
	_on_song_changed()

func _on_song_changed(_song=null):
	index.load_song(Rhythia.selected_song)

func _on_loaded():
	if visible: _show_attempts()

func open():
	if !Rhythia.selected_song: return
	$"../Maps".visible = false
	visible = true
	get_node("/root/Menu/VersionNumber").self_modulate = Color(1, 1, 1, 0) # Comes back when the sidebar switches pages
	_show_attempts()

func close():
	get_node("/root/Menu/Sidebar").press(0, true)

func _input(event:InputEvent):
	if is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		get_tree().set_input_as_handled()
		close()

func _build_ui():
	theme = UI_THEME
	var root:VBoxContainer = VBoxContainer.new()
	root.set_anchors_and_margins_preset(Control.PRESET_WIDE, Control.PRESET_MODE_MINSIZE, 12)
	root.add_constant_override("separation", 8)
	add_child(root)
	
	var top:HBoxContainer = HBoxContainer.new()
	top.add_constant_override("separation", 10)
	root.add_child(top)
	var back:Button = _button("< Back", 90)
	back.connect("pressed", self, "close")
	top.add_child(back)
	title = _label("", text_color)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.clip_text = true
	top.add_child(title)
	sort_box = OptionButton.new()
	for s in SORTS: sort_box.add_item(s)
	sort_box.rect_min_size = Vector2(150, 32)
	sort_box.focus_mode = FOCUS_NONE
	_pad(sort_box)
	sort_box.connect("item_selected", self, "_on_sort_selected")
	top.add_child(sort_box)
	
	message = _label("", dim_color)
	root.add_child(message)
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.scroll_horizontal_enabled = false
	root.add_child(scroll)
	rows = VBoxContainer.new()
	rows.size_flags_horizontal = SIZE_EXPAND_FILL
	rows.add_constant_override("separation", 6)
	scroll.add_child(rows)

func _label(text:String, color:Color) -> Label:
	var label:Label = Label.new()
	label.text = text
	label.valign = Label.VALIGN_CENTER
	label.add_color_override("font_color", color)
	return label

func _button(text:String, width:float) -> Button:
	var button:Button = Button.new()
	button.text = text
	button.rect_min_size = Vector2(width, 32)
	button.focus_mode = FOCUS_NONE
	_pad(button)
	return button

# The theme's buttons have no space around their text
func _pad(button:Button):
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style:StyleBox = UI_THEME.get_stylebox(state, "Button").duplicate()
		style.content_margin_left = 10
		style.content_margin_right = 10
		button.add_stylebox_override(state, style)

func _on_sort_selected(_i=null):
	_show_attempts()

func _better(a:Dictionary, b:Dictionary) -> bool:
	if a.passed != b.passed: return a.passed
	if !a.passed and a.total != b.total: return a.total > b.total # Got further
	if a.misses != b.misses: return a.misses < b.misses
	if a.pauses != b.pauses: return a.pauses < b.pauses
	if a.combo != b.combo: return a.combo > b.combo
	return a.date > b.date

func _show_attempts():
	for n in rows.get_children():
		rows.remove_child(n)
		n.queue_free()
	scroll.scroll_vertical = 0
	title.text = Rhythia.selected_song.name
	if !index.ready:
		message.text = "Reading replays..."
		return
	
	_update_message()
	var list:Array = index.attempts.duplicate()
	if sort_box.selected == 1: list.sort_custom(self, "_better")
	var best = index.find_best()
	for i in range(min(list.size(), MAX_ROWS)): _add_row(list[i], list[i] == best)

func _update_message():
	if index.attempts.size() == 0:
		message.text = "No recorded attempts."
		if !Rhythia.record_replays: message.text += " Turn on replay recording in the settings to have them listed here."
		return
	var passes:int = 0
	for a in index.attempts:
		if a.passed: passes += 1
	message.text = "%d attempts, %d passed" % [index.attempts.size(), passes]
	if index.attempts.size() > MAX_ROWS: message.text += " (showing %d)" % MAX_ROWS

# The first click only asks, and is forgotten once the mouse leaves the button
func _on_delete_pressed(button:Button, attempt:Dictionary, panel:Control):
	if button.text == "Delete":
		button.text = "Sure?"
		return
	if !index.remove(attempt):
		button.text = "Delete"
		Globals.notify(Globals.NOTIFY_ERROR, "The replay could not be moved to the trash.", "Replay not deleted")
		return
	panel.queue_free() # The rest of the list stays where it is
	_update_message()

func _add_row(a:Dictionary, is_best:bool):
	var accuracy:float = float(a.hits) / a.total
	var grade:Array = GRADES[-1]
	for g in GRADES:
		if accuracy >= g[0]:
			grade = g
			break
	
	var style:StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.07, 0.1, 0.85)
	style.border_color = Color("6ff1ff") if is_best else (Color("77f379") if a.passed else Color("e24479"))
	style.border_width_left = 4
	if is_best: style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 14
	style.content_margin_right = 10
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	var panel:PanelContainer = PanelContainer.new()
	panel.add_stylebox_override("panel", style)
	panel.mouse_filter = MOUSE_FILTER_PASS
	var row:HBoxContainer = HBoxContainer.new()
	row.add_constant_override("separation", 12)
	row.mouse_filter = MOUSE_FILTER_PASS
	panel.add_child(row)
	
	_cell(row, grade[1], 28, Color(grade[2]))
	var result:String = "Passed" if a.passed else "Failed at %d%%" % int(100.0 * a.total / max(1, index.song.note_count))
	if is_best: result = "Best - " + result
	_cell(row, "%s\n%s" % [result, a.date.left(16)], 170, style.border_color)
	_cell(row, "%.2f%%\n%s/%s" % [accuracy * 100, Globals.comma_sep(a.hits), Globals.comma_sep(a.total)], 110, Color("9facff"))
	_cell(row, "Misses\n%s" % Globals.comma_sep(a.misses), 70, Color("ea4a4a") if a.misses != 0 else Color("91ff92"))
	_cell(row, "Max combo\n%s" % Globals.comma_sep(a.combo), 95, Color("5fb394"))
	_cell(row, "Pauses\n%s" % Globals.comma_sep(a.pauses), 65, Color("ff9df5") if a.pauses != 0 else dim_color)
	var input:Array = Replay.describe_input(a.input_flags, a.input_scale)
	var device:Label = _cell(row, "%s\n%s" % [input[0], input[1]], 95, Color("ffd479") if a.input_flags & Replay.INPUT_KNOWN else dim_color)
	device.hint_tooltip = input[2]
	device.mouse_filter = MOUSE_FILTER_PASS
	var mods:Label = _cell(row, _describe(a.state), 60, text_color)
	mods.size_flags_horizontal = SIZE_EXPAND_FILL
	mods.clip_text = true
	mods.hint_tooltip = mods.text
	mods.mouse_filter = MOUSE_FILTER_PASS
	
	var button:Button = _button("Watch", 90)
	button.size_flags_vertical = SIZE_SHRINK_CENTER
	button.connect("pressed", index, "watch", [a])
	row.add_child(button)
	var show:Button = _button("Open in explorer", 140)
	show.size_flags_vertical = SIZE_SHRINK_CENTER
	show.hint_tooltip = "Shows the replay file in your file manager"
	show.connect("pressed", index, "show_in_file_manager", [a])
	row.add_child(show)
	var delete:Button = _button("Delete", 80)
	delete.size_flags_vertical = SIZE_SHRINK_CENTER
	delete.hint_tooltip = "Moves the replay to the trash. Your personal best stays."
	delete.connect("pressed", self, "_on_delete_pressed", [delete, a, panel])
	delete.connect("mouse_exited", delete, "set_text", ["Delete"])
	row.add_child(delete)
	rows.add_child(panel)

func _cell(row:HBoxContainer, text:String, width:float, color:Color) -> Label:
	var label:Label = _label(text, color)
	label.rect_min_size.x = width
	label.size_flags_vertical = SIZE_FILL
	row.add_child(label)
	return label

# Speed on the first line, everything else that isn't default on the second
func _describe(state:String) -> String:
	var data:Dictionary = Rhythia.parse_pb_str(state)
	var speed:float = 1
	if data.get("mod_speed_level") == Globals.SPEED_CUSTOM: speed = data.custom_speed
	elif data.has("mod_speed_level"): speed = Globals.speed_multi[data.mod_speed_level]
	var mods:PoolStringArray = PoolStringArray()
	for key in MODS:
		if data.get(key): mods.append(MODS[key])
	if data.health_model == Globals.HP_OLD: mods.append("Old health")
	if data.start_offset != 0: mods.append("From %d:%02d" % [int(data.start_offset / 1000) / 60, int(data.start_offset / 1000) % 60])
	if data.get("note_hitbox_size", 1.14) != 1.14: mods.append("Hitbox %.2f" % data.note_hitbox_size)
	if data.get("hitwindow_ms", 55) != 55: mods.append("Hit window %d ms" % data.hitwindow_ms)
	return "Speed %d%%\n%s" % [int(round(speed * 100)), mods.join(", ") if mods.size() != 0 else "No modifiers"]
