extends HBoxContainer

# The buttons under the personal best: its replay, and the list of all attempts

onready var page:Control = $"/root/Menu/Main/Attempts"

func _ready():
	$Replay.connect("pressed", self, "_on_replay_pressed")
	$Attempts.connect("pressed", self, "_on_attempts_pressed")
	Rhythia.connect("selected_song_changed", self, "_update")
	Rhythia.connect("mods_changed", self, "_update")
	# The page is further down in the tree, so it isn't set up yet
	yield(get_tree(), "idle_frame")
	page.index.connect("loaded", self, "_update")
	page.index.connect("removed", self, "_update")
	_update()

func _update(_v=null):
	if !page.index: return
	var best = page.index.find_best()
	$Replay.disabled = best == null
	$Replay.hint_tooltip = "Watch the replay of your best attempt with these modifiers" if best else "There is no replay of your best attempt with these modifiers"
	var ready:bool = page.index.ready and page.index.song == Rhythia.selected_song
	$Attempts.text = "Attempts (%d)" % page.index.attempts.size() if ready else "Attempts"

func _on_replay_pressed():
	var best = page.index.find_best()
	if best: page.index.watch(best)

func _on_attempts_pressed():
	page.open()
