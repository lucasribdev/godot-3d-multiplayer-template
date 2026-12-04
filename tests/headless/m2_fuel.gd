extends Node

const YARD_SCENE := "res://scenes/tests/m2_fuel_yard.tscn"
const Yard := preload("res://scripts/vehicles/wheel_yard.gd")
const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")
const FuelTank := preload("res://scripts/vehicles/vehicle_fuel_tank.gd")

var _seats: VehicleSeats
var _car: Vehicle
var _tank: FuelTank
var _hud: Label


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var level := (load(YARD_SCENE) as PackedScene).instantiate()
	get_tree().root.add_child(level)
	get_tree().current_scene = level
	var yard: Yard = level.get_node("WheelYard")
	_seats = yard.seats
	_car = _seats.vehicle
	_tank = _car.fuel_tank
	_hud = level.get_node("FuelHUD/Status")
	level._on_host_pressed("M2Fuel", "blue")
	var player := _seats.players.get_node_or_null("1") as Character
	if not _require(player != null and _tank != null, "fuel scene and playable local host"):
		return
	if not _check_bounds() or not await _install_and_enter(yard, player):
		return
	if not await _drive_and_brake():
		return
	if not await _empty_tank():
		return
	Network.leave_game()
	await get_tree().process_frame
	if not _require(is_equal_approx(_tank.level_liters, 0.36), "new-session reset restores authored level"):
		return
	print("PASS M2 fuel tank and playable-host controls")
	get_tree().quit(0)


func _check_bounds() -> bool:
	if not _require(
		is_equal_approx(_tank.capacity_liters, 0.50) and is_equal_approx(_tank.level_liters, 0.36),
		"authored partial tank",
	):
		return false
	var accepted := _tank.accept_fuel(2.0)
	if not _require(
		is_equal_approx(accepted, 0.14) and is_equal_approx(_tank.level_liters, 0.50),
		"positive transfer accepts only the capacity remaining",
	):
		return false
	if not _require(
		(
			_tank.accept_fuel(1.0) == 0.0
			and _tank.accept_fuel(-0.1) == 0.0
			and _tank.accept_fuel(NAN) == 0.0
			and _tank.accept_fuel(INF) == 0.0
			and is_equal_approx(_tank.level_liters, 0.50)
		),
		"full tank and invalid offers",
	):
		return false
	_tank.initial_liters = 2.0
	_tank.reset_level()
	var clamped_full := is_equal_approx(_tank.level_liters, 0.50)
	_tank.initial_liters = -1.0
	_tank.reset_level()
	var clamped_empty := _tank.level_liters == 0.0
	_tank.initial_liters = 0.36
	_tank.reset_level()
	return _require(clamped_full and clamped_empty, "initial level clamps to both limits")


func _install_and_enter(yard: Yard, player: Character) -> bool:
	if not await _wait(_seats.is_parked, "parked before wheel setup"):
		return false
	_car.set_drive_command(1.0, 0.0, 0.0)
	if not _require(_car.engine_force == 0.0 and _car.brake == _car.BRAKE_FORCE, "R1 blocks a fueled car"):
		return false
	var wheel: Node3D = yard.get_node("Parts/LooseWheel")
	player.global_position = wheel.global_position + Vector3(-1.2, -0.36, 0.0)
	if not _require(
		yard.apply_action(player, Yard.Action.PICK_UP, &"yard_wheel_01") == Yard.Result.OK, "pickup in M2 yard"
	):
		return false
	player.global_position = _car.to_global(Vector3(-1.85, -0.34, 1.12))
	if not _require(
		yard.apply_action(player, Yard.Action.INSTALL, &"yard_wheel_01") == Yard.Result.OK, "install in R1"
	):
		return false
	player.global_position = _car.to_global(Vector3(1.7, -0.34, 0.70))
	_seats.request_entry(VehicleSeats.DRIVER)
	return await _wait(func(): return _seats.occupant(VehicleSeats.DRIVER) == 1, "local host in driver seat")


func _drive_and_brake() -> bool:
	await _ticks(20)
	if not _require(is_equal_approx(_tank.level_liters, 0.36), "parked without input keeps level"):
		return false
	return await _powered_segment("move_forward", 1.0) and await _powered_segment("move_backward", -1.0)


func _powered_segment(action: StringName, direction: float) -> bool:
	var start := _tank.level_liters
	var position := _car.global_position
	var forward := _car.global_basis.z
	var steps := 36
	var strength := 0.55
	var step_seconds := 1.0 / Engine.physics_ticks_per_second
	Input.action_press(action, strength)
	await _ticks(steps)
	var spent := start - _tank.level_liters
	var distance := (_car.global_position - position).dot(forward) * direction
	var powered := (
		is_equal_approx(spent, _tank.full_load_liters_per_second * strength * steps * step_seconds)
		and _car.engine_force * direction > 0.0
		and distance > 0.08
	)
	Input.action_release(action)
	var before_coasting := _tank.level_liters
	await _ticks(4)
	var coasted := _car.engine_force == 0.0 and _car.brake == 0.0 and _tank.level_liters == before_coasting
	Input.action_press(action, strength)
	Input.action_press("jump")
	var before_brake := _tank.level_liters
	await _ticks(5)
	var brake_precedence := _car.engine_force == 0.0 and _car.brake == _car.BRAKE_FORCE
	Input.action_release(action)
	var stopped := await _wait(_seats.is_parked, "stopped with brake after %s" % action)
	Input.action_release("jump")
	if not _require(stopped and powered, "%s spent %.6f L in %d steps over %.3f m" % [action, spent, steps, distance]):
		return false
	return (
		_require(coasted, "coasting without propulsion uses no fuel")
		and _require(
			brake_precedence and _tank.level_liters == before_brake, "brake with or without throttle uses no fuel"
		)
	)


func _empty_tank() -> bool:
	_tank.initial_liters = 0.025
	_tank.reset_level()
	_tank.initial_liters = 0.36
	Input.action_press("move_forward")
	var emptied := await _wait(func(): return _tank.level_liters == 0.0, "ran down to zero while driving")
	if not emptied:
		return false
	var speed_at_empty := _car.linear_velocity.length()
	var cut := _car.engine_force == 0.0 and _car.brake == 0.0 and speed_at_empty > 0.15
	await _ticks(4)
	var stayed_empty := _tank.level_liters == 0.0 and _car.engine_force == 0.0
	Input.action_press("jump")
	await _ticks(2)
	var brakes_at_empty := _car.brake == _car.BRAKE_FORCE and _car.engine_force == 0.0
	var stopped := await _wait(_seats.is_parked, "physical stop at zero liters")
	Input.action_release("move_forward")
	Input.action_release("jump")
	await get_tree().process_frame
	if not _require(
		cut and stayed_empty and brakes_at_empty and stopped, "zero cuts power while rolling and allows stop"
	):
		return false
	if not _require(_hud.visible and "Tanque vazio" in _hud.text and "Sem tração" in _hud.text, "empty HUD"):
		return false
	_car.required_wheel_installed = false
	_car.set_drive_command(1.0, 0.0, 0.0)
	await get_tree().process_frame
	if not _require(
		(
			_car.engine_force == 0.0
			and _car.brake == _car.BRAKE_FORCE
			and "Tanque vazio" in _hud.text
			and "R1 vazio" in _hud.text
		),
		"R1 still forces its brake and explains the block at zero liters",
	):
		return false
	_car.required_wheel_installed = true
	if not _require(is_equal_approx(_tank.accept_fuel(0.10), 0.10), "transfer accepts fuel into the empty tank"):
		return false
	Input.action_press("move_forward")
	await _ticks(6)
	var resumed := _car.engine_force > 0.0 and _tank.level_liters < 0.10
	Input.action_release("move_forward")
	return _require(resumed, "a host transfer restores propulsion on the same car")


func _ticks(count: int) -> void:
	for _step in count:
		await get_tree().physics_frame


func _wait(condition: Callable, description: String) -> bool:
	for _step in 240:
		if condition.call():
			return _require(true, description)
		await get_tree().physics_frame
	return _require(false, description)


func _require(ok: bool, description: String) -> bool:
	if ok:
		print("PASS ", description)
	else:
		push_error("FAIL " + description)
		get_tree().quit(1)
	return ok
