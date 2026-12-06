extends Node

const COURSE := "res://scenes/tests/m1_wheel_comparison.tscn"
const Yard := preload("res://scripts/vehicles/wheel_yard.gd")
const Wheel := preload("res://scripts/vehicles/modular_wheel.gd")
const BLUE := &"yard_wheel_01"
const ORANGE := &"yard_wheel_02"
const DROP_X := -3.25
const DROP_Z := 5.0

var _network: Node
var _level: Node3D
var _yard: Yard
var _control: String
var _playable := false

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		_fail("expected scenario, role and barrier directory")
		return
	_playable = args[0] == "wheel_playable"
	var role := args[1]
	_control = args[2]
	_network = _tree.root.get_node("Network")
	if role != "server" and not _expect(not _network.join_game(role, "blue"), "could not join ENet"):
		return
	_level = (load(COURSE) as PackedScene).instantiate()
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_yard = _level.get_node("WheelYard")
	if role == "server":
		if _playable:
			_level._on_host_pressed("host", "blue")
		else:
			_network.start_host("dedicated", "blue", true)
		await _server()
	else:
		_level.main_menu.hide_menu()
		await _client(role)


func _server() -> void:
	if not _expect(_tree.root.multiplayer.multiplayer_peer is ENetMultiplayerPeer, "server did not bind ENet"):
		return
	if _playable and not _expect(_player(1) != null, "playable host has no avatar"):
		return
	print("SMOKE server-ready")
	if not await _server_race():
		return
	if not await _server_swap():
		return
	if not await _server_recover():
		return
	print("SMOKE m1-coop-passed")
	_network.leave_game()
	await _tree.process_frame
	_tree.quit()


func _server_race() -> bool:
	if not await _wait(_racers_ready, "two clients near the same wheel"):
		return false
	_mark("race")
	if not await _wait_flags(["race-alice", "race-bob"], "both clients observed the same race"):
		return false
	var winner := _wheel(BLUE).holder_peer
	if not _expect(
		(
			winner in [_peer("alice"), _peer("bob")]
			and _yard._version == 1
			and _rack_valid()
			and _read("race-alice") == str(winner)
			and _read("race-bob") == str(winner)
		),
		"double winner, replayed command or divergent holders",
	):
		return false
	_mark("prove-owner")
	if not await _wait_flags(["owner-denied"], "loser could not install the winner's wheel"):
		return false
	if not _expect(_yard._version == 1 and _wheel(BLUE).holder_peer == winner, "denied install mutated the wheel"):
		return false
	print("SMOKE wheel-exclusive-race-repeated-command-and-nonowner-denied")
	return await _mount_blue()


func _mount_blue() -> bool:
	_mark("install-blue")
	if not await _wait(func(): return _yard._installed() == _wheel(BLUE), "blue mounted by winner"):
		return false
	if not _host_profile(BLUE, 3.0):
		return false
	if _playable:
		_mark("join-late")
		if not await _wait_flags(["late-blue"], "late client's initial mounted ID"):
			return false
		if not _expect(_network.players.size() == 4, "expected playable host plus three clients"):
			return false
		print("SMOKE late-join-four-players-initial-mounted-id")
	return true


func _server_swap() -> bool:
	_mark("remove-blue")
	var alice := _peer("alice")
	if not await _wait(func(): return alice > 1 and _wheel(BLUE).holder_peer == alice, "Alice removed blue"):
		return false
	_mark("collect-orange")
	if not await _wait_flags(["drop-ready-alice", "drop-ready-bob"], "both holders chose shared drop target"):
		return false
	if not _expect(
		(
			_wheel(BLUE).holder_peer == _peer("alice")
			and _wheel(ORANGE).holder_peer == _peer("bob")
			and _host_profile(&"", 3.0)
		),
		"empty slot or held IDs did not match",
	):
		return false
	if not await _same_tick_drops():
		return false
	_mark("drops-applied")
	return await _mount_orange()


func _mount_orange() -> bool:
	if not await _wait_flags(["drops-seen-alice", "drops-seen-bob"], "clients saw reserved drops"):
		return false
	_mark("install-orange")
	if not await _wait(func(): return _yard._installed() == _wheel(ORANGE), "orange mounted on the same car"):
		return false
	if not _host_profile(ORANGE, 0.55):
		return false
	print("SMOKE host-applied-registered-blue-empty-brake-orange")
	return await _prove_drive()


func _same_tick_drops() -> bool:
	var blue := _wheel(BLUE)
	var orange := _wheel(ORANGE)
	var shared := Vector3(DROP_X, blue.spawn_pose.origin.y, DROP_Z)
	if not await _wait(
		func():
			return (
				_yard._drop_pose(_player(_peer("alice")), blue).origin.distance_to(shared) < 0.12
				and _yard._drop_pose(_player(_peer("bob")), orange).origin.distance_to(shared) < 0.12
			),
		"both first drop candidates overlapped on the host",
	):
		return false
	# Deliberately queue both in one physics step to make this race reproducible.
	_yard._enqueue(_peer("alice"), Yard.Action.DROP, BLUE, _yard._part_versions[BLUE])
	_yard._enqueue(_peer("bob"), Yard.Action.DROP, ORANGE, _yard._part_versions[ORANGE])
	if not await _wait(func(): return _on_ground(BLUE) and _on_ground(ORANGE), "simultaneous releases"):
		return false
	if not _expect(
		(
			blue.global_position.distance_to(shared) < 0.12
			and blue.global_position.distance_to(orange.global_position) >= 0.85
			and _rack_valid()
		),
		"two drops overlapped, vanished or duplicated",
	):
		return false
	_mark("reserved-separation", "%.3f" % blue.global_position.distance_to(orange.global_position))
	print("SMOKE same-tick-drops-reserved-distinct-destinations")
	return true


func _prove_drive() -> bool:
	var car := _yard.seats.vehicle
	var start := car.global_position
	_mark("drive-orange")
	if not await _wait(
		func(): return car.global_position.distance_to(start) > 0.7 and car.engine_force > 0.0,
		"remote actor drove the same host vehicle after swapping to orange",
	):
		return false
	if not _expect(is_equal_approx(_yard.socket.wheel_friction_slip, 0.55), "host drove with the wrong wheel"):
		return false
	_mark("brake-orange")
	if not await _wait(_yard.seats.is_parked, "parked after orange drive"):
		return false
	var alice := _peer("alice")
	_mark("take-blue-for-dropout")
	return await _wait(
		func(): return alice > 1 and _wheel(BLUE).holder_peer == alice,
		"Alice carrying blue before dropout",
	)


func _server_recover() -> bool:
	var blue := _wheel(BLUE)
	var blocker := _obstacle(blue.spawn_pose.origin)
	await _ticks(3)
	if not _expect(
		not _yard._ground_pose(blue, blue.spawn_pose.origin, blue.spawn_pose.basis).origin.is_finite(),
		"fixture did not block the original spawn",
	):
		return false
	_mark("disconnect-alice")
	if not await _wait(func(): return _peer("alice") == 0 and _on_ground(BLUE), "recovered wheel after departure"):
		return false
	if not _expect(
		(
			blue.global_position.distance_to(blue.spawn_pose.origin) > 0.85
			and _yard._installed() == _wheel(ORANGE)
			and _rack_valid()
		),
		"blocked spawn was reused, ID lost or installed wheel changed",
	):
		return false
	_mark("recovered", var_to_str(blue.global_transform))
	var acknowledgments := ["bob-recovered", "alice-left"]
	if _playable:
		acknowledgments.append("late-recovered")
	var result := await _wait_flags(acknowledgments, "surviving clients agreed with recovery pose")
	blocker.queue_free()
	if result:
		print("SMOKE carried-wheel-recovered-with-blocked-spawn-and-replicated-ground-pose")
	return result


func _client(role: String) -> void:
	if not await _wait(func(): return _player(_peer(role)) != null and _yard._has_snapshot, "initial host snapshot"):
		return
	var result := false
	if role == "late":
		result = await _late()
	elif await _client_race(role) and await _client_holds(role):
		result = await _alice() if role == "alice" else await _bob()
	if result:
		_tree.quit()


func _client_race(role: String) -> bool:
	var player := _player(_peer(role))
	var blue := _wheel(BLUE)
	var side := 1.0 if role == "alice" else -1.0
	player.global_position = blue.global_position + Vector3(0.75, -0.37, side)
	if not await _wait_flags(["race"], "race starts"):
		return false
	var expected: int = _yard._part_versions[BLUE]
	_yard._submit_action(Yard.Action.PICK_UP, BLUE)
	_yard._request_action.rpc_id(1, Yard.Action.PICK_UP, BLUE, expected, 0)
	if not await _wait(func(): return blue.location == Wheel.Location.HAND, "exclusive holder replicated"):
		return false
	if not _expect(
		_rack_valid() and blue.holder_peer > 1 and blue.collision_layer == 0,
		"client did not see exclusive held state",
	):
		return false
	_mark("race-" + role, str(blue.holder_peer))
	return await _client_prove_owner(role)


func _client_prove_owner(role: String) -> bool:
	var blue := _wheel(BLUE)
	var winner := blue.holder_peer == _peer(role)
	if not winner and not await _deny_nonowner(role):
		return false
	if not await _wait_flags(["install-blue"], "host opens install phase"):
		return false
	if winner:
		if not await _press_near_socket(role, func(): return _yard._installed() == blue):
			return false
	return await _wait(func(): return _yard._installed() == blue, "blue verified on both clients")


func _deny_nonowner(role: String) -> bool:
	if not await _wait_flags(["prove-owner"], "nonowner probe starts"):
		return false
	_player(_peer(role)).global_position = _yard.seats.vehicle.to_global(Vector3(-1.65, -0.34, 2.27))
	await _ticks(14)
	_yard._submit_action(Yard.Action.INSTALL, BLUE)
	var denied := Yard.MESSAGES[Yard.Result.WRONG_STATE] as String
	if not await _wait(func(): return _yard._notice == denied, "nonowner rejected by host"):
		return false
	_mark("owner-denied")
	return true


func _client_holds(role: String) -> bool:
	if not await _wait_flags(["remove-blue"], "swap phase"):
		return false
	var player := _player(_peer(role))
	var piece := BLUE if role == "alice" else ORANGE
	if role == "alice":
		if not await _press_near_socket(
			role,
			func(): return _peer(role) > 1 and _wheel(BLUE).holder_peer == _peer(role),
		):
			return false
	else:
		if not await _wait_flags(["collect-orange"], "blue was removed") or not await _pickup(role, piece):
			return false
	var front := role == "alice"
	player.global_position = Vector3(DROP_X + (-1.25 if front else 1.25), 2.30, DROP_Z)
	player._body.global_rotation = Vector3(0, -PI / 2 if front else PI / 2, 0)
	_mark("drop-ready-" + role)
	if not await _wait(
		func(): return _flag("drops-applied") and _on_ground(BLUE) and _on_ground(ORANGE),
		"distinct releases replicated",
	):
		return false
	var separation := _wheel(BLUE).global_position.distance_to(_wheel(ORANGE).global_position)
	if not _expect(
		separation >= 0.85 and absf(separation - float(_read("reserved-separation"))) < 0.001,
		"drop overlap or wrong ground poses on client",
	):
		return false
	_mark("drops-seen-" + role)
	return await _wait_flags(["install-orange"], "install orange after both saw ground state")


func _alice() -> bool:
	if not await _wait_flags(["take-blue-for-dropout"], "take blue after orange drove"):
		return false
	if not await _pickup("alice", BLUE):
		return false
	if not await _wait_flags(["disconnect-alice"], "host blocked spawn before departure"):
		return false
	_network.leave_game()
	_mark("alice-left")
	print("SMOKE carrier-left-with-blue")
	return true


func _bob() -> bool:
	if not await _pickup("bob", ORANGE):
		return false
	if not await _press_near_socket("bob", func(): return _yard._installed() == _wheel(ORANGE)):
		return false
	if not await _drive_orange():
		Input.action_release("jump")
		return false
	var observed := await _observe_recovery("bob")
	Input.action_release("jump")
	return observed


func _drive_orange() -> bool:
	if not await _wait_flags(["drive-orange"], "remote driving begins"):
		return false
	var player := _player(_peer("bob"))
	var seats := _yard.seats
	player.global_position = seats.vehicle.to_global(Vector3(1.45, -0.34, 0.65))
	await _ticks(15)
	seats.request_entry(0)
	if not await _wait(func(): return seats.occupant(0) == _peer("bob"), "remote driver sat"):
		return false
	Input.action_press("move_forward")
	var brake := await _wait_flags(["brake-orange"], "host observed motion")
	Input.action_release("move_forward")
	if not brake:
		return false
	Input.action_press("jump")
	return await _wait_flags(["take-blue-for-dropout"], "host observed brake")


func _late() -> bool:
	if not _expect(
		(
			_yard._installed() == _wheel(BLUE)
			and _on_ground(ORANGE)
			and _rack_valid()
			and _yard._part_versions[BLUE] > 0
			and _yard._part_versions[ORANGE] == 0
		),
		"late client received the authored ground state instead of the installed ID",
	):
		return false
	_mark("late-blue")
	print("SMOKE late-client-received-complete-initial-wheel-state")
	return await _observe_recovery("late")


func _observe_recovery(role: String) -> bool:
	if not await _wait(
		func():
			return (
				_flag("recovered")
				and _on_ground(BLUE)
				and _yard._installed() == _wheel(ORANGE)
				and _wheel(BLUE).global_transform.is_equal_approx(str_to_var(_read("recovered")))
			),
		"same safe ground transform and installed ID on " + role,
	):
		return false
	if not _expect(_rack_valid() and is_equal_approx(_yard.socket.wheel_friction_slip, 0.55), "client profile drift"):
		return false
	_mark(role + "-recovered")
	print("SMOKE ", role, " agreed on recovered ground pose and orange R1")
	return await _wait(func(): return _network.players.is_empty(), "host ended session")


func _pickup(role: String, id: StringName) -> bool:
	var part := _wheel(id)
	var player := _player(_peer(role))
	var target := part.global_position + Vector3(-0.95, -0.33, 0.0)
	for tick in 8:
		player.velocity = Vector3.ZERO
		player.global_position = target
		await _tree.physics_frame
	await _ticks(4)
	var held := func(): return _peer(role) > 1 and part.holder_peer == _peer(role)
	for attempt in 8:
		_yard._notice = ""
		_yard._submit_action(Yard.Action.PICK_UP, id)
		if not await _wait(func(): return held.call() or not _yard._notice.is_empty(), "pickup by " + role):
			return false
		if held.call():
			return true
		if _yard._notice != Yard.MESSAGES[Yard.Result.MOVING]:
			break
		await _ticks(21)
	return _expect(false, "pickup by %s returned %s" % [role, _yard._notice])


func _press_near_socket(role: String, done: Callable) -> bool:
	var actor := _player(_peer(role))
	var target := _yard.seats.vehicle.to_global(Vector3(-1.65, -0.30, 1.10))
	for tick in 8:
		actor.velocity = Vector3.ZERO
		actor.global_position = target
		await _tree.physics_frame
	await _ticks(4)
	if not _expect(
		_yard._in_reach(actor, _yard.socket.global_position),
		"actor lost range to R1: %s against %s" % [actor.global_position, _yard.socket.global_position],
	):
		return false
	_yard._notice = ""
	var press := InputEventKey.new()
	press.physical_keycode = KEY_R
	press.pressed = true
	Input.parse_input_event(press)
	var release := press.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)
	if not await _wait(func(): return done.call() or not _yard._notice.is_empty(), "socket request by " + role):
		return false
	return _expect(done.call(), "socket by %s returned %s" % [role, _yard._notice])


func _host_profile(id: StringName, grip: float) -> bool:
	var car := _yard.seats.vehicle
	var mounted := _yard._installed()
	var current := mounted.piece_id if mounted != null else &""
	car.set_drive_command(0.7, 0.0, 0.0)
	var drives := car.engine_force > 0.0 and is_zero_approx(car.brake)
	var safe := is_zero_approx(car.engine_force) and car.brake > 0.0
	car.set_drive_command(0.0, 1.0, 0.0)
	return _expect(
		(
			current == id
			and is_equal_approx(_yard.socket.wheel_friction_slip, grip)
			and (safe if id.is_empty() else drives)
			and _rack_valid()
		),
		"host installed ID, grip or drive gate mismatch",
	)


func _racers_ready() -> bool:
	var point := _wheel(BLUE).global_position
	for role in ["alice", "bob"]:
		var player := _player(_peer(role))
		if player == null or player.global_position.distance_to(point) > 1.8:
			return false
	return _yard.seats.is_parked()


func _obstacle(point: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 4
	body.collision_mask = 0
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.90, 1.0, 0.90)
	collision.shape = box
	body.add_child(collision)
	_level.add_child(body)
	body.global_position = point
	return body


func _rack_valid() -> bool:
	return (
		_yard._parts.size() == 2
		and _yard._rack.get_child_count() == 2
		and _wheel(BLUE).piece_id == BLUE
		and _wheel(ORANGE).piece_id == ORANGE
	)


func _on_ground(id: StringName) -> bool:
	var part := _wheel(id)
	return part.location == Wheel.Location.GROUND and part.holder_peer == 0 and part.collision_layer == 4


func _wheel(id: StringName) -> Wheel:
	return _yard._parts[id]


func _player(id: int) -> Character:
	return _yard.seats.players.get_node_or_null(str(id)) as Character if id > 0 else null


func _peer(role: String) -> int:
	for id: int in _network.players:
		if _network.players[id].get("nick") == role:
			return id
	return 0


func _ticks(count: int) -> void:
	for tick in count:
		await _tree.physics_frame


func _expect(value: bool, message: String) -> bool:
	if not value:
		_fail(message)
	return value


func _wait(condition: Callable, description: String) -> bool:
	var deadline := Time.get_ticks_msec() + 9500
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			_fail("timeout: " + description)
			return false
		await _tree.physics_frame
	return true


func _wait_flags(names: Array, description: String) -> bool:
	return await _wait(func(): return names.all(_flag), description)


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String, value := "ok") -> void:
	var destination := _control.path_join(name)
	var temporary := destination + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if _expect(file != null, "could not create " + name):
		file.store_string(value)
		file.close()
		_expect(DirAccess.rename_absolute(temporary, destination) == OK, "could not publish " + name)


func _read(name: String) -> String:
	return FileAccess.get_file_as_string(_control.path_join(name))


func _fail(message: String) -> void:
	push_error(message)
	_tree.quit(1)
