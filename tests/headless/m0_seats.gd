extends Node

const LEVEL_PATH := "res://scenes/level/level.tscn"
const ALICE := "SeatAlice"
const BOB := "SeatBob"
const DRIVE := 0
const FRONT := 1
const ON_FOOT := -1

var _network: Node
var _level: Node3D
var _seats: VehicleSeats
var _control: String
var _alice := 0
var _bob := 0

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() == 2 and args[0] in ["server", "alice", "bob"], "expected role and control path"):
		return
	_control = args[1]
	_network = _tree.root.get_node("Network")
	var server := args[0] == "server"
	if not server:
		var nickname := ALICE if args[0] == "alice" else BOB
		if not _check(not _network.join_game(nickname, "blue"), "client failed to connect"):
			return
	_level = (load(LEVEL_PATH) as PackedScene).instantiate()
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_seats = _level.get_node("VehicleSeats")
	if server:
		await _server()
	else:
		await _client(args[0] == "alice")


func _server() -> void:
	if not _check(
		_tree.root.multiplayer.multiplayer_peer is ENetMultiplayerPeer, "dedicated ENet server did not start"
	):
		return
	if not await _host_drive():
		return
	_report("server-ready")
	if not await _wait(_clients_at_car, "both client-owned avatars approaching"):
		return
	if not await _server_race_and_swap():
		return
	if not await _server_exit_and_recovery():
		return
	_report("server-passed")
	_network.leave_game()
	await _tree.process_frame
	_tree.quit()


func _host_drive() -> bool:
	var player: Character = _level.player_scene.instantiate()
	player.name = "1"
	_seats.players.add_child(player)
	player.global_position = Vector3(4, 2.32, 0.65)
	_level.main_menu.hide_menu()
	if not await _wait(_seats.is_parked, "parked chassis"):
		return false
	_seats.request_entry(DRIVE)
	await _ticks(3)
	if not _check(_seats.occupant(DRIVE) == 0, "a distant host avatar entered"):
		return false

	player.global_position = Vector3(1.45, 2.33, 0.65)
	if not await _test_motion_limits():
		return false
	if not await _check_host_controls(player):
		return false
	player.queue_free()
	await _tree.process_frame
	_seats.reset_session()
	return await _wait(_seats.is_parked, "parked chassis at start")


func _test_motion_limits() -> bool:
	for angular in [false, true]:
		if angular:
			_seats.vehicle.angular_velocity = Vector3(0, 0.65, 0)
		else:
			_seats.vehicle.linear_velocity = Vector3(0, 0, 0.55)
		_seats.request_entry(DRIVE)
		await _ticks(2)
		if not _check(_seats.occupant(DRIVE) == 0 and not _seats.is_parked(), "motion gate accepted entry"):
			return false
		_seats.vehicle.linear_velocity = Vector3.ZERO
		_seats.vehicle.angular_velocity = Vector3.ZERO
		for tick in 9:
			_seats.vehicle.linear_velocity = Vector3.ZERO
			_seats.vehicle.angular_velocity = Vector3.ZERO
			await _tree.physics_frame
		_seats.request_entry(DRIVE)
		await _ticks(1)
		if not _check(_seats.occupant(DRIVE) == 0 and not _seats.is_parked(), "entered before 200 ms of rest"):
			return false
		if not await _wait(_seats.is_parked, "motion gate reopened"):
			return false
	_report("host-rejected-range-linear-angular-and-short-stop")
	return true


func _check_host_controls(player: Character) -> bool:
	var camera := player.get_viewport().get_camera_3d()
	var path := player.get_path()
	var synchronizer := player.get_node("MultiplayerSynchronizer")
	_press_key(KEY_1)
	if not await _wait(func(): return _seats.occupant(DRIVE) == 1, "host entry via keyboard"):
		return false
	if not _check(camera != null and _attached(player, DRIVE), "host lost camera or failed to attach"):
		return false
	await _ticks(2)
	if not _check(_seat_capsule_is_isolated(player), "an occupied capsule was visible on the chassis layer"):
		return false
	if not await _drive_and_brake(player):
		return false
	_press_key(KEY_F)
	if not await _wait(func(): return _seats.seat_of(1) == ON_FOOT, "host exit via keyboard"):
		return false
	return await _check_on_foot(player, camera, path, synchronizer)


func _drive_and_brake(player: Character) -> bool:
	var start := _seats.vehicle.global_position
	Input.action_press("move_forward")
	var moved := await _wait(
		func(): return _seats.vehicle.global_position.z > start.z + 2.0, "movement from driver's input"
	)
	Input.action_release("move_forward")
	if not moved:
		return false
	_seats.request_exit()
	await _ticks(2)
	if not _check(_seats.occupant(DRIVE) == 1 and _attached(player, DRIVE), "moving exit or failed anchor follow"):
		return false
	Input.action_press("jump")
	var stopped := await _wait(_seats.is_parked, "host braking")
	Input.action_release("jump")
	return stopped


func _check_on_foot(player: Character, camera: Camera3D, path: NodePath, synchronizer: Node) -> bool:
	if not _check(
		(
			player.get_path() == path
			and player.get_node("MultiplayerSynchronizer") == synchronizer
			and player.get_viewport().get_camera_3d() == camera
			and _walking(player)
		),
		"host exit lost the existing avatar, synchronizer, collision or camera",
	):
		return false
	var point := player.global_position
	player.walking_position = Vector4(0, 0, 0, 0)
	if not _check(player.global_position.is_equal_approx(point), "stale on-foot packet overwrote approved pose"):
		return false
	await _ticks(8)
	Input.action_press("move_left")
	var walked := await _wait(func(): return absf(player.global_position.x - point.x) > 0.3, "walking after exit")
	Input.action_release("move_left")
	if walked:
		_report("host-keyboard-entered-drove-braked-exited-and-walked-same-avatar-camera-synchronizer")
	return walked


func _server_race_and_swap() -> bool:
	_mark("race")
	if not await _wait(func(): return _seats.occupant(DRIVE) != 0, "race winner"):
		return false
	_mark("take-front")
	if not await _wait(func(): return _seats.occupant(FRONT) != 0, "remaining passenger took front seat"):
		return false
	var before := _seats.occupant(DRIVE)
	var version := _seats.occupancy_revision()
	if not _check(
		_seats.occupant(FRONT) != before and _seats.occupant(2) == 0 and _seats.occupant(3) == 0 and version == 2,
		"race made more than one winner or a duplicate seat",
	):
		return false
	_report("one-winner-and-one-seat-per-peer")
	return await _server_swap(before, version)


func _server_swap(before: int, version: int) -> bool:
	_mark("offer-expiry")
	if not await _wait(func(): return _flag("expired-confirmation"), "expiry observed by Bob"):
		return false
	if not _check(_seats.occupancy_revision() == version, "expired or unilateral swap changed occupancy"):
		return false
	_mark("offer-fresh")
	if not await _wait(func(): return _seats.occupant(DRIVE) != before, "mutual swap"):
		return false
	var host_player := _player(_seats.occupant(DRIVE))
	if not _check(
		(
			_seats.occupancy_revision() == version + 1
			and _seats.occupant(FRONT) == before
			and _attached(host_player, DRIVE)
			and is_zero_approx(_seats.vehicle.engine_force)
		),
		"swap did not atomically exchange the seats or brake for the remote driver",
	):
		return false
	_report("expired-and-stale-offers-rejected-mutual-swap-published")
	return true


func _server_exit_and_recovery() -> bool:
	var bob_seat := _seats.seat_of(_bob)
	var side := signf(_seats.anchors[bob_seat].position.x)
	var obstruction := _block_exit(side, bob_seat)
	var other := _block_exit(-side, bob_seat)
	await _ticks(3)
	_mark("blocked-exit")
	if not await _wait(func(): return _flag("blocked-checked"), "blocked exit checked by Bob"):
		return false
	if not _check(
		_seats.seat_of(_bob) == bob_seat and _attached(_player(_bob), bob_seat), "blocked exit released seat"
	):
		return false
	other.queue_free()
	await _ticks(3)
	_mark("free-exit")
	if not await _wait(func(): return _seats.seat_of(_bob) == ON_FOOT, "Bob exit on available side"):
		return false
	var bob := _player(_bob)
	var exit_side := signf(_seats.vehicle.to_local(bob.global_position).x)
	if not _check(_walking(bob) and exit_side == -side, "host approved a blocked exit or did not restore collision"):
		return false
	_report("both-sides-blocked-then-free-alternate-exit")
	obstruction.queue_free()
	return await _server_recovery()


func _server_recovery() -> bool:
	_mark("reenter")
	if not await _wait(func(): return _seats.seat_of(_bob) == 3, "fourth bank occupied"):
		return false
	if not await _wait(func(): return _seats.seat_of(_bob) == ON_FOOT, "missing avatar recovered"):
		return false
	_report("disconnected-avatar-released-bank")
	return await _wait(func(): return _flag("alice-checked-recovery"), "remaining client replication")


func _client(is_alice: bool) -> void:
	if not await _wait(_have_clients, "both avatars registered"):
		return
	_level.main_menu.hide_menu()
	var local := _player(_alice if is_alice else _bob)
	local.global_position = Vector3(1.42 if is_alice else -1.42, 2.33, 0.65)
	var original_path := local.get_path()
	var original_camera := local.get_viewport().get_camera_3d()
	if not await _wait(func(): return _flag("race"), "race start"):
		return
	_seats.request_entry(DRIVE)
	if not await _wait(func(): return _flag("take-front") and _seats.occupant(DRIVE) != 0, "first winner"):
		return
	_seats.request_entry(FRONT)
	if not await _wait(
		func(): return _flag("offer-expiry") and _seats.seat_of(local.get_multiplayer_authority()) >= 0, "seats"
	):
		return
	if is_alice:
		await _alice_flow(local)
	else:
		await _bob_flow(local, original_path, original_camera)


func _alice_flow(local: Character) -> void:
	var first := _seats.seat_of(_alice)
	var target := FRONT if first == DRIVE else DRIVE
	_seats.request_swap(target)
	_seats.confirm_swap(1)
	if not await _wait(func(): return _flag("offer-fresh"), "fresh swap offer"):
		return
	_seats.request_swap(target)
	if not await _wait(func(): return _seats.seat_of(_alice) == target, "Alice saw swap"):
		return
	if not _check(_attached(local, target), "Alice lost her new anchor"):
		return
	if not await _wait(func(): return _flag("bob-leaving") and _seats.occupant(3) == 0, "Alice saw bank released"):
		return
	_mark("alice-checked-recovery")
	_report("alice-replicated-swap-and-recovery")
	if await _wait(func(): return _network.players.is_empty(), "end of server session"):
		_tree.quit()


func _bob_flow(local: Character, original_path: NodePath, original_camera: Camera3D) -> void:
	var first := _seats.seat_of(_bob)
	if not await _wait(func(): return _seats.incoming_offer() != 0, "first offer received"):
		return
	var expired := _seats.incoming_offer()
	if not await _wait(func(): return _seats.incoming_offer() == 0, "offer expired after 5 seconds"):
		return
	_seats.confirm_swap(expired)
	await _ticks(18)
	_mark("expired-confirmation")
	if not await _wait(func(): return _seats.incoming_offer() != 0, "fresh offer received"):
		return
	_seats._request.rpc_id(1, VehicleSeats.Operation.CONFIRM, _seats.incoming_offer(), _seats.occupancy_revision() - 1)
	await _ticks(18)
	if not _check(_seats.seat_of(_bob) == first, "stale occupancy version confirmed a swap"):
		return
	_press_key(KEY_G)
	if not await _wait(func(): return _flag("blocked-exit") and _seats.seat_of(_bob) != first, "confirmed swap"):
		return
	if await _bob_exit(local, original_path, original_camera):
		_tree.quit()


func _bob_exit(local: Character, original_path: NodePath, original_camera: Camera3D) -> bool:
	var current_seat := _seats.seat_of(_bob)
	_seats.request_exit()
	await _ticks(18)
	if not _check(_seats.seat_of(_bob) == current_seat and _attached(local, current_seat), "Bob lost his blocked seat"):
		return false
	_mark("blocked-checked")
	if not await _wait(func(): return _flag("free-exit"), "clear exit"):
		return false
	_seats.request_exit()
	if not await _wait(func(): return _flag("reenter") and _walking(local), "local on-foot restoration"):
		return false
	if not _check(
		local.get_path() == original_path and local.get_viewport().get_camera_3d() == original_camera,
		"remote-owned camera or node path changed",
	):
		return false
	local.global_position = Vector3(-1.42, 2.33, -0.69)
	await _ticks(20)
	_seats.request_entry(3)
	if not await _wait(func(): return _seats.seat_of(_bob) == 3, "Bob occupied rear seat"):
		return false
	_report("bob-restored-local-camera-and-collision-then-reentered")
	_mark("bob-leaving")
	_network.leave_game()
	await _tree.process_frame
	return true


func _block_exit(side: float, seat: int) -> StaticBody3D:
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 1
	blocker.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.8, 2.2, 0.9)
	shape.shape = box
	blocker.add_child(shape)
	_level.add_child(blocker)
	blocker.global_position = _seats.vehicle.to_global(Vector3(side * 1.85, 0.45, _seats.anchors[seat].position.z))
	return blocker


func _press_key(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = true
	Input.parse_input_event(event)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)


func _seat_capsule_is_isolated(player: Character) -> bool:
	var point := player.global_position
	var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 1.5, point + Vector3.UP * 0.38, 1)
	var space := _seats.vehicle.get_world_3d().direct_space_state
	return _seats.vehicle.collision_layer == 1 and space.intersect_ray(ray).is_empty()


func _attached(player: Character, seat: int) -> bool:
	return (
		is_instance_valid(player)
		and player.is_in_vehicle
		and player.collision_layer == 0
		and player.collision_mask == 0
		and player.global_position.distance_to(_seats.anchors[seat].global_position) < 0.18
	)


func _walking(player: Character) -> bool:
	return (
		is_instance_valid(player)
		and not player.is_in_vehicle
		and player.collision_layer == 1
		and player.collision_mask == 7
	)


func _have_clients() -> bool:
	for id: int in _network.players:
		match _network.players[id].get("nick"):
			ALICE:
				_alice = id
			BOB:
				_bob = id
	return is_instance_valid(_player(_alice)) and is_instance_valid(_player(_bob))


func _clients_at_car() -> bool:
	if not _have_clients():
		return false
	var anchor := _seats.anchors[DRIVE].global_position
	return (
		_player(_alice).global_position.distance_to(anchor) <= 2.0
		and _player(_bob).global_position.distance_to(anchor) <= 2.0
	)


func _player(id: int) -> Character:
	return _seats.players.get_node_or_null(str(id)) as Character


func _ticks(count: int) -> void:
	for tick in count:
		await _tree.physics_frame


func _wait(condition: Callable, description: String) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while not condition.call():
		if Time.get_ticks_msec() >= deadline:
			return _check(false, "timed out: " + description)
		await _tree.physics_frame
	return true


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String) -> void:
	var file := FileAccess.open(_control.path_join(name), FileAccess.WRITE)
	if _check(file != null, "could not create " + name):
		file.close()


func _report(event: String) -> void:
	print("SMOKE ", event)


func _check(condition: bool, explanation: String) -> bool:
	if not condition:
		push_error(explanation)
		_tree.quit(1)
	return condition
