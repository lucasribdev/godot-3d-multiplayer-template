extends Node

const COURSE := preload("res://scenes/tests/m2_fuel_yard.tscn")
const Yard := preload("res://scripts/vehicles/fuel_yard.gd")
const Can := preload("res://scripts/vehicles/fuel_can.gd")
const ID := &"yard_wheel_01"
const ROUNDING := 0.000001
const WEST_WALL_POINT := Vector3(-47.0, 0.05, 0.0)

var _control: String
var _role: String
var _playable: bool
var _level: Node3D
var _yard: Yard
var _carrier: String
var _driver: String
var _can: Can

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() == 3, "expected scenario, role and directory"):
		return
	_control = args[2]
	_role = args[1]
	_playable = args[0] == "fuel_playable"
	if _role != "server" and not _check(not Network.join_game(_role, "blue"), "ENet join started"):
		return
	_level = COURSE.instantiate()
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_yard = _level.get_node("WheelYard")
	_can = _yard.can
	var passed: bool
	if _role == "server":
		passed = await _server()
	else:
		_level.main_menu.hide_menu()
		passed = await _client()
	if passed:
		if _role == _carrier:
			Network.leave_game()
		_tree.quit(0)


func _server() -> bool:
	if _playable:
		_level._on_host_pressed("host", "blue")
	else:
		Network.start_host("dedicated", "blue", true)
	if not _check(multiplayer.multiplayer_peer is ENetMultiplayerPeer, "server bind"):
		return false
	_yard.seats.vehicle.fuel_tank.full_load_liters_per_second = 0.55
	print("SMOKE server-ready")
	if not await _server_race() or not await _server_first_fill() or not await _server_replay():
		return false
	if not await _server_west_wall() or not await _server_recovery() or not await _server_empty_and_restart():
		return false
	if not await _wait(_yard.seats.is_parked, "parked before closing the session"):
		return false
	_mark("done")
	var acknowledgments := [_driver + "-done", "late-done"] if _playable else [_driver + "-done"]
	if not await _wait_flags(acknowledgments, "surviving clients finished"):
		return false
	Network.leave_game()
	_mark("host-closed")
	print("SMOKE m2-fuel-coop-passed")
	return true


func _server_race() -> bool:
	if not await _wait(_racers_ready, "both racers within pickup reach"):
		return false
	_mark("race")
	if not await _wait_flags(["race-alice", "race-bob"], "both racers reported exclusive holder"):
		return false
	_carrier = "alice" if _can.holder_peer == _peer("alice") else "bob"
	_driver = "bob" if _carrier == "alice" else "alice"
	if not _check(
		(
			_can.holder_peer == _peer(_carrier)
			and _can.holder_peer > 1
			and _yard._can_version(_can) == 1
			and _read("race-alice") == str(_can.holder_peer)
			and _read("race-bob") == str(_can.holder_peer)
			and _can.piece_id == &"yard_fuel_can_01"
		),
		"one winner and one can on all peers",
	):
		return false
	_mark("carrier", _carrier)
	print("SMOKE one-pickup-winner ", _carrier)
	return true


func _server_first_fill() -> bool:
	if not await _wait(func(): return _yard._installed() != null and _near(_tank(), 0.50), "remote wheel and refill"):
		return false
	if not _check(
		_near(_can.level_liters, 0.16) and _yard._can_version(_can) == 2, "atomic 0.50 L tank and 0.16 L can"
	):
		return false
	if not await _wait_flags(["full-alice", "full-bob"], "both original clients saw the paired volumes"):
		return false
	if _playable:
		_mark("join-late")
		if not await _wait_flags(["late-full"], "late client's current fuel and can pose/holder"):
			return false
		if not _check(Network.players.size() == 4, "host plus three registered clients"):
			return false
		print("SMOKE four-players-complete-late-snapshot")
	print("SMOKE atomic-refuel-volumes")
	return true


func _server_replay() -> bool:
	_mark("drive")
	if not await _wait(func(): return 0.08 < _tank() and _tank() < 0.45, "remote driver consumed and made room"):
		return false
	_mark("brake")
	if not await _wait(_yard.seats.is_parked, "stopped after making room"):
		return false
	var balance := _tank()
	var revision := _yard._can_version(_can)
	_mark("replay", "%.12f" % balance)
	if not await _wait_flags(["replay-rejected", _driver + "-replay-seen"], "same B identified after consumption"):
		return false
	var unchanged := _near(_tank(), balance) and _near(_can.level_liters, 0.16) and revision == _yard._can_version(_can)
	if not _check(unchanged, "late replay changed balances or transaction revision"):
		return false
	print("SMOKE replay-after-consumption denied tank=", balance)
	return true


func _server_west_wall() -> bool:
	var holder := _can.holder_peer
	var revision := _yard._can_version(_can)
	var liters := _can.level_liters
	var tank := _tank()
	var point := _arena_point(WEST_WALL_POINT)
	_mark("west-wall")
	if not await _wait(
		func(): return _player(holder).global_position.distance_to(point) < 0.5,
		"host received the carrier position near the west wall",
	):
		return false
	await _ticks(12)
	if not _check(
		(
			_can.location == Can.Location.HAND
			and _can.holder_peer == holder
			and _yard._can_version(_can) == revision
			and _near(_can.level_liters, liters)
			and _near(_tank(), tank)
		),
		"west wall incorrectly relocated the held can or changed a balance",
	):
		return false
	_mark("west-held")
	if not await _wait_flags(["west-verified"], "carrier confirmed the same can stayed held"):
		return false
	print("SMOKE west-wall-carrier-retained-can-and-volumes")
	return true


func _server_recovery() -> bool:
	if (
		not await _wait_flags(["ordered"], "R removal then X drop from the same carrier")
		or not _check(
			_yard._installed() != null and _on_ground(), "queue must decline removal before processing can drop"
		)
	):
		return false
	print("SMOKE ordered-wheel-and-can-in-one-host-queue")
	_mark("recollect")
	if not await _wait(func(): return _can.holder_peer == _peer(_carrier), "carrier recollected can"):
		return false
	var blocker := _block_spawn()
	await _ticks(3)
	if not _check(
		not _yard._ground_pose(_can, _can.spawn_pose.origin, _can.spawn_pose.basis).origin.is_finite(),
		"authored can destination actually blocked",
	):
		return false
	_mark("disconnect")
	if (
		not await _wait(func(): return _peer(_carrier) == 0 and _on_ground(), "disconnected carrier recovered")
		or not _publish_recovered("recovered", blocker)
	):
		return false
	var acks := [_driver + "-recovered"]
	if _playable:
		acks.append("late-recovered")
	if not await _wait_flags(acks, "clients agreed on recovered can state"):
		return false
	return await _recover_outside_arena(blocker)


func _recover_outside_arena(blocker: StaticBody3D) -> bool:
	var tank := _tank()
	var invalid_points := {
		"beyond-west-wall": Vector3(-51.0, 0.18, 0.0),
		"outside-recovered": Vector3(0.0, -20.0, 0.0),
	}
	for marker: String in invalid_points:
		var revision := _yard._can_version(_can)
		_can.global_position = _arena_point(invalid_points[marker])
		await _ticks(2)
		if (
			not _check(
				_yard._can_version(_can) == revision + 1 and _near(_tank(), tank),
				"one recovery without adding fuel from %s" % marker,
			)
			or not _publish_recovered(marker, blocker)
		):
			return false
	print("SMOKE blocked-spawn-disconnect-and-invalid-position-volume-preserved")
	return true


func _publish_recovered(marker: String, blocker: StaticBody3D) -> bool:
	var valid := (
		_on_ground()
		and _near(_can.level_liters, 0.16)
		and _can.global_position.distance_to(blocker.global_position) > 0.8
		and _can.global_position.y > 2.0
	)
	if not _check(valid, "recovery must keep 0.16 L in a reserved, clear destination"):
		return false
	_mark(marker, var_to_str([_can.global_transform, _yard._can_version(_can)]))
	return true


func _server_empty_and_restart() -> bool:
	_mark("exhaust")
	if not await _wait(func(): return _tank() == 0.0, "remote driver exhausted the tank"):
		return false
	var car := _yard.seats.vehicle
	if not _check(
		car.engine_force == 0.0 and car.brake == 0.0 and car.linear_velocity.length() > 0.2, "cut power while rolling"
	):
		return false
	_mark("empty")
	var zero_acks := ["empty-seen", "late-empty"] if _playable else ["empty-seen"]
	if not await _wait_flags(zero_acks, "driver and observers received zero and the driver applied service brake"):
		return false
	if not await _wait(_yard.seats.is_parked, "remote braked to a stop at zero"):
		return false
	return await _server_reactivation()


func _server_reactivation() -> bool:
	var car := _yard.seats.vehicle
	_mark("refill-empty")
	if not await _wait(func(): return _near(_tank(), 0.16), "driver refilled on foot"):
		return false
	if not _check(_can.level_liters == 0.0 and _yard._installed() == null, "refill with empty R1"):
		return false
	car.set_drive_command(1.0, 0.0, 0.0)
	if not _check(car.engine_force == 0.0 and car.brake == car.BRAKE_FORCE, "refill cannot bypass R1"):
		return false
	if _playable and not await _wait_flags(["late-refilled"], "late observer received the second paired refuel"):
		return false
	_mark("r1-proven")
	if not await _wait(
		func(): return _yard._installed() != null and _tank() < 0.15 and car.engine_force > 0.0,
		"remote propulsion and consumption resumed after installing R1",
	):
		return false
	_mark("resumed")
	print("SMOKE remote-zero-cut-refill-and-r1-reactivation")
	return true


func _client() -> bool:
	if not await _wait(
		func(): return _local_player() != null and _yard._has_snapshot and _yard.fuel_state_ready(),
		"initial full snapshot"
	):
		return false
	if _role == "late":
		return await _late()
	if not await _client_race():
		return false
	return await _carry() if _role == _carrier else await _drive()


func _client_race() -> bool:
	var side := 0.9 if _role == "alice" else -0.9
	_teleport(_can.global_position + Vector3(0.7, -0.15, side))
	if not await _wait_flags(["race"], "race began"):
		return false
	_press(KEY_C)
	if not await _wait(func(): return _can.holder_peer > 1, "one remote carrier"):
		return false
	_mark("race-" + _role, str(_can.holder_peer))
	if not await _wait_flags(["carrier"], "carrier chosen"):
		return false
	_carrier = _read("carrier")
	_driver = "bob" if _carrier == "alice" else "alice"
	return true


func _carry() -> bool:
	if not await _can_key(KEY_B, _filler_point(), func(): return _near(_tank(), 0.50), "remote first refill"):
		return false
	var original_request := _yard._can_sequence
	if not _report_full():
		return false
	if not await _wait_flags(["replay"], "room for replay"):
		return false
	_teleport(_filler_point())
	await _ticks(14)
	_yard.can_notice = ""
	# Current state revision deliberately avoids relying on the stale-state guard.
	_yard._request_can_action.rpc_id(
		1, Yard.CanAction.REFUEL, original_request, _yard._can_version(_can), _can.piece_id
	)
	var denial := Yard.CAN_MESSAGES[Yard.CanResult.REPLAY] as String
	if not await _wait(func(): return _yard.can_notice == denial, "late B replay rejected by sequence"):
		return false
	if not _check(
		_near(_tank(), float(_read("replay"))) and _near(_can.level_liters, 0.16), "replay left paired levels"
	):
		return false
	_mark("replay-rejected")
	return await _visit_west_wall() and await _ordered_drop_then_disconnect()


func _visit_west_wall() -> bool:
	var revision := _yard._can_version(_can)
	var tank := _tank()
	if not await _wait_flags(["west-wall"], "host opened the west wall check"):
		return false
	_teleport(_arena_point(WEST_WALL_POINT))
	if not await _wait_flags(["west-held"], "host retained the can near the west wall"):
		return false
	if not _check(
		(
			_can.location == Can.Location.HAND
			and _can.holder_peer == _peer(_role)
			and _yard._can_version(_can) == revision
			and _near(_can.level_liters, 0.16)
			and _near(_tank(), tank)
		),
		"west wall carrier lost the held state or a replicated balance",
	):
		return false
	_mark("west-verified")
	return true


func _arena_point(point: Vector3) -> Vector3:
	var arena: Node3D = _level.get_node("Environment/Arena")
	return arena.to_global(point)


func _ordered_drop_then_disconnect() -> bool:
	_teleport(_yard.seats.vehicle.to_global(Vector3(-1.75, -0.34, 0.1)))
	await _ticks(14)
	_yard._notice = ""
	_yard._submit_action(Yard.Action.REMOVE, ID)
	_yard._submit_can_action(Yard.CanAction.DROP)
	var denial := Yard.MESSAGES[Yard.Result.HAND_FULL] as String
	if not await _wait(func(): return _on_ground() and _yard._notice == denial, "wheel request preceded can drop"):
		return false
	_mark("ordered")
	if not await _wait_flags(["recollect"], "recollection authorized by fixture"):
		return false
	if not await _take_can():
		return false
	return await _wait_flags(["disconnect"], "leave with partly full can")


func _drive() -> bool:
	if (
		not await _mount_wheel()
		or not await _wait(func(): return _near(_tank(), 0.50), "first refuel replicated")
		or not _report_full()
	):
		return false
	if not await _first_drive():
		return false
	if not await _see_recovery("recovered") or not await _see_recovery("outside-recovered"):
		return false
	if not await _finish_remote_drive() or not await _fill_and_resume():
		return false
	if not await _wait_flags(["done"], "host confirmed resumed propulsion"):
		return false
	_mark(_role + "-done")
	return await _wait_flags(["host-closed"], "host closed before surviving driver exits")


func _first_drive() -> bool:
	if not await _wait_flags(["drive"], "remote driving opened") or not await _enter_driver():
		return false
	Input.action_press("move_forward", 0.65)
	if not await _wait_flags(["brake"], "host spent fuel"):
		return false
	Input.action_release("move_forward")
	Input.action_press("jump")
	if not await _wait_flags(["replay"], "host stopped"):
		return false
	if not await _wait(func(): return _near(_tank(), float(_read("replay"))), "replicated consumption"):
		return false
	_mark(_role + "-replay-seen")
	return true


func _finish_remote_drive() -> bool:
	if not await _wait_flags(["exhaust"], "drive until empty"):
		return false
	Input.action_release("jump")
	Input.action_press("move_forward")
	if not await _wait(func(): return _tank() == 0.0 and _flag("empty"), "zero replicated while seated"):
		return false
	Input.action_release("move_forward")
	Input.action_press("jump")
	_mark("empty-seen")
	if not await _wait_flags(["refill-empty"], "parked with empty tank"):
		return false
	Input.action_release("jump")
	_yard.seats.request_exit()
	return await _wait(func(): return _yard.seats.seat_of(_peer(_role)) == VehicleSeats.ON_FOOT, "driver exited")


func _fill_and_resume() -> bool:
	var wheel: Node3D = _yard._parts[ID]
	if not await _wheel_key(KEY_R, _socket_point(), func(): return _yard._held(_peer(_role)) == wheel, "remove R1"):
		return false
	if not await _wheel_key(KEY_X, _socket_point(), func(): return _yard._held(_peer(_role)) == null, "drop wheel"):
		return false
	if (
		not await _take_can()
		or not await _can_key(KEY_B, _filler_point(), func(): return _near(_tank(), 0.16), "refill empty tank")
	):
		return false
	if not await _wait_flags(["r1-proven"], "host confirmed R1 still blocks"):
		return false
	if not await _remount_and_enter():
		return false
	Input.action_press("move_forward")
	var resumed := await _wait_flags(["resumed"], "remote command drove with fuel and R1")
	Input.action_release("move_forward")
	Input.action_press("jump")
	return resumed


func _remount_and_enter() -> bool:
	if not await _can_key(KEY_X, _filler_point(), _on_ground, "drop empty can"):
		return false
	return await _mount_wheel() and await _enter_driver()


func _late() -> bool:
	if not _check(
		_yard._installed() != null and _report_full(), "late snapshot contained wheel, current volumes and carrier"
	):
		return false
	_mark("late-full")
	if not await _see_recovery("recovered"):
		return false
	if not await _wait(func(): return _tank() == 0.0 and _flag("empty"), "late observer received tank zero"):
		return false
	_mark("late-empty")
	if not await _wait(
		func(): return _near(_tank(), 0.16) and _can.level_liters == 0.0 and _yard._installed() == null,
		"late observer received both refill volumes while R1 was empty",
	):
		return false
	_mark("late-refilled")
	if not await _wait_flags(["done"], "session completed"):
		return false
	_mark("late-done")
	return await _wait_flags(["host-closed"], "host closed before late client exits")


func _report_full() -> bool:
	if not _check(
		(
			_near(_tank(), 0.50)
			and _near(_can.level_liters, 0.16)
			and _can.holder_peer > 1
			and _yard._can_version(_can) == 2
		),
		"paired 0.50/0.16 liters and holder on client",
	):
		return false
	_mark("full-" + _role)
	return true


func _see_recovery(marker: String) -> bool:
	if not await _wait_flags([marker], "received recovery evidence " + marker):
		return false
	var state: Array = str_to_var(_read(marker))
	var pose: Transform3D = state[0]
	if not await _wait(
		func():
			return (
				_on_ground()
				and _yard._can_version(_can) >= state[1]
				and _can.global_position.distance_to(pose.origin) < 0.01
				and _near(_can.level_liters, 0.16)
			),
		"replica matches recovered pose and volume",
	):
		return false
	_mark(_role + "-" + marker)
	return true


func _mount_wheel() -> bool:
	var wheel: Node3D = _yard._parts[ID]
	if not await _wheel_key(
		KEY_R, _near_ground(wheel), func(): return _yard._held(_peer(_role)) == wheel, "pick up R1"
	):
		return false
	return await _wheel_key(KEY_R, _socket_point(), func(): return _yard._installed() == wheel, "mount R1")


func _take_can() -> bool:
	return await _can_key(KEY_C, _near_ground(_can), func(): return _can.holder_peer == _peer(_role), "take can")


func _enter_driver() -> bool:
	_teleport(_yard.seats.vehicle.to_global(Vector3(1.45, -0.34, 0.65)))
	await _ticks(14)
	_yard.seats.request_entry(VehicleSeats.DRIVER)
	return await _wait(func(): return _yard.seats.occupant(VehicleSeats.DRIVER) == _peer(_role), "remote driver seat")


func _wheel_key(key: Key, point: Vector3, changed: Callable, description: String) -> bool:
	_teleport(point)
	await _ticks(14)
	for _attempt in 15:
		_yard._notice = ""
		_press(key)
		if not await _wait(func(): return changed.call() or not _yard._notice.is_empty(), description):
			return false
		if changed.call():
			return true
		if _yard._notice != Yard.MESSAGES[Yard.Result.MOVING]:
			break
		await _ticks(12)
	return _check(false, description + ": " + _yard._notice)


func _can_key(key: Key, point: Vector3, changed: Callable, description: String) -> bool:
	_teleport(point)
	await _ticks(14)
	_yard.can_notice = ""
	_press(key)
	if not await _wait(func(): return changed.call() or not _yard.can_notice.is_empty(), description):
		return false
	return _check(changed.call(), description + ": " + _yard.can_notice)


func _racers_ready() -> bool:
	for name in ["alice", "bob"]:
		var player := _player(_peer(name))
		if player == null or player.global_position.distance_to(_can.global_position) > 1.8:
			return false
	return _yard.seats.is_parked()


func _block_spawn() -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 4
	body.collision_mask = 0
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.9, 1.0, 0.9)
	collision.shape = box
	body.add_child(collision)
	_level.add_child(body)
	body.global_position = _can.spawn_pose.origin
	return body


func _on_ground() -> bool:
	return _can.location == Can.Location.GROUND and _can.holder_peer == 0 and _can.collision_layer == 4


func _tank() -> float:
	return _yard.seats.vehicle.fuel_tank.level_liters


func _near(a: float, b: float) -> bool:
	return absf(a - b) < ROUNDING


func _near_ground(part: Node3D) -> Vector3:
	return Vector3(part.global_position.x - 0.85, 2.30, part.global_position.z)


func _socket_point() -> Vector3:
	return _yard.seats.vehicle.to_global(Vector3(-1.85, -0.34, 1.12))


func _filler_point() -> Vector3:
	return _yard.seats.vehicle.to_global(Vector3(-1.85, -0.34, -1.05))


func _local_player() -> Character:
	return _player(_peer(_role))


func _player(peer: int) -> Character:
	return _yard._actor(peer) if peer > 0 else null


func _peer(role: String) -> int:
	for peer: int in Network.players:
		if Network.players[peer].get("nick") == role:
			return peer
	return 0


func _teleport(point: Vector3) -> void:
	_local_player().global_position = point


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.pressed = true
	Input.parse_input_event(event)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)


func _ticks(count: int) -> void:
	for _tick in count:
		await _tree.physics_frame


func _wait(condition: Callable, description: String) -> bool:
	var deadline := Time.get_ticks_msec() + 9000
	while not condition.call():
		if Time.get_ticks_msec() >= deadline:
			return _check(false, "timeout: " + description)
		await _tree.physics_frame
	return true


func _wait_flags(names: Array, description: String) -> bool:
	return await _wait(func(): return names.all(_flag), description)


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String, value := "ok") -> void:
	var target := _control.path_join(name)
	var file := FileAccess.open(target + ".tmp", FileAccess.WRITE)
	file.store_string(value)
	file.close()
	DirAccess.rename_absolute(target + ".tmp", target)


func _read(name: String) -> String:
	return FileAccess.get_file_as_string(_control.path_join(name))


func _check(ok: bool, description: String) -> bool:
	if not ok:
		push_error("FAIL " + _role + ": " + description)
		_tree.quit(1)
	return ok
