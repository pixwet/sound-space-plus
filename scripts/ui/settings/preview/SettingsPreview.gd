extends Control

# Shows how the game looks with the current settings, next to them.
# Uses the real song scene with its scripts taken out, so there's nothing to keep in sync by hand
# except for the movement of notes, cursor and camera (NoteManager.gd, Cursor.gd, Camera.gd).

const PreviewGame = preload("res://scripts/ui/settings/preview/PreviewGame.gd")
const PreviewSpawn = preload("res://scripts/ui/settings/preview/PreviewSpawn.gd")
const UI_THEME = preload("res://uitheme.tres")

const LAST_TAB = 3 # The tabs after "UI" have nothing to show here, and no room
const LEFT_SPACE = 575.0 # Taken up by the settings
const TOP_SPACE = 290.0 # The colorsets go across the whole page
const RIGHT_MARGIN = 26.0
const BOTTOM_MARGIN = 62.0
const MAX_WIDTH = 1000.0
const MIN_WIDTH = 320.0

const NOTE_STEP = 350.0 # ms between notes
const FIRST_NOTE = 1500.0
const LENGTH = 60000.0
const MISS_EVERY = 12
const MAX_NOTES = 64
const CENTER = Vector2(1, -1)
const POSITIONS = [
	Vector2(0, 0), Vector2(1, -1), Vector2(2, 0), Vector2(2, -2), Vector2(1, -2), Vector2(0, -1),
	Vector2(1, 0), Vector2(2, -1), Vector2(0.5, -1.5), Vector2(0, -2), Vector2(1.5, -0.5)
]

# Settings that are only read when something is created. Everything else is read every frame.
const HUD_SETTINGS = [
	"panel_bg", "panel_text", "unpause_fill_color", "unpause_empty_color", "how_to_quit", "combo_fill_color", "combo_empty_color",
	"acc_fill_color", "acc_empty_color", "giveup_text", "giveup_fill_color", "giveup_fill_color_end_skip", "timer_text",
	"timer_text_done", "timer_text_canskip", "timer_fg", "timer_bg", "timer_fg_done", "timer_bg_done", "timer_fg_canskip",
	"timer_bg_canskip", "miss_flash_color", "pause_used_color", "miss_text_color", "pause_text_color", "score_text_color",
	"grade_ss_saturation", "grade_ss_value", "grade_ss_shine", "grade_s_color", "grade_s_shine", "grade_a_color", "grade_b_color",
	"grade_c_color", "grade_d_color", "grade_f_color", "enable_grid", "enable_border", "show_left_panel", "show_right_panel",
	"show_letter_grade", "show_pauses", "show_misses", "show_accuracy_bar", "show_hp_bar", "show_timer", "attach_hp_to_grid", "attach_timer_to_grid",
	"simple_hud", "faraway_hud", "rainbow_hud", "show_config", "show_stats", "display_true_combo", "hitwindow_ms",
	"note_hitbox_size", "friend_position", "mod_speed_level", "custom_speed"
]
const WORLD_SETTINGS = ["disable_bg_effects", "glow", "bloom"]
const TRAIL_SETTINGS = ["show_cursor", "cursor_trail", "smart_trail", "trail_detail", "trail_mode_opacity", "trail_mode_scale", "cursor_scale"]
const IMAGE_EXTENSIONS = [".png", ".jpg", ".jpeg", ".webp", ".bmp"]

# Reading the files, creating the nodes and, most of all, compiling the shaders takes about two seconds in total.
# Files are read on a thread. The rest can't leave the main thread, so it's cut into steps that wait for a quiet moment.
enum { NOT_STARTED, LOADING, CREATING, REVEALING, READY }
const SONG_SCENE = "res://scenes/song.tscn"
const HUD_SCENE = "res://prefabs/game/HUD.tscn"
const SCORE_SCENE = "res://assets/notefx/score/score.tscn"
const QUIET_MS = 400 # How long after the last click, scroll or key press a step may start
const SLOW_STEP_MS = 30 # Steps that took longer than this are followed by a break
const BREAK_MS = 100

onready var tabs:TabContainer = $"../S/F/TabContainer"

var frame:Panel
var container:ViewportContainer
var viewport:Viewport
var toggle:Button
var cover:Label

var stage:int = NOT_STARTED
var waiting_for:Array = []
var resources:Dictionary = {} # Kept, or every rebuild would read them from the disk again
var hidden_parts:Array = [] # [node, its layers]
var last_input:int = -QUIET_MS
var next_step:int = 0
var step_started:int = 0

var song:Spatial
var camera:Camera
var game:PreviewGame
var spawn:PreviewSpawn
var hud:Spatial
var world:Node
var cursor:Spatial
var cursor_mesh:MeshInstance
var trail_base:Spatial
var notes:MultiMeshInstance
var approach_squares:MultiMeshInstance
var spawn_effect:MultiMeshInstance

var note_solid_mat:Material
var note_transparent_mat:Material
var grid_transforms:Dictionary = {}
var grid_colors:Dictionary = {}
var default_cursor_image:Texture
var hit_effect:Spatial
var miss_effect:Spatial
var score_effect:Spatial

var signatures:Dictionary = {}
var until_check:float = 0
var image_paths:Array = []
var image_times:Dictionary = {} # path -> when the file was changed
var next_image:int = 0
var next_note:int = 0
var last_color:Color = Color(1, 1, 1)

var trail_cache:Array = []
var trail_parts:Array = []
var trail_running:bool = false
var last_cursor:Vector3 = Vector3()
var last_rotation:float = 0

func _ready():
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	
	frame = Panel.new()
	frame.mouse_filter = MOUSE_FILTER_IGNORE
	var style:StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0)
	style.border_color = Color(0.45, 0.4, 0.5)
	style.set_border_width_all(2)
	style.set_expand_margin_all(2)
	frame.add_stylebox_override("panel", style)
	add_child(frame)
	
	container = ViewportContainer.new()
	container.stretch = true
	container.mouse_filter = MOUSE_FILTER_IGNORE
	container.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	frame.add_child(container)
	container.set_process_input(false)
	container.set_process_unhandled_input(false)
	viewport = Viewport.new()
	viewport.own_world = true
	viewport.gui_disable_input = true
	viewport.msaa = get_viewport().msaa
	container.add_child(viewport)
	
	# The parts are already drawn below this while they are being prepared
	cover = Label.new()
	cover.theme = UI_THEME
	cover.text = "Loading preview..."
	cover.align = Label.ALIGN_CENTER
	cover.valign = Label.VALIGN_CENTER
	cover.add_color_override("font_color", Color(0.69, 0.69, 0.74))
	var cover_style:StyleBoxFlat = StyleBoxFlat.new()
	cover_style.bg_color = Color(0, 0, 0)
	cover.add_stylebox_override("normal", cover_style)
	cover.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	frame.add_child(cover)
	
	for image in ["custombg", "note", "hit", "miss", "cursor", "trail"]:
		for extension in IMAGE_EXTENSIONS: image_paths.append(Globals.p("user://" + image + extension))
	
	toggle = Button.new()
	toggle.theme = UI_THEME
	toggle.focus_mode = FOCUS_NONE
	toggle.connect("pressed", self, "_on_toggle_pressed")
	add_child(toggle)
	_update_state()

func _exit_tree():
	if song and !song.is_inside_tree(): song.free()
	for effect in [hit_effect, miss_effect, score_effect]:
		if effect: effect.free()
	for part in trail_parts:
		if is_instance_valid(part) and !part.is_inside_tree(): part.free()

func _on_toggle_pressed():
	Rhythia.settings_preview = !Rhythia.settings_preview
	_update_state()

func _process(delta:float):
	_update_state()
	if !frame.visible: return
	if stage != READY:
		_prepare()
		return
	
	_check_image()
	until_check -= delta
	if until_check <= 0:
		until_check = 0.25
		if _is_quiet(): _apply_changes(true)
	_advance(delta)

# --- Layout

func _update_state():
	var fits:bool = is_visible_in_tree() and tabs.current_tab <= LAST_TAB
	var width:float = min(rect_size.x - LEFT_SPACE - RIGHT_MARGIN, MAX_WIDTH)
	width = min(width, (rect_size.y - TOP_SPACE - BOTTOM_MARGIN) * 16 / 9)
	if width < MIN_WIDTH: fits = false
	var shown:bool = fits and Rhythia.settings_preview
	
	toggle.visible = fits
	if fits:
		var size:Vector2 = Vector2(width, width * 9 / 16).floor()
		var position:Vector2 = rect_size - Vector2(RIGHT_MARGIN, BOTTOM_MARGIN) - size
		if frame.rect_size != size: frame.rect_size = size
		frame.rect_position = position.floor()
		toggle.text = "  Hide preview  " if shown else "  Show preview  "
		toggle.rect_size = Vector2(0, 26)
		toggle.rect_position = position + Vector2(size.x - toggle.rect_size.x - 8, 8 if shown else size.y - 34)
	
	if shown == frame.visible: return
	frame.visible = shown
	if !song or stage < REVEALING: return # Not in the tree yet
	if shown: viewport.add_child(song)
	elif song.is_inside_tree(): viewport.remove_child(song)

# --- Setup

func _input(event:InputEvent):
	if event is InputEventMouseButton or event is InputEventKey: last_input = OS.get_ticks_msec()

# Rebuilding something takes long enough to be felt while clicking through the settings
func _is_quiet() -> bool:
	return OS.get_ticks_msec() - last_input >= QUIET_MS and !Input.is_mouse_button_pressed(BUTTON_LEFT)

# Called every frame until everything is there. Does at most one thing at a time.
func _prepare():
	var now:int = OS.get_ticks_msec()
	if step_started != 0:
		if now - step_started > SLOW_STEP_MS: next_step = now + BREAK_MS
		step_started = 0
	
	if stage == NOT_STARTED:
		waiting_for = [
			SONG_SCENE, HUD_SCENE, SCORE_SCENE, Rhythia.selected_space.path, Rhythia.selected_hit_effect.path, Rhythia.selected_miss_effect.path
		]
		if !("user://" in Rhythia.selected_mesh.path): waiting_for.append(Rhythia.selected_mesh.path)
		for path in waiting_for: RQueue.queue_resource(path)
		for path in image_paths: _check_image() # Once through all of them
		stage = LOADING
	elif stage == LOADING:
		for i in range(waiting_for.size() - 1, -1, -1):
			if !RQueue.is_ready(waiting_for[i]): continue
			resources[waiting_for[i]] = RQueue.get_resource(waiting_for[i])
			waiting_for.remove(i)
		if waiting_for.size() == 0: stage = CREATING
	elif now >= next_step and _is_quiet():
		step_started = now
		if stage == CREATING: _create_next()
		else: _reveal_next()

func _create_next():
	if !song: _build()
	elif _apply_changes(true): return
	else:
		# Every part that gets drawn for the first time can need a shader, so they are shown one by one
		viewport.add_child(song)
		spawn.ms = FIRST_NOTE - 100 # With notes on the screen
		_advance(0)
		_hide_parts(song)
		stage = REVEALING

func _hide_parts(node:Node):
	if node in trail_parts: return # Look the same as the one they are copied from
	if node is VisualInstance:
		hidden_parts.append([node, node.layers])
		node.layers = 0
	for n in node.get_children(): _hide_parts(n)

func _reveal_next():
	if hidden_parts.size() != 0:
		var part:Array = hidden_parts.pop_front()
		if is_instance_valid(part[0]): part[0].layers = part[1]
	elif signatures.get("effects_shown") == null:
		signatures.effects_shown = true
		var place:Vector3 = spawn.global_transform * Vector3(CENTER.x, CENTER.y, 0.002)
		if Rhythia.show_hit_effect: hit_effect.duplicate().spawn(game, place, last_color, Rhythia.selected_hit_effect.id, false)
		if Rhythia.show_miss_effect: miss_effect.duplicate().spawn(spawn, Vector3(CENTER.x, CENTER.y, 0.002), last_color, Rhythia.selected_miss_effect.id, true)
		if Rhythia.score_popup: score_effect.duplicate().spawn(game, place, last_color, 50)
	elif spawn.ms < FIRST_NOTE + NOTE_STEP * 2:
		_advance(0.02) # Some things only show up once notes are hit
	else:
		_restart()
		until_check = 0
		cover.visible = false
		stage = READY

func _build():
	song = resources[SONG_SCENE].instance()
	camera = song.get_node("Camera")
	var old_spawn:Node = song.get_node("Game/Spawn")
	note_solid_mat = old_spawn.note_solid_mat
	note_transparent_mat = old_spawn.note_transparent_mat
	var square_mat:Material = old_spawn.asq_mat
	for effect in [old_spawn.hitEffect, old_spawn.missEffect, old_spawn.scoreEffect]: effect.free()
	
	for path in [
		"SpinPos", "AbsCamera", "AltCam", "Camera/RayCast", "Game/Area", "Game/Avatar", "Game/Mask", "Game/HUD", "Game/BlackFade", "Game/ForceMatLoad",
		"Game/Spawn/Label", "Game/Spawn/HitSounds", "Game/Spawn/Music", "Game/Spawn/Miss", "Game/Spawn/Hit", "Game/Spawn/Miss2D",
		"Game/Spawn/Hit2D", "Game/Spawn/Hit2D2", "Game/Spawn/Note", "Game/Spawn/Cursor/Mesh2", "Game/Spawn/Cursor/VisualPos",
		"Game/Spawn/Cursor/L"
	]: song.get_node(path).free()
	for path in [".", "Camera", "Game/Spawn/Cursor"]: song.get_node(path).set_script(null)
	song.get_node("Game").set_script(PreviewGame)
	old_spawn.set_script(PreviewSpawn)
	
	game = song.get_node("Game")
	game.last_ms = LENGTH
	spawn = song.get_node("Game/Spawn")
	cursor = spawn.get_node("Cursor")
	cursor_mesh = cursor.get_node("Mesh")
	trail_base = game.get_node("CursorTrail")
	notes = spawn.get_node("Notes")
	approach_squares = spawn.get_node("ASq")
	spawn_effect = spawn.get_node("SpawnEffect")
	default_cursor_image = cursor_mesh.get("material/0").albedo_texture
	for n in ["Inner", "Outer"]:
		grid_transforms[n] = spawn.get_node(n).transform
		grid_colors[n] = spawn.get_node(n).get("material/0").albedo_color
	
	var square:QuadMesh = QuadMesh.new()
	square.size = Vector2(3.35, 3.35)
	square.surface_set_material(0, square_mat)
	approach_squares.multimesh = _new_multimesh(square)
	spawn_effect.multimesh = _new_multimesh(spawn_effect.multimesh.mesh)
	score_effect = resources[SCORE_SCENE].instance()
	
	signatures = {}
	spawn.ms = 0
	next_note = 0

func _new_multimesh(mesh:Mesh) -> MultiMesh:
	var multimesh:MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.color_format = MultiMesh.COLOR_FLOAT
	multimesh.mesh = mesh
	multimesh.instance_count = MAX_NOTES
	multimesh.visible_instance_count = 0
	return multimesh

# Rebuilds what has changed. Only the first such part if one_only is set. Returns whether there was any.
func _apply_changes(one_only:bool=false) -> bool:
	var found:bool = false
	for part in ["world", "notes", "effects", "cursor", "hud"]:
		if !_apply_change(part): continue
		found = true
		if one_only: break
	return found

func _apply_change(part:String) -> bool:
	match part:
		"world":
			if !_changed(part, WORLD_SETTINGS, [Rhythia.selected_space.id, Rhythia.selected_colorset.id], ["custombg"]): return false
			_build_world()
		"notes":
			if !_changed(part, [], [Rhythia.selected_mesh.id], ["note"]): return false
			_build_notes()
		"effects":
			if !_changed(part, [], [Rhythia.selected_hit_effect.id, Rhythia.selected_miss_effect.id], ["hit", "miss"]): return false
			_build_effects()
		"cursor":
			if !_changed(part, TRAIL_SETTINGS, [], ["cursor", "trail"]): return false
			_build_cursor()
		"hud":
			if !_changed(part, HUD_SETTINGS, [], []): return false
			_build_hud()
	return true

# One file per frame, as looking at all of them takes longer than a frame
func _check_image():
	var path:String = image_paths[next_image]
	next_image = (next_image + 1) % image_paths.size()
	var file:File = File.new()
	if file.file_exists(path): image_times[path] = file.get_modified_time(path)
	else: image_times.erase(path)

func _changed(name:String, settings:Array, values:Array, images:Array) -> bool:
	for s in settings: values.append(Rhythia.get(s))
	for image in images:
		for extension in IMAGE_EXTENSIONS:
			var path:String = Globals.p("user://" + image + extension)
			if image_times.has(path): values.append(path + str(image_times[path]))
	var signature:String = str(values)
	if signatures.get(name) == signature: return false
	signatures[name] = signature
	return true

func _build_world():
	if world:
		song.remove_child(world)
		world.queue_free()
		world = null
	var path:String = Rhythia.selected_space.path
	if path.find("seethrough") != -1: return # Would make the menu itself transparent
	world = load(path).instance()
	world.name = "Space"
	# The glow settings are written into the environment, which the game would otherwise share with this one
	var environments:Array = [world]
	while environments.size() != 0:
		var n:Node = environments.pop_back()
		if n is WorldEnvironment and n.environment: n.environment = n.environment.duplicate()
		environments.append_array(n.get_children())
	song.add_child(world)

func _build_hud():
	if hud:
		game.remove_child(hud)
		hud.queue_free()
		for n in ["EnergyHud", "TimerHud"]: # These can be moved to the grid
			if spawn.has_node(n):
				var moved:Node = spawn.get_node(n)
				spawn.remove_child(moved)
				moved.queue_free()
	for n in grid_transforms:
		spawn.get_node(n).visible = true
		spawn.get_node(n).transform = grid_transforms[n]
	hud = resources[HUD_SCENE].instance()
	hud.name = "HUD"
	# An unfinished second playfield that loads the selected song, which there may not be
	for n in ["ApproachVP", "ApproachHud"]:
		if hud.has_node(n): hud.get_node(n).free()
	# They only have flat things in them, and the buffers for anything else take long to create
	for n in hud.get_children():
		if n is Viewport: n.usage = Viewport.USAGE_2D
	game.add_child(hud)
	if song.is_inside_tree(): hud.update_static_values()

func _build_notes():
	var mesh:Mesh
	if "user://" in Rhythia.selected_mesh.path: mesh = ObjParse.load_obj(Rhythia.selected_mesh.path)
	else: mesh = load(Rhythia.selected_mesh.path)
	if !mesh: mesh = load("res://assets/blocks/rounded.obj")
	var image = Globals.imageLoader.load_if_exists("user://note")
	for mat in [note_solid_mat, note_transparent_mat]:
		mat.set_shader_param("image", image)
		mat.set_shader_param("use_image", image != null)
	for i in range(min(mesh.get_surface_count(), 3)):
		mesh.surface_set_material(i, note_transparent_mat if i == 1 else note_solid_mat)
	notes.multimesh = _new_multimesh(mesh)

func _build_effects():
	for effect in [hit_effect, miss_effect]:
		if effect: effect.free()
	hit_effect = load(Rhythia.selected_hit_effect.path).instance()
	if hit_effect.has_method("setup"): hit_effect.setup(Rhythia.selected_hit_effect.id, false)
	miss_effect = load(Rhythia.selected_miss_effect.path).instance()
	if miss_effect.has_method("setup"): miss_effect.setup(Rhythia.selected_miss_effect.id, true)
	spawn.matcache_hit = {}
	spawn.matcache_miss = {}

func _build_cursor():
	var image = Globals.imageLoader.load_if_exists("user://cursor")
	var trail_image = Globals.imageLoader.load_if_exists("user://trail")
	cursor.visible = Rhythia.show_cursor
	cursor_mesh.scale = Vector3.ONE * Rhythia.cursor_scale
	cursor_mesh.get("material/0").albedo_texture = image if image else default_cursor_image
	cursor_mesh.get("material/0").albedo_color = Color(1, 1, 1)
	trail_base.get_node("Mesh").get("material/0").albedo_texture = trail_image if trail_image else cursor_mesh.get("material/0").albedo_texture
	
	for part in trail_parts: part.queue_free()
	trail_parts = []
	trail_cache = []
	trail_running = false
	if Rhythia.show_cursor and Rhythia.cursor_trail and !Rhythia.smart_trail and trail_base.is_inside_tree():
		for i in range(Rhythia.trail_detail):
			var part:Spatial = _new_trail_part()
			part.offset = i / max(Rhythia.trail_detail - 1.0, 1)
			part.start()

func _new_trail_part() -> Spatial:
	var part:Spatial = trail_base.duplicate()
	game.add_child(part)
	trail_parts.append(part)
	return part

# --- Every frame

func _note_time(i:int) -> float:
	return FIRST_NOTE + i * NOTE_STEP

func _is_missed(i:int) -> bool:
	return i % MISS_EVERY == MISS_EVERY - 1

func _note_color(i:int) -> Color:
	var colors:Array = Rhythia.selected_colorset.colors
	return colors[i % colors.size()]

# Where the cursor is when a note arrives
func _aim(i:int) -> Vector2:
	if i < 0: return CENTER
	if _is_missed(i): i -= 1
	return POSITIONS[i % POSITIONS.size()]

func _advance(delta:float):
	# Set up while outside of the tree, where it can't start yet
	if signatures.get("started") == null:
		signatures.started = true
		hud.update_static_values()
		_build_cursor()
	
	spawn.ms += min(delta, 0.1) * 1000
	if spawn.ms > LENGTH:
		_restart()
	
	_move_cursor(delta)
	_judge_notes()
	_move_notes()
	_move_camera(delta)
	_update_trail(delta)
	hud.update_timer(spawn.ms)
	for n in grid_colors:
		spawn.get_node(n).get("material/0").albedo_color = Color.from_hsv(Rhythia.rainbow_t * 0.1, 0.65, 1) if Rhythia.rainbow_grid else grid_colors[n]
	song.get_node("Camera/VHS").visible = Rhythia.vhs_shader

func _restart():
	spawn.ms = 0
	next_note = 0
	for value in ["hits", "misses", "total_notes", "combo", "lvl_progress", "score"]: game.set(value, 0)
	game.combo_level = 1
	game.energy = game.max_energy
	hud.update_static_values()

func _move_cursor(delta:float):
	var i:int = int(max(0, ceil((spawn.ms - FIRST_NOTE) / NOTE_STEP)))
	var t:float = clamp(1 - (_note_time(i) - spawn.ms) / NOTE_STEP, 0, 1)
	var position:Vector2 = _aim(i - 1).linear_interpolate(_aim(i), smoothstep(0, 0.9, t))
	var moved:Vector2 = position - Vector2(cursor.transform.origin.x, cursor.transform.origin.y)
	cursor.transform.origin = Vector3(position.x, position.y, 0)
	
	if Rhythia.cursor_face_velocity:
		if moved.length() > 0.001:
			var angle:float = rad2deg(Vector2(moved.x, -moved.y).angle()) + 180
			cursor_mesh.rotation_degrees.x += (angle - cursor_mesh.rotation_degrees.x) * 0.025
	elif Rhythia.cursor_spin != 0: cursor_mesh.rotate_z(deg2rad(-delta * Rhythia.cursor_spin))
	
	var color:Color = Color(1, 1, 1)
	match Rhythia.cursor_color_type:
		Globals.CURSOR_RAINBOW: color = Color.from_hsv(Rhythia.rainbow_t * 0.1, 0.65, 1)
		Globals.CURSOR_NOTE_COLOR: color = last_color
		Globals.CURSOR_CUSTOM_COLOR: color = Rhythia.cursor_color
	cursor_mesh.get("material/0").albedo_color = color

func _judge_notes():
	while _note_time(next_note) <= spawn.ms:
		var missed:bool = _is_missed(next_note)
		if missed and spawn.ms <= _note_time(next_note) + min(Rhythia.hitwindow_ms, NOTE_STEP * 0.9): return
		var color:Color = _note_color(next_note)
		var position:Vector2 = POSITIONS[next_note % POSITIONS.size()]
		game.total_notes += 1
		if missed:
			game.misses += 1
			game.combo = 0
			game.lvl_progress = 0
			game.combo_level = int(max(1, game.combo_level - 1))
			game.energy = max(1, game.energy - 1)
			if Rhythia.show_miss_effect: miss_effect.duplicate().spawn(spawn, Vector3(position.x, position.y, 0.002), color, Rhythia.selected_miss_effect.id, true)
			game.emit_signal("miss", color)
		else:
			last_color = color
			game.hits += 1
			game.combo += 1
			game.energy = min(game.max_energy, game.energy + 0.5)
			if game.combo_level != 8:
				game.lvl_progress += 1
				if game.lvl_progress == 10:
					game.combo_level += 1
					game.lvl_progress = 10 if game.combo_level == 8 else 0
			game.score += 50 * game.combo_level
			var place:Vector3 = cursor.global_transform.origin if Rhythia.hit_effect_at_cursor else spawn.global_transform * Vector3(position.x, position.y, 0)
			place.z = 0.002
			if Rhythia.show_hit_effect: hit_effect.duplicate().spawn(game, place, color, Rhythia.selected_hit_effect.id, false)
			if Rhythia.score_popup: score_effect.duplicate().spawn(game, place, color, 50 * game.combo_level)
			if Rhythia.hit_fov:
				if Rhythia.hit_fov_additive: camera.fov += Rhythia.hit_fov_amplifier
				elif Rhythia.hit_fov_exponential: camera.fov = min(camera.fov * Rhythia.hit_fov_amplifier, 170)
				else: camera.fov = Rhythia.fov - Rhythia.hit_fov_amplifier
			game.emit_signal("hit", color)
		hud.update_static_values()
		next_note += 1

func _linstep(a:float, b:float, x:float) -> float:
	if a == b: return float(x >= a)
	return clamp((x - a) / (b - a), 0, 1)

func _move_notes():
	var rate:float = Rhythia.approach_rate
	var distance:float = Rhythia.spawn_distance
	var fade:float = Rhythia.fade_length
	var pushback:float = 4.0 if Rhythia.do_note_pushback else 0.1
	var scale:Vector3 = Vector3.ONE * 0.45 * Rhythia.note_size * (Rhythia.note_hitbox_size / 1.14)
	var spin:Vector3 = Vector3(Rhythia.note_spin_x, Rhythia.note_spin_y, Rhythia.note_spin_z) / 2000
	var frames_per_ms:float = max(Engine.get_frames_per_second(), 1) / 1000.0 # The spin is per frame in the game as well
	var shown:int = 0
	approach_squares.visible = Rhythia.note_visual_approach
	spawn_effect.visible = Rhythia.note_spawn_effect
	
	for i in range(next_note, next_note + MAX_NOTES):
		if rate == 0 or shown == MAX_NOTES: break
		var left:float = _note_time(i) - spawn.ms
		var z:float = rate * left / 1000
		if rate > 0 and z > distance: break
		if rate < 0 and z < -50: break
		if rate > 0 and z < -pushback or rate < 0 and z > 0.1: continue
		
		var position:Vector2 = POSITIONS[i % POSITIONS.size()]
		var color:Color = _note_color(i)
		if Rhythia.highlight_next_note and i == next_note:
			color = Color(Rhythia.next_note_color.r, Rhythia.next_note_color.g, Rhythia.next_note_color.b, color.a)
		var alpha:float = Rhythia.note_opacity
		if fade != 0 and rate > 0: alpha *= pow(_linstep(distance, distance * (1 - fade), z), 1.3)
		if Rhythia.half_ghost: alpha = min(alpha, (0.2 + 0.8 * pow(_linstep(3.0 / 50 * rate, 12.0 / 50 * rate, z), 1.3)) * Rhythia.note_opacity)
		
		var age:float = (distance / abs(rate) * 1000 - left) * frames_per_ms
		var basis:Basis = Basis().scaled(scale)
		if spin != Vector3.ZERO: basis = Basis(Vector3(fmod(spin.x * age, TAU), fmod(spin.y * age, TAU), fmod(spin.z * age, TAU))) * basis
		var origin:Vector3 = Vector3(position.x, position.y, -z)
		notes.multimesh.set_instance_transform(shown, Transform(basis, origin))
		notes.multimesh.set_instance_color(shown, Color(color.r, color.g, color.b, color.a * alpha))
		
		if Rhythia.note_visual_approach:
			var size:float = (_linstep(0, distance, z) + 0.6) * 0.4
			approach_squares.multimesh.set_instance_transform(shown, Transform(
				Basis().scaled(Vector3.ONE * size), origin if Rhythia.visual_approach_follow else Vector3(origin.x, origin.y, 0)
			))
			approach_squares.multimesh.set_instance_color(shown, Color(1, 1, 1, pow(_linstep(distance, 0, z), 1.7)))
		if Rhythia.note_spawn_effect:
			var t:float = 1 - clamp(4 * (distance - z) / distance, 0, 1)
			var effect_basis:Basis = Basis().scaled(Vector3.ONE * Rhythia.note_size).scaled(Vector3(t, 0.9 + 0.1 * t, 1))
			spawn_effect.multimesh.set_instance_transform(shown, Transform(effect_basis.rotated(Vector3(1, 0, 0), PI / 2), origin))
			spawn_effect.multimesh.set_instance_color(shown, color)
		shown += 1
	notes.multimesh.visible_instance_count = shown
	approach_squares.multimesh.visible_instance_count = shown
	spawn_effect.multimesh.visible_instance_count = shown

func _move_camera(delta:float):
	var off:Vector3 = cursor.transform.origin - Vector3(CENTER.x, CENTER.y, 0)
	var parallax:float = Rhythia.parallax * 0.025
	if Rhythia.cam_unlock:
		camera.look_at_from_position(Vector3(off.x * parallax, off.y * parallax, 3.5), off, Vector3.UP)
		camera.transform.origin += camera.transform.basis.z / 4
	else: camera.transform = Transform(Basis(), Vector3(off.x * parallax, off.y * parallax, 3.75))
	hud.transform.origin.x = -off.x * Rhythia.ui_parallax * 0.025
	hud.transform.origin.y = -off.y * Rhythia.ui_parallax * 0.025
	spawn.transform.origin = Vector3(-off.x * Rhythia.grid_parallax * 0.025 - 1, -off.y * Rhythia.grid_parallax * 0.025 + 1, 0)
	
	# The game does this in physics steps
	if !Rhythia.hit_fov or Rhythia.hit_fov_decay <= 1: camera.fov = Rhythia.fov
	else: camera.fov = lerp(Rhythia.fov, camera.fov, pow(1 - 1 / Rhythia.hit_fov_decay, delta * Engine.iterations_per_second))

func _update_trail(delta:float):
	var position:Vector3 = cursor.global_transform.origin
	var rotation:float = cursor_mesh.rotation_degrees.x
	if trail_running and Rhythia.show_cursor and Rhythia.cursor_trail and Rhythia.smart_trail:
		var turned:float = PI * Rhythia.cursor_scale * abs(rotation - last_rotation) / 360
		var amount:int = int(min(ceil(Rhythia.trail_detail * max((position - last_cursor).length(), turned)), 120))
		for i in range(amount):
			var t:float = float(i) / amount
			var part:Spatial
			if trail_cache.size() != 0: part = trail_cache.pop_back()
			else:
				part = _new_trail_part()
				part.connect("cache_me", self, "_on_trail_part_done", [part])
			part.start_smart(t * delta, position.linear_interpolate(last_cursor, t), lerp(rotation, last_rotation, t))
	trail_running = true
	last_cursor = position
	last_rotation = rotation

func _on_trail_part_done(part:Spatial):
	if trail_parts.has(part): trail_cache.append(part)
