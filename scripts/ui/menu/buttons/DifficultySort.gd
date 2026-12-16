extends CheckBox

# Turns the order of the map list around

onready var list = get_parent().get_parent().get_node("MapRegistry/S/VBoxContainer")

func _pressed():
	Rhythia.map_sort_reversed = pressed
	list.update_sort()
	_update()

func _ready():
	pressed = Rhythia.map_sort_reversed
	_update()

func _update():
	text = "reversed" if pressed else "normal"
	hint_tooltip = "Turns the order around"
