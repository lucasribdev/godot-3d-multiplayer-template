extends Node

@export_range(0.0, 100.0, 0.01, "or_greater", "suffix:L") var capacity_liters := 1.0:
	set(value):
		capacity_liters = maxf(value, 0.0) if is_finite(value) else 0.0
		_level_liters = minf(_level_liters, capacity_liters)

@export_range(0.0, 100.0, 0.01, "or_greater", "suffix:L") var initial_liters := 1.0
@export_range(0.0, 10.0, 0.01, "or_greater", "suffix:L/s") var full_load_liters_per_second := 0.12

var level_liters: float:
	get:
		return _level_liters

var _level_liters := 0.0


func _ready() -> void:
	reset_level()


func reset_level() -> void:
	_level_liters = clampf(initial_liters, 0.0, capacity_liters) if is_finite(initial_liters) else 0.0


## Receives a finite positive offer from a host-side source and returns the accepted liters.
func accept_fuel(offered_liters: float) -> float:
	if not is_finite(offered_liters) or offered_liters <= 0.0:
		return 0.0
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return 0.0
	var accepted := minf(offered_liters, capacity_liters - _level_liters)
	var previous := _level_liters
	_level_liters = minf(previous + accepted, capacity_liters)
	return minf(_level_liters - previous, accepted)


func apply_replica_level(liters: float) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_level_liters = clampf(liters, 0.0, capacity_liters)


## Called once by the simulating vehicle with the load remaining after the drive gates.
func consume_propulsion(delta: float, load_fraction: float) -> void:
	if not is_finite(full_load_liters_per_second) or full_load_liters_per_second <= 0.0:
		return
	_level_liters = maxf(0.0, _level_liters - full_load_liters_per_second * load_fraction * delta)
