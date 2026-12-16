extends MenuButton

# Picks what the map list is sorted by

const SORTS = [
	["difficulty", "Difficulty"], ["name", "Name"], ["mapper", "Mapper"], ["length", "Length"], ["notes", "Note count"],
	["added", "Date added"], ["plays", "Times played"], ["played", "Last played"], ["best", "Best result"]
]

onready var list = get_parent().get_parent().get_node("MapRegistry/S/VBoxContainer")

func _ready():
	hint_tooltip = "What the maps are sorted by. Favorites always come first."
	for i in range(SORTS.size()): get_popup().add_radio_check_item(SORTS[i][1], i)
	get_popup().connect("id_pressed", self, "_on_picked")
	_update()

func _on_picked(i:int):
	Rhythia.map_sort = SORTS[i][0]
	list.update_sort()
	_update()

func _update():
	for i in range(SORTS.size()):
		get_popup().set_item_checked(i, SORTS[i][0] == Rhythia.map_sort)
		if SORTS[i][0] == Rhythia.map_sort: text = SORTS[i][1].to_lower()
