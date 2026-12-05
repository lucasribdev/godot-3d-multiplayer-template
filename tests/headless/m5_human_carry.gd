extends Node

const ROAD_TRIP := preload("res://scenes/level/first_road_trip.tscn")
const Yard := preload("res://scripts/level/road_trip_yard.gd")
const WHEEL_ID := &"yard_wheel_01"

var _control: String
var _yard: Yard
var _wheel: Yard.Wheel
var _local_peer: int
var _carrier: int
var _level: Node3D

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var role := args[1]
	_control = args[2]
	_level = ROAD_TRIP.instantiate()
	_level.auto_start_dedicated_on_headless = false
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_yard = _level.get_node("WheelYard")
	_wheel = _yard._parts[WHEEL_ID]
	var menu: MainMenuUI = _level.main_menu
	menu.nick_input.text = role
	if role == "server":
		menu.host_button.pressed.emit()
		_local_peer = 1
		print("SMOKE server-ready")
		if not await _host():
			return
	else:
		menu.address_input.text = "127.0.0.1:8080"
		menu.join_button.pressed.emit()
		if not await _wait(func(): return not menu.is_menu_visible(), "joined RoadTrip"):
			return
		_local_peer = multiplayer.get_unique_id()
		var tested := await _carry_can() if role == "alice" else await _join_late()
		if not tested:
			return
	Network.leave_game()
	await _tree.process_frame
	_tree.quit(0)


func _host() -> bool:
	var start_total: float = _yard.can.level_liters + _yard.seats.vehicle.fuel_tank.level_liters
	if not await _wait(func(): return _flag("can-position") and _yard.seats.is_parked(), "remote ready and car parked"):
		return false
	_carrier = FileAccess.get_file_as_string(_control.path_join("carrier")).to_int()
	_move_to(_wheel.global_position, Vector3(-0.9, -0.33, 0))
	_yard._submit_action(Yard.Action.PICK_UP, WHEEL_ID)
	if not await _wait(_two_grips, "wheel and can on two different human right hands"):
		return false
	if not await _observe_late_join():
		return false
	if not await _drop_both():
		return false
	return await _service_and_recover(start_total)


func _observe_late_join() -> bool:
	var player := _yard._actor(1)
	Input.action_press("move_forward")
	var walking := await _wait(func(): return player._server_animation_state == &"Run", "host walks while holding")
	if walking:
		_mark("join-late")
		walking = await _wait(
			func(): return _flag("late-grips") and _flag("alice-grips"),
			"clients saw both grips and the late peer received the active walk clip",
		)
	Input.action_release("move_forward")
	await _tree.physics_frame
	return walking


func _drop_both() -> bool:
	var wheel_direction := _yard._actor(1)._body.global_basis.z.normalized()
	var can_direction := _yard._actor(_carrier)._body.global_basis.z.normalized()
	_mark("drop")
	_yard._submit_action(Yard.Action.DROP, WHEEL_ID)
	if not await _wait(func(): return _grounded(_wheel) and _grounded(_yard.can), "both pieces drop with collisions"):
		return false
	if not _check(
		_oriented_drop(_wheel, wheel_direction) and _oriented_drop(_yard.can, can_direction),
		"drop follows the carrier heading and clears overlapping shapes",
	):
		return false
	_mark("dropped")
	return true


func _service_and_recover(start_total: float) -> bool:
	_move_to(_wheel.global_position, Vector3(-0.9, -0.33, 0))
	_yard._submit_action(Yard.Action.PICK_UP, WHEEL_ID)
	if not await _wait(func(): return _right_hand(_wheel, 1), "host picked the dropped wheel"):
		return false
	_move_to(_yard.socket.global_position, Vector3(-0.9, -0.25, 0))
	_yard._submit_action(Yard.Action.INSTALL, WHEEL_ID)
	var tank = _yard.seats.vehicle.fuel_tank
	if not await _wait(
		func(): return _yard._installed() == _wheel and is_equal_approx(tank.level_liters, tank.capacity_liters),
		"wheel installed and client refueled",
	):
		return false
	var remaining: float = _yard.can.level_liters
	if not _check(remaining > 0.0 and is_equal_approx(remaining + tank.level_liters, start_total), "fuel conserved"):
		return false
	_mark("leave-with-can")
	if not await _wait(
		func(): return _yard._actor(_carrier) == null and _grounded(_yard.can) and _flag("late-recovered-can"),
		"can recovered after remote carrier disconnected, including on the late peer",
	):
		return false
	return await _recover_disconnected_wheel(remaining)


func _recover_disconnected_wheel(remaining: float) -> bool:
	_yard._submit_action(Yard.Action.REMOVE, WHEEL_ID)
	if not await _wait(func(): return _right_hand(_wheel, 1), "host took the wheel back"):
		return false
	_yard._submit_action(Yard.Action.DROP, WHEEL_ID)
	if not await _wait(func(): return _grounded(_wheel), "wheel available for the late peer"):
		return false
	_mark("collect-wheel")
	if not await _wait(
		func(): return _wheel.holder_peer > 1 and _right_hand(_wheel, _wheel.holder_peer),
		"late peer became the wheel carrier",
	):
		return false
	_mark("leave-with-wheel")
	if not await _wait(func(): return multiplayer.get_peers().is_empty() and _grounded(_wheel), "wheel recovered"):
		return false
	if not _check(
		_yard._parts[WHEEL_ID] == _wheel and is_equal_approx(_yard.can.level_liters, remaining),
		"original wheel recovered and can volume preserved",
	):
		return false
	print("SMOKE human right hand, exclusive pieces, oriented drops, service and disconnect recovery")
	return true


func _carry_can() -> bool:
	_mark("carrier", str(_local_peer))
	if not await _wait(_yard.fuel_state_ready, "initial fuel state"):
		return false
	_move_to(_yard.can.global_position, Vector3(-0.8, 0, 0))
	_mark("can-position")
	if not await _position_and_request_can(Yard.CanAction.PICK_UP, _yard.can.global_position):
		return false
	if not await _wait(_two_grips, "client sees both grips before dropping"):
		return false
	_mark("alice-grips")
	if not await _wait(func(): return _flag("drop"), "host released both carriers"):
		return false
	_yard._submit_can_action(Yard.CanAction.DROP)
	if not await _wait(func(): return _flag("dropped") and _grounded(_yard.can), "can reached ground"):
		return false
	return await _refuel_then_leave()


func _refuel_then_leave() -> bool:
	_move_to(_yard.can.global_position, Vector3(-0.8, 0, 0))
	if not await _position_and_request_can(Yard.CanAction.PICK_UP, _yard.can.global_position):
		return false
	if not await _wait(func(): return _right_hand(_yard.can, _local_peer), "client picked the dropped can"):
		return false
	_move_to(_yard.filler.global_position, Vector3(-0.9, -0.25, 0))
	var tank = _yard.seats.vehicle.fuel_tank
	if not await _position_and_request_can(Yard.CanAction.REFUEL, _yard.filler.global_position):
		return false
	return await _wait(
		func(): return _flag("leave-with-can") and tank.level_liters == tank.capacity_liters,
		"client leaves holding only the remaining fuel",
	)


func _position_and_request_can(action: Yard.CanAction, point: Vector3) -> bool:
	await _tree.create_timer(0.45).timeout
	if not _check(_yard._in_reach(_yard._actor(_local_peer), point), "local actor within reach"):
		return false
	_yard._submit_can_action(action)
	return true


func _join_late() -> bool:
	if not await _wait(
		func(): return _two_grips() and _yard._actor(1)._body.animation_player.current_animation == &"Walk",
		"late peer saw both existing holders and the already playing walk clip",
	):
		return false
	_mark("late-grips")
	if not await _wait(func(): return _flag("leave-with-can") and _grounded(_yard.can), "late peer saw can recovery"):
		return false
	_mark("late-recovered-can")
	if not await _wait(func(): return _flag("collect-wheel") and _grounded(_wheel), "dropped wheel replicated"):
		return false
	_move_to(_wheel.global_position, Vector3(-0.9, -0.33, 0))
	await _tree.create_timer(0.45).timeout
	_yard._submit_action(Yard.Action.PICK_UP, WHEEL_ID)
	return await _wait(
		func(): return _right_hand(_wheel, _local_peer) and _flag("leave-with-wheel"),
		"late peer leaves holding the original wheel",
	)


func _two_grips() -> bool:
	return _right_hand(_wheel, 1) and _yard.can.holder_peer > 1 and _right_hand(_yard.can, _yard.can.holder_peer)


func _move_to(target: Vector3, offset: Vector3) -> void:
	var actor := _yard._actor(_local_peer)
	actor.global_position = target + offset
	actor._body.global_rotation = Vector3(0.0, 0.8, 0.0)


func _right_hand(piece: Yard.Carryable, holder: int) -> bool:
	var actor := _yard._actor(holder)
	return (
		actor != null
		and actor.part_grip.name == &"Grip_R"
		and actor.first_person_hidden_meshes.all(func(mesh: MeshInstance3D): return mesh.is_visible_in_tree())
		and piece.location == Yard.Carryable.Location.HAND
		and piece.holder_peer == holder
		and piece.collision_layer == 0
		and piece.global_position.distance_to(actor.part_grip.global_position) < 0.08
	)


func _grounded(piece: Yard.Carryable) -> bool:
	return piece.location == Yard.Carryable.Location.GROUND and piece.holder_peer == 0 and piece.collision_layer == 4


func _oriented_drop(piece: Yard.Carryable, forward: Vector3) -> bool:
	var orientation := piece.global_basis.orthonormalized()
	return (
		orientation.z.dot(forward) > 0.99
		and orientation.y.dot(Vector3.UP) > 0.99
		and _yard._ground_pose(piece, piece.global_position, orientation).origin.is_finite()
	)


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String, content := "ok") -> void:
	var file := FileAccess.open(_control.path_join(name), FileAccess.WRITE)
	file.store_string(content)


func _wait(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 8000
	while not condition.call():
		if Time.get_ticks_msec() >= deadline:
			return _check(false, "timeout: " + label)
		await _tree.physics_frame
	return true


func _check(ok: bool, detail: String) -> bool:
	if not ok:
		push_error("Human carry: " + detail)
		_tree.quit(1)
	return ok
