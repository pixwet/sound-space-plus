extends Spatial

# Stands in for Game.gd in the settings preview: the HUD, worlds and hit effects read these

signal hit
signal miss

var hits:float = 0
var misses:float = 0
var total_notes:float = 0
var energy:float = 5
var max_energy:float = 5
var combo:int = 0
var combo_level:int = 1
var lvl_progress:int = 0
var score:int = 0
var last_ms:float = 0
var giving_up:float = 0
