extends "res://scripts/vehicles/yard_carryable.gd"

@export var cargo_name := "Galão"
@export_range(0.0, 10.0, 0.01, "or_greater", "suffix:L") var initial_liters := 0.30

var level_liters := 0.0


func _ready() -> void:
	super()
	reset_to_spawn()


func reset_to_spawn() -> void:
	super()
	level_liters = maxf(initial_liters, 0.0) if is_finite(initial_liters) else 0.0


func cargo_label() -> String:
	return cargo_name
