extends Node

const Yard := preload("res://scripts/vehicles/fuel_yard.gd")
const FuelCan := preload("res://scripts/vehicles/fuel_can.gd")
const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")
const Wheel := preload("res://scripts/vehicles/modular_wheel.gd")
const SCENE := preload("res://scenes/tests/m2_fuel_yard.tscn")
const TOLERANCE := 0.000001

var _yard: Yard
var _can: FuelCan
var _wheel: Wheel
var _car: Vehicle
var _player: Character
var _hud: Label
var _can_path: NodePath


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var level := SCENE.instantiate()
	get_tree().root.add_child(level)
	get_tree().current_scene = level
	_yard = level.get_node("WheelYard")
	_car = _yard.seats.vehicle
	_can = _yard.can
	_can_path = _can.get_path()
	_hud = level.get_node("FuelHUD/Status")
	_wheel = _yard.get_node("Parts/LooseWheel")
	level._on_host_pressed("M2Can", "blue")
	_player = _yard.seats.players.get_node_or_null("1")
	if not _check(_player != null, "playable local host") or not await _wait(_yard.seats.is_parked, "parked"):
		return
	if not await _carry_cycle() or not await _validate_denials() or not await _check_partial_transfer():
		return
	if not await _check_precision() or not await _empty_can() or not await _resume_driving():
		return
	Network.leave_game()
	await get_tree().process_frame
	if not _check(
		_can_at(FuelCan.Location.GROUND) and _near(_can.level_liters, 0.30), "session restores can and volume"
	):
		return
	print("PASS M2 can and manual refueling")
	get_tree().quit(0)


func _carry_cycle() -> bool:
	_near_part(_wheel)
	await _key(KEY_R)
	if not _check(_yard._held(1) == _wheel, "R takes the wheel"):
		return false
	_near_part(_can)
	await _key(KEY_C)
	if not _check(
		_can_at(FuelCan.Location.GROUND) and _yard.can_notice == Yard.CAN_MESSAGES[Yard.CanResult.HAND_FULL],
		"wheel in hand rejects C",
	):
		return false
	await _key(KEY_X)
	if not _check(_yard._held(1) == null, "X puts the wheel down"):
		return false
	_near_part(_can)
	await _key(KEY_C)
	await get_tree().process_frame
	if not _check(
		(
			_can_at(FuelCan.Location.HAND)
			and _can.global_position.distance_to(_player.part_grip.global_position) < 0.1
			and "Galão na mão" in _hud.text
			and "0,30 L" in _hud.text
		),
		"C carries the original can on the hand and displays its volume",
	):
		return false
	_near_part(_wheel)
	await _key(KEY_R)
	if not _check(
		(
			_yard._held(1) == null
			and _can_at(FuelCan.Location.HAND)
			and _yard._notice == Yard.MESSAGES[Yard.Result.HAND_FULL]
		),
		"can in hand rejects R",
	):
		return false
	return await _drop_and_recollect()


func _drop_and_recollect() -> bool:
	_player.global_position = Vector3(6.0, 2.28, 2.0)
	await _key(KEY_X)
	var ray := PhysicsRayQueryParameters3D.create(_can.global_position + Vector3.UP, _can.global_position, 4)
	var hit := _can.get_world_3d().direct_space_state.intersect_ray(ray)
	if not _check(
		_can_at(FuelCan.Location.GROUND) and hit.get("collider") == _can and _near(_can.level_liters, 0.30),
		"X puts the same solid can down with its volume unchanged",
	):
		return false
	_near_filler()
	await _key(KEY_B)
	if not _notice(Yard.CanResult.WRONG_STATE, "B with empty hands"):
		return false
	_near_part(_can)
	await _key(KEY_C)
	return _check(_can_at(FuelCan.Location.HAND), "can can be recollected")


func _validate_denials() -> bool:
	var initial_total := _total()
	_player.global_position = Vector3(8.0, 2.28, 6.0)
	await _key(KEY_B)
	if not _notice(Yard.CanResult.OUT_OF_REACH, "B too far from filler"):
		return false
	_near_filler()
	_car.angular_velocity = Vector3(0.0, 1.6, 0.0)
	await _ticks(2)
	await _key(KEY_B)
	if not _notice(Yard.CanResult.MOVING, "B while chassis turning"):
		return false
	_car.angular_velocity = Vector3.ZERO
	_car.linear_velocity = Vector3.ZERO
	if not await _wait(_yard.seats.is_parked, "settled after motion"):
		return false
	_near_filler()
	if not _check(
		_yard.apply_can_action(null, Yard.CanAction.REFUEL) == Yard.CanResult.ON_FOOT,
		"invalid actor rejected",
	):
		return false
	return _check(
		_near(_total(), initial_total) and _near(_car.fuel_tank.level_liters, 0.36), "denials leave both balances"
	)


func _check_partial_transfer() -> bool:
	var total := _total()
	await _key(KEY_B)
	if not _check(
		(
			_yard.can_notice == "Combustível transferido."
			and _near(_total(), total)
			and _near(_car.fuel_tank.level_liters, 0.50)
			and _near(_can.level_liters, 0.16)
		),
		"partial transfer conserves 0.66 L and leaves 0.16 L in the can",
	):
		return false
	await _key(KEY_B)
	return _notice(Yard.CanResult.TANK_FULL, "B repeated on full tank") and _check(_near(_total(), total), "no gain")


func _check_precision() -> bool:
	_set_tank(0.004)
	await _ticks(3)
	if not _check(
		"< 0,01 / 0,50 L" in _hud.text and "R1 vazio" in _hud.text and "Tanque vazio" not in _hud.text,
		"0.004 L renders positive together with R1 reason",
	):
		return false
	var reserve := _can.level_liters
	_can.level_liters = 1.0e-20
	await _key(KEY_B)
	if (
		not _notice(Yard.CanResult.TOO_SMALL, "rounded-away offer")
		or not _check(
			_car.fuel_tank.level_liters == 0.004 and _can.level_liters == 1.0e-20,
			"rounded-away offer leaves both stores exact"
		)
	):
		return false
	_can.level_liters = reserve
	return true


func _empty_can() -> bool:
	var reserve := _can.level_liters
	_set_tank(0.0)
	await _ticks(3)
	if not _check(
		"0,00 / 0,50 L" in _hud.text and "Tanque vazio" in _hud.text and "R1 vazio" in _hud.text,
		"exact zero and R1 indicators",
	):
		return false
	await _key(KEY_B)
	if not _check(
		(
			_yard.can_notice == "Combustível transferido."
			and _can.level_liters == 0.0
			and _near(_car.fuel_tank.level_liters, reserve)
		),
		"partial can empties into the zero tank without losing volume",
	):
		return false
	await _key(KEY_B)
	return (
		_notice(Yard.CanResult.CAN_EMPTY, "B repeated on empty can")
		and _check(_near(_total(), reserve), "repeat conserved")
	)


func _resume_driving() -> bool:
	_car.set_drive_command(1.0, 0.0, 0.0)
	if not _check(_car.engine_force == 0.0 and _car.brake == _car.BRAKE_FORCE, "refueling cannot bypass empty R1"):
		return false
	_player.global_position = Vector3(5.0, 2.28, -4.0)
	await _key(KEY_X)
	_near_part(_wheel)
	await _key(KEY_R)
	if not _check(_yard._held(1) == _wheel, "wheel again after dropping empty can"):
		return false
	_player.global_position = _car.to_global(Vector3(-1.85, -0.34, 1.12))
	await _key(KEY_R)
	if not _check(_car.required_wheel_installed, "wheel reinstalled"):
		return false
	_player.global_position = _car.to_global(Vector3(1.7, -0.34, 0.70))
	await _key(KEY_1)
	if not await _wait(func(): return _player.is_in_vehicle, "driver entered"):
		return false
	await _key(KEY_B)
	if not _notice(Yard.CanResult.ON_FOOT, "B refused while seated"):
		return false
	var start := _car.global_position
	var before := _car.fuel_tank.level_liters
	Input.action_press("move_forward")
	await _ticks(42)
	Input.action_release("move_forward")
	return _check(
		_car.global_position.distance_to(start) > 0.35 and _car.fuel_tank.level_liters < before,
		"refueled original car moves and consumes after R1 installation",
	)


func _set_tank(liters: float) -> void:
	_car.fuel_tank.initial_liters = liters
	_car.fuel_tank.reset_level()
	_car.fuel_tank.initial_liters = 0.36


func _can_at(location: FuelCan.Location) -> bool:
	var in_hand := location == FuelCan.Location.HAND
	return (
		_can.location == location
		and _can.piece_id == &"yard_fuel_can_01"
		and _can.get_path() == _can_path
		and _can.holder_peer == (1 if in_hand else 0)
		and _can.collision_layer == (0 if in_hand else 4)
	)


func _near(a: float, b: float) -> bool:
	return absf(a - b) < TOLERANCE


func _total() -> float:
	return _car.fuel_tank.level_liters + _can.level_liters


func _near_part(part: Node3D) -> void:
	_player.global_position = Vector3(part.global_position.x - 0.95, 2.28, part.global_position.z)


func _near_filler() -> void:
	_player.global_position = _car.to_global(Vector3(-1.75, -0.34, -1.0))


func _notice(result: Yard.CanResult, description: String) -> bool:
	return _check(_yard.can_notice == Yard.CAN_MESSAGES[result], "%s [%s]" % [description, _yard.can_notice])


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	Input.parse_input_event(event)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)
	await _ticks(3)


func _ticks(count: int) -> void:
	for _step in count:
		await get_tree().physics_frame


func _wait(condition: Callable, description: String) -> bool:
	for _step in 240:
		if condition.call():
			return _check(true, description)
		await get_tree().physics_frame
	return _check(false, description)


func _check(ok: bool, description: String) -> bool:
	if ok:
		print("PASS ", description)
	else:
		push_error("FAIL " + description)
		get_tree().quit(1)
	return ok
