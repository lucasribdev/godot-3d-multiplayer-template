extends Node

const YARD_SCENE := "res://scenes/tests/m1_wheel_yard.tscn"
const WHEEL_SCENE := preload("res://scenes/vehicles/modular_wheel.tscn")
const Yard := preload("res://scripts/vehicles/wheel_yard.gd")
const Wheel := preload("res://scripts/vehicles/modular_wheel.gd")
const ID := &"yard_wheel_01"

var _level: Node3D
var _yard: Yard
var _player: Character
var _wheel: Wheel
var _original_path: NodePath
var _slow := false

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	_slow = "window" in OS.get_cmdline_user_args()
	_level = (load(YARD_SCENE) as PackedScene).instantiate()
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_yard = _level.get_node("WheelYard")
	_wheel = _yard.get_node("Parts/LooseWheel")
	_original_path = _wheel.get_path()
	_level._on_host_pressed("M1Wheel", "blue")
	_player = _yard.seats.players.get_node_or_null("1")
	if not _check(is_instance_valid(_player), "playable host did not create its character"):
		return
	if not await _wait(_yard.seats.is_parked, "settled chassis"):
		return
	if not _check_start() or not await _cycle_to_install():
		return
	if not await _check_rejected_ids() or not await _incompatible_and_occupied():
		return
	if not await _drive_and_remove():
		return
	if not await _drop_and_reset():
		return
	print("PASS solo M1 wheel cycle, same ID and one physical scene node")
	_tree.quit(0)


func _check_start() -> bool:
	var car := _yard.seats.vehicle
	car.set_drive_command(1.0, 0.0, 1.0)
	return _check(
		(
			_at(Wheel.Location.GROUND, 4)
			and _yard._rack.get_child_count() == 1
			and car.find_children("*", "VehicleWheel3D", false).size() == 4
			and not _yard.socket.get_node("Tire").visible
			and car.get_node("RearLeft/Tire").visible
			and car.get_node("FrontLeft/Tire").visible
			and car.get_node("RearRight/Tire").visible
			and car.get_node("FixedBattery").visible
			and is_zero_approx(car.engine_force)
			and car.brake > 0.0
		),
		"empty slot did not brake or was missing fixed geometry",
	)


func _cycle_to_install() -> bool:
	_press(KEY_R)
	if not await _wait(func(): return not _yard._notice.is_empty(), "range feedback"):
		return false
	if not _check(
		_yard._notice == Yard.MESSAGES[Yard.Result.OUT_OF_REACH],
		"range denial not shown: %s at %s" % [_yard._notice, _player.global_position]
	):
		return false
	_player.global_position = _wheel.global_position + Vector3(-1.20, -0.36, 0)
	await _proof("ground")
	_press(KEY_R)
	if not await _wait(func(): return _at(Wheel.Location.HAND, 0), "pickup key"):
		return false
	await _tree.process_frame
	if not _check(
		(
			_wheel.global_position.distance_to(_player.part_grip.global_position) < 0.10
			and _wheel.holder_peer == 1
			and _yard.apply_action(_player, Yard.Action.PICK_UP, ID) == Yard.Result.WRONG_STATE
			and _yard.apply_action(_player, Yard.Action.INSTALL, ID) == Yard.Result.OUT_OF_REACH
		),
		"held wheel lost the hand, repeated pickup changed state, or remote install passed",
	):
		return false
	await _proof("hand")
	if not await _perspective(true):
		return false
	await _proof("hand in first person before install")
	return await _install_when_stopped()


func _install_when_stopped() -> bool:
	_near_socket()
	_yard.seats.vehicle.angular_velocity = Vector3(0, 0.8, 0)
	await _ticks(2)
	if not _check(
		_yard.apply_action(_player, Yard.Action.INSTALL, ID) == Yard.Result.MOVING and _at(Wheel.Location.HAND, 0),
		"install succeeded before the vehicle stopped",
	):
		return false
	if not await _wait(_yard.seats.is_parked, "parked before installing"):
		return false
	_press(KEY_R)
	return await _installed_by_key()


func _installed_by_key() -> bool:
	if not await _wait(func(): return _at(Wheel.Location.INSTALLED, 0), "install key"):
		return false
	await _tree.process_frame
	if not _check(
		(
			_wheel.global_position.distance_to(_yard.socket.global_position) < 0.03
			and _wheel.global_basis.x.dot(_yard.socket.global_basis.x) > 0.99
			and _yard.seats.vehicle.required_wheel_installed
			and _wheel.holder_peer == 0
			and _yard.apply_action(_player, Yard.Action.INSTALL, ID) == Yard.Result.WRONG_STATE
		),
		"installed wheel did not follow its socket or repeated install changed ownership",
	):
		return false
	if not await _perspective(false):
		return false
	await _proof("installed")
	return true


func _incompatible_and_occupied() -> bool:
	var spare := _fixture(&"spare", Yard.SLOT_FIT)
	var wrong := _fixture(&"wrong_fit", &"other_axle")
	if not _check(_yard._register(spare) and _yard._register(wrong) and _yard._register(_wheel), "ID registry"):
		return false
	if not _expect_action(Yard.Action.PICK_UP, spare, Yard.Result.OK):
		return false
	if not _expect_action(Yard.Action.PICK_UP, wrong, Yard.Result.HAND_FULL):
		return false
	if not _expect_action(Yard.Action.INSTALL, spare, Yard.Result.OCCUPIED):
		return false
	if not _expect_action(Yard.Action.REMOVE, _wheel, Yard.Result.HAND_FULL):
		return false
	return await _finish_denials(spare, wrong)


func _check_rejected_ids() -> bool:
	var kept := _fixture(&"collision_fixture", Yard.SLOT_FIT)
	var duplicate := _fixture(kept.piece_id, Yard.SLOT_FIT)
	var no_id := _fixture(&"", Yard.SLOT_FIT)
	duplicate.global_position += Vector3.BACK * 2.0
	var ray := PhysicsRayQueryParameters3D.create(duplicate.global_position + Vector3.UP, duplicate.global_position, 4)
	await _ticks(2)
	var space := duplicate.get_world_3d().direct_space_state
	if not _check(space.intersect_ray(ray).get("collider") == duplicate, "second node was not physically present"):
		return false
	if not _check(
		(
			_yard._register(kept)
			and not _yard._register(duplicate)
			and not _yard._register(no_id)
			and not duplicate.visible
			and duplicate.collision_layer == 0
			and not no_id.visible
			and no_id.collision_layer == 0
			and kept.visible
			and kept.collision_layer == 4
		),
		"invalid ID did not hide and disable only the refused physical nodes",
	):
		return false
	await _tree.process_frame
	await _ticks(2)
	if not _check(
		(
			not is_instance_valid(duplicate)
			and not is_instance_valid(no_id)
			and space.intersect_ray(ray).is_empty()
			and _yard._parts[kept.piece_id] == kept
		),
		"invalid nodes remained in the rack/physics or replaced the registered one",
	):
		return false
	_discard_fixture(kept)
	print("PASS second physical wheel with duplicate ID and separate empty ID removed")
	return true


func _finish_denials(spare: Wheel, wrong: Wheel) -> bool:
	if not await _blocked_drop(spare):
		return false
	_discard_fixture(spare)
	return _reject_wrong_fit(wrong)


func _blocked_drop(spare: Wheel) -> bool:
	var blockers: Array[StaticBody3D] = []
	var facing := _player._body.global_basis.orthonormalized()
	for direction: Vector3 in [-facing.z, facing.x, -facing.x, facing.z]:
		var body := StaticBody3D.new()
		body.collision_layer = 4
		body.collision_mask = 0
		var collision := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.45, 0.8, 0.45)
		collision.shape = box
		body.add_child(collision)
		_level.add_child(body)
		body.global_position = _player.global_position + direction * 1.25 + Vector3.UP * 0.38
		blockers.append(body)
	await _ticks(3)
	_yard._notice = ""
	_press(KEY_X)
	var message := Yard.MESSAGES[Yard.Result.NO_DROP] as String
	var refused := await _wait(func(): return _yard._notice == message, "four blocked candidates")
	for body in blockers:
		body.queue_free()
	if not refused:
		return false
	await _tree.process_frame
	var preserved := (
		spare.piece_id == &"spare"
		and _yard._parts[&"spare"] == spare
		and spare.holder_peer == 1
		and spare.location == Wheel.Location.HAND
		and spare.collision_layer == 0
		and spare.global_position.distance_to(_player.part_grip.global_position) < 0.10
		and _yard._installed() == _wheel
		and _wheel.location == Wheel.Location.INSTALLED
		and _yard.seats.vehicle.required_wheel_installed
		and is_equal_approx(_yard.socket.wheel_friction_slip, _wheel.tire_grip)
	)
	if preserved:
		print("PASS blocked drop on four sides preserved ID, carrier, hand pose and installed wheel")
	return _check(preserved, "refused drop changed wheel state or R1")


func _reject_wrong_fit(wrong: Wheel) -> bool:
	if not _expect_action(Yard.Action.PICK_UP, wrong, Yard.Result.OK):
		return false
	if not _expect_action(Yard.Action.INSTALL, wrong, Yard.Result.WRONG_FIT):
		return false
	if not _check(_yard._installed() == _wheel and _yard._held(1) == wrong, "rejected fit changed the slot"):
		return false
	_discard_fixture(wrong)
	print("PASS occupied slot, incompatible fit and full hand")
	return true


func _drive_and_remove() -> bool:
	var seats := _yard.seats
	_player.global_position = seats.vehicle.to_global(Vector3(1.45, -0.34, 0.65))
	seats.request_entry(0)
	if not await _wait(func(): return seats.seat_of(1) == 0, "driver seat"):
		return false
	if not _expect_action(Yard.Action.REMOVE, _wheel, Yard.Result.ON_FOOT):
		return false
	var start := seats.vehicle.global_position
	Input.action_press("move_forward")
	var moved := await _wait(
		func(): return start.distance_to(seats.vehicle.global_position) > 1.2, "installed car drove"
	)
	Input.action_release("move_forward")
	if not moved:
		return false
	Input.action_press("jump")
	var stopped := await _wait(seats.is_parked, "brake with wheel installed")
	Input.action_release("jump")
	if not stopped:
		return false
	seats.request_exit()
	if not await _wait(func(): return not _player.is_in_vehicle, "exit driver seat"):
		return false
	return await _remove_on_foot()


func _remove_on_foot() -> bool:
	_near_socket()
	_press(KEY_R)
	if not await _wait(func(): return _at(Wheel.Location.HAND, 0), "remove key"):
		return false
	if not _expect_action(Yard.Action.REMOVE, _wheel, Yard.Result.WRONG_STATE):
		return false
	_yard.seats.vehicle.set_drive_command(1.0, 0.0, 0.0)
	if not _check(
		is_zero_approx(_yard.seats.vehicle.engine_force) and _yard.seats.vehicle.brake > 0.0,
		"removing the wheel failed to reapply the empty-slot brake",
	):
		return false
	await _proof("removed")
	if not await _perspective(true):
		return false
	await _proof("hand in first person after removal")
	return true


func _drop_and_reset() -> bool:
	_player.global_position = _yard.seats.vehicle.to_global(Vector3(-3.5, -0.34, 0.65))
	_press(KEY_X)
	if not await _wait(func(): return _at(Wheel.Location.GROUND, 4), "drop key"):
		return false
	await _ticks(2)
	var ray := PhysicsRayQueryParameters3D.create(_wheel.global_position + Vector3.UP, _wheel.global_position, 4)
	var hit := _wheel.get_world_3d().direct_space_state.intersect_ray(ray)
	if not _check(
		(
			hit.get("collider") == _wheel
			and _wheel.holder_peer == 0
			and _yard.apply_action(_player, Yard.Action.DROP, ID) == Yard.Result.WRONG_STATE
			and _yard._rack.get_child_count() == 1
		),
		"drop failed to put the original solid wheel on the ground",
	):
		return false
	if not await _perspective(false):
		return false
	await _proof("dropped")
	_tree.root.get_node("Network").leave_game()
	await _tree.process_frame
	return _check(_at(Wheel.Location.GROUND, 4), "leaving solo lost the original part")


func _at(location: Wheel.Location, layer: int) -> bool:
	return (
		_wheel.piece_id == ID
		and _wheel.get_path() == _original_path
		and _wheel.location == location
		and _wheel.collision_layer == layer
		and _yard._parts[ID] == _wheel
	)


func _fixture(piece_id: StringName, fit: StringName) -> Wheel:
	var piece: Wheel = WHEEL_SCENE.instantiate()
	piece.piece_id = piece_id
	piece.fit = fit
	_yard._rack.add_child(piece)
	piece.global_position = _player.global_position + Vector3(-0.85, 0.4, 0.5)
	return piece


func _discard_fixture(piece: Wheel) -> void:
	_yard._parts.erase(piece.piece_id)
	piece.queue_free()


func _expect_action(action: Yard.Action, part: Wheel, result: Yard.Result) -> bool:
	var actual := _yard.apply_action(_player, action, part.piece_id)
	return _check(actual == result, "%s expected %s, got %s" % [action, result, actual])


func _near_socket() -> void:
	_player.global_position = _yard.seats.vehicle.to_global(Vector3(-1.85, -0.34, 1.12))


func _proof(state: String) -> void:
	print("PASS wheel ", state)
	if _slow:
		var camera_arm := _player._spring_arm_offset
		var initial_pitch := camera_arm._pitch
		if camera_arm.is_first_person:
			camera_arm._pitch = -0.44
		await _tree.create_timer(6.0).timeout
		camera_arm._pitch = initial_pitch


func _perspective(first_person: bool) -> bool:
	_press(KEY_V)
	return await _wait(
		func(): return _player._spring_arm_offset.is_first_person == first_person,
		"camera toggle with V",
	)


func _press(code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	Input.parse_input_event(event)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)


func _ticks(count: int) -> void:
	for tick in count:
		await _tree.physics_frame


func _wait(condition: Callable, description: String) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return _check(false, "timeout: " + description)
		await _tree.physics_frame
	return true


func _check(condition: bool, description: String) -> bool:
	if not condition:
		push_error(description)
		_tree.quit(1)
	return condition
