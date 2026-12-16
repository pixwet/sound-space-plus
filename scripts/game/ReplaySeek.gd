extends CanvasLayer

# The seek bar of replays: click or drag on it to jump, or use the left and right arrow keys

const STEP = 1.0 / 60 # Seconds the game runs per step while catching up, the same as a frame
const JUMP_MS = 5000
const SHOW_SECONDS = 2.5 # How long the bar stays bright after the mouse moved
const UI_THEME = preload("res://uitheme.tres")

onready var game = get_parent()
onready var spawn = get_parent().get_node("Spawn")

var bar:Control
var fill:ColorRect
var label:Label
var input_text:String = ""
var shown_for:float = 0
var dragging:bool = false

func _ready():
	pause_mode = PAUSE_MODE_PROCESS # Works while the replay is paused
	layer = 50
	var root:Control = Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	add_child(root)
	
	bar = ColorRect.new()
	bar.color = Color(0, 0, 0, 0.55)
	bar.anchor_left = 0.15
	bar.anchor_right = 0.85
	bar.anchor_top = 1
	bar.anchor_bottom = 1
	bar.margin_top = -34
	bar.margin_bottom = -22
	bar.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	bar.connect("gui_input", self, "_on_bar_input")
	root.add_child(bar)
	fill = ColorRect.new()
	fill.color = Color("6ff1ff")
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.anchor_bottom = 1
	bar.add_child(fill)
	
	label = Label.new()
	label.theme = UI_THEME
	label.add_color_override("font_color", Color(0.9, 0.95, 1))
	label.add_color_override("font_color_shadow", Color(0, 0, 0, 0.8))
	label.anchor_left = 0.15
	label.anchor_right = 0.85
	label.anchor_top = 1
	label.anchor_bottom = 1
	label.margin_top = -60
	label.margin_bottom = -36
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(label)
	var input:Array = Replay.describe_input(Rhythia.replay.input_flags, Rhythia.replay.input_scale)
	if Rhythia.replay.input_flags & Replay.INPUT_KNOWN: input_text = "      Played with: " + input[0] + (", " + input[1] if input[1] != "" else "")
	_update(0)

func _end_ms() -> float:
	return max(Rhythia.replay.end_ms, 1)

func _process(delta:float):
	shown_for = max(shown_for - delta, 0)
	if shown_for == 0 and !dragging and Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE:
		Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	if !dragging: _update(spawn.rms / _end_ms())
	var bright:bool = shown_for > 0 or dragging
	bar.modulate.a = 1.0 if bright else 0.35
	label.visible = bright

func _update(fraction:float):
	fraction = clamp(fraction, 0, 1)
	fill.anchor_right = fraction
	fill.margin_right = 0
	label.text = "%s / %s      Left / Right: %d seconds, or click the bar%s" % [
		_time(fraction * _end_ms()), _time(_end_ms()), JUMP_MS / 1000, input_text
	]

func _time(ms:float) -> String:
	var s:int = int(max(ms, 0) / 1000)
	return "%d:%02d" % [s / 60, s % 60]

func _input(event:InputEvent):
	if event is InputEventMouseMotion:
		shown_for = SHOW_SECONDS
		if Input.get_mouse_mode() == Input.MOUSE_MODE_HIDDEN: Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	elif event is InputEventKey and event.pressed and (event.scancode == KEY_LEFT or event.scancode == KEY_RIGHT):
		get_tree().set_input_as_handled()
		shown_for = SHOW_SECONDS
		seek(spawn.rms + (JUMP_MS if event.scancode == KEY_RIGHT else -JUMP_MS))

func _on_bar_input(event:InputEvent):
	var fraction:float = clamp(bar.get_local_mouse_position().x / bar.rect_size.x, 0, 1)
	if event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
		dragging = event.pressed
		if event.pressed: _update(fraction)
		else: seek(fraction * _end_ms()) # Only once the button is let go, as every jump takes a moment
	elif event is InputEventMouseMotion and dragging:
		_update(fraction)

# Jumps to a time of the replay, in its own milliseconds (real time, not the song's)
func seek(target:float):
	if game.ending: return
	target = clamp(target, 0, _end_ms() - 500)
	var started:int = OS.get_ticks_msec()
	if target < spawn.rms:
		spawn.rewind()
		game.rewind()
		Rhythia.replay.rewind()
	spawn.seeking = true
	spawn.get_node("Music").stop()
	while spawn.rms + STEP * 1000 <= target and !game.ending: spawn.advance(STEP)
	spawn.seeking = false
	spawn.music_started = false # Starts again at the right place on the next frame
	spawn.last_usec = OS.get_ticks_usec()
	game.get_node("../Camera").fov = Rhythia.get("fov")
	game.update_hud()
	print("Replay jumped to %.0f ms in %d ms" % [target, OS.get_ticks_msec() - started])
