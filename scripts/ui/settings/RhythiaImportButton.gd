extends Button

# Asks what to bring over from Rhythia Plus or Rhythia, and shows how far it is

const RhythiaImport = preload("res://scripts/content/RhythiaImport.gd")
const UI_THEME = preload("res://uitheme.tres")

enum { CANCEL, OTHER_FOLDER, CONTENT, EVERYTHING }

var importer:RhythiaImport
var overlay:ColorRect
var label:Label
var bar:ProgressBar
var with_settings:bool = false
var busy:bool = false

func _ready():
	visible = OS.has_feature("pc")
	importer = RhythiaImport.new()
	add_child(importer)
	importer.connect("progress", self, "_on_progress")
	importer.connect("finished", self, "_on_finished")

func _pressed():
	if busy: return
	var found = RhythiaImport.find_folder()
	if found == null: _pick_folder()
	else: _ask(found[0], found[1])

func _pick_folder():
	Globals.notify(Globals.NOTIFY_INFO, "Pick the user folder of Rhythia Plus: the one with the maps, profiles and replays folders.", "Import from Rhythia")
	Globals.file_sel.open_folder(self, "_on_folder_selected", OS.get_user_data_dir().get_base_dir())

func _on_folder_selected(folder:String):
	if folder == "": return
	if RhythiaImport.has_data(folder): _ask(folder, "Rhythia")
	else: Globals.notify(Globals.NOTIFY_ERROR, "There are no Rhythia profiles or replays in\n%s" % folder, "Nothing to import")

func _ask(folder:String, game:String):
	busy = true
	var prompt = Globals.confirm_prompt
	prompt.open(
		"Found %d maps and %d replays of %s in\n%s\n\nYour current settings are kept as a profile called \"%s\"." % [
			RhythiaImport.list_maps(folder).size(), RhythiaImport.list_replays(folder).size(), game, folder, RhythiaImport.BACKUP_PROFILE
		],
		"Import from %s" % game,
		[{text = "Cancel"}, {text = "Other folder"}, {text = "Maps & replays"}, {text = "Everything"}]
	)
	prompt.s_alert.play()
	var choice:int = yield(prompt, "option_selected")
	prompt.close()
	if choice == CANCEL: prompt.s_back.play()
	else: prompt.s_next.play()
	yield(prompt, "done_closing")
	if choice == CANCEL: busy = false
	elif choice == OTHER_FOLDER:
		busy = false
		_pick_folder()
	else: start(folder, choice == EVERYTHING)

func start(folder:String, include_settings:bool):
	busy = true
	with_settings = include_settings
	_show_overlay()
	importer.import_content(folder)

func _show_overlay():
	overlay = ColorRect.new()
	overlay.color = Color(0, 0, 0, 0.8)
	overlay.theme = UI_THEME
	overlay.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	var box:VBoxContainer = VBoxContainer.new()
	box.rect_min_size = Vector2(420, 0)
	box.add_constant_override("separation", 12)
	label = Label.new()
	label.align = Label.ALIGN_CENTER
	label.add_color_override("font_color", Color.white)
	box.add_child(label)
	bar = ProgressBar.new()
	bar.percent_visible = false
	bar.rect_min_size.y = 16
	box.add_child(bar)
	var cancel:Button = Button.new()
	cancel.text = "Cancel"
	cancel.rect_min_size = Vector2(120, 34)
	cancel.size_flags_horizontal = SIZE_SHRINK_CENTER
	cancel.connect("pressed", importer, "cancel")
	box.add_child(cancel)
	var center:CenterContainer = CenterContainer.new()
	center.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	center.add_child(box)
	overlay.add_child(center)
	$"/root/Menu".add_child(overlay)

func _on_progress(text:String, done:int, total:int):
	label.text = "Importing...   %s: %d / %d" % [text, done + 1, total]
	bar.max_value = total
	bar.value = done

func _on_finished(result:Dictionary):
	var lines:PoolStringArray = PoolStringArray()
	lines.append(_count("Maps", result.maps, result.known_maps, result.failed_maps))
	var replays:String = _count("Replays", result.replays, result.known_replays, result.failed_replays)
	if result.empty_replays != 0: replays += ", %d without notes left out" % result.empty_replays
	lines.append(replays)
	
	if with_settings and !importer.cancelled:
		# The boxes on this page would put their old values back, so load the menu again
		$"/root/Menu".black_fade_target = true
		yield(get_tree().create_timer(0.35), "timeout")
		get_tree().change_scene("res://scenes/init.tscn")
		lines.append("Settings imported" if importer.import_settings(importer.folder) else "The settings could not be read")
	else:
		overlay.queue_free()
		if result.maps != 0:
			var list = $"/root/Menu/Main/Maps/MapRegistry/S/VBoxContainer"
			list.prepare_songs()
			list.build_list()
		if result.replays != 0: $"/root/Menu/Main/Attempts"._on_song_changed()
		busy = false
	var failed:bool = result.failed_maps + result.failed_replays != 0
	Globals.notify(Globals.NOTIFY_WARN if failed else Globals.NOTIFY_SUCCEED, lines.join("\n"), "Import cancelled" if importer.cancelled else "Import finished", 10)

func _count(what:String, added:int, known:int, failed:int) -> String:
	var text:String = "%s: %d added" % [what, added]
	if known != 0: text += ", %d already here" % known
	if failed != 0: text += ", %d failed (see the log)" % failed
	return text
