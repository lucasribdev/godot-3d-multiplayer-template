extends Node

const LEVEL_PATH := "res://scenes/level/level.tscn"
const DRIVE := 0
const FRONT := 1
const ON_FOOT := -1
const CRUISE := Vector3(1, 0, 0)

var _network: Node
var _level: Node3D
var _seats: VehicleSeats
var _drive
var _control: String
var _playable: bool
var _port := 8080
var _home: Transform3D

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [3, 4]:
		_fail("expected scenario, role, barrier directory and optional client port")
		return
	_playable = args[0] == "playable"
	_control = args[2]
	if args.size() == 4:
		_port = int(args[3])
	_network = _tree.root.get_node("Network")
	if args[1] == "fifth":
		await _fifth()
		return
	if args[1] != "server" and not _expect(_join(args[1]), "client could not start ENet"):
		return

	_level = (load(LEVEL_PATH) as PackedScene).instantiate()
	_level.auto_start_dedicated_on_headless = not _playable
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_seats = _level.get_node("VehicleSeats")
	_drive = _seats.get_node("DriveSync")
	_home = _seats.vehicle.global_transform
	if args[1] == "server":
		if _playable:
			_level._on_host_pressed("host", "blue")
		await _server()
	else:
		_level.main_menu.hide_menu()
		await _client(args[1])


func _server() -> void:
	if not _expect(_tree.root.multiplayer.multiplayer_peer is ENetMultiplayerPeer, "server did not bind ENet"):
		return
	if _playable and not await _seat_local_host():
		return
	_report("server-ready")
	if not await _board_clients():
		return
	if not await _probe_commands():
		return
	var result := await _playable_run() if _playable else await _dedicated_run()
	if result:
		_report("server-passed")
		_network.leave_game()
		await _tree.process_frame
		_tree.quit()


func _seat_local_host() -> bool:
	var host := _player(1)
	if not _expect(is_instance_valid(host) and host.get_viewport().get_camera_3d() != null, "host is not playable"):
		return false
	host.global_position = _home.origin + Vector3(1.42, -0.32, -0.69)
	if not await _wait(_seats.is_parked, "parked before host boarded"):
		return false
	_seats.request_entry(2)
	return await _wait(func(): return _seats.seat_of(1) == 2, "host occupied a passenger bank")


func _board_clients() -> bool:
	if not await _wait(func(): return _avatar_near("driver", DRIVE), "driver reached the car"):
		return false
	_mark("board-driver")
	if not await _wait(func(): return _seats.occupant(DRIVE) == _peer("driver"), "remote driver board"):
		return false
	var generation: int = _drive.driver_generation
	if not await _wait(func(): return _avatar_near("observer", FRONT), "observer reached the car"):
		return false
	_mark("board-observer")
	if not await _wait(func(): return _seats.occupant(FRONT) == _peer("observer"), "remote passenger board"):
		return false
	return _expect(_drive.driver_generation == generation, "passenger transition changed the driver generation")


func _probe_commands() -> bool:
	_mark("probe")
	if not await _wait(func(): return _flag("probed-driver") and _flag("probed-observer"), "invalid packets sent"):
		return false
	if not _expect(
		_drive._last_sequence < 1000 and is_zero_approx(_seats.vehicle.engine_force),
		"invalid generation, input, age or sender reached the vehicle",
	):
		return false
	_report("rejected-non-driver-unknown-stale-nonfinite-range-and-generation")
	_mark("drive")
	return await _wait(
		func(): return _seats.vehicle.global_position.z > _home.origin.z + 2.0 and _seats.vehicle.engine_force > 0,
		"real remote acceleration",
	)


func _dedicated_run() -> bool:
	_mark("pause-stream")
	if not await _wait(func(): return _flag("stream-paused"), "driver suspended commands"):
		return false
	if not await _wait(_brakes_active, "host deadman brake", 450):
		return false
	var age: int = Time.get_ticks_msec() - _drive._last_command_ms
	if not _expect(age >= 300 and age <= 380, "watchdog brake outside the 300 ms window plus tick tolerance"):
		return false
	_report("command-expiration-applied-brake-at-%d-ms" % age)
	if not await _wait(_seats.is_parked, "parked after command loss"):
		return false
	_mark("resume")
	if not await _wait(
		func(): return _seats.vehicle.engine_force > 0 and _seats.vehicle.linear_velocity.length() > 1.0,
		"resumed driver moving",
	):
		return false
	return await _disconnect_and_replace()


func _disconnect_and_replace() -> bool:
	var generation: int = _drive.driver_generation
	_limit_peer_timeout(_peer("driver"))
	_mark("drop")
	if not await _wait(func(): return _seats.occupant(DRIVE) == 0, "moving driver's seat released"):
		return false
	if not _expect(
		_brakes_active() and _drive.driver_generation > generation and _drive._last_sequence == 0,
		"disconnect retained driver lease or traction",
	):
		return false
	_report("moving-driver-drop-invalidated-lease-and-braked")
	if not await _wait(_seats.is_parked, "parked after driver drop"):
		return false
	_mark("replace")
	if not await _wait(func(): return _seats.occupant(DRIVE) == _peer("observer"), "new remote driver"):
		return false
	if not await _wait(
		func():
			return (
				_flag("old-lease-tried")
				and _seats.vehicle.engine_force > 0
				and _drive._last_sequence > 0
				and _drive._last_sequence < 10000
			),
		"replacement accelerated from a new generation",
	):
		return false
	_report("replacement-rejected-old-lease-and-accelerated")
	return await _force_recovery()


func _playable_run() -> bool:
	_mark("join-late")
	if not await _wait(func(): return _flag("late-confirmed"), "late peer saw current pose and seats"):
		return false
	_mark("brake")
	if not await _wait(_brakes_active, "remote brake input"):
		return false
	if not await _wait(_seats.is_parked, "remote brake parked"):
		return false
	_report("remote-service-brake-parked")
	if not await _prove_capacity():
		return false
	if not await _same_tick_exits():
		return false
	return await _force_recovery()


func _prove_capacity() -> bool:
	_mark("try-fifth")
	if not await _wait(func(): return _flag("fifth-refused"), "fifth peer refused", 14000):
		return false
	if not _expect(
		_tree.root.multiplayer.get_peers().size() == 3 and _network.players.size() == 4,
		"playable host did not hold a four-player roster",
	):
		return false
	_report("playable-host-three-clients-late-pose-and-fifth-refused")
	return true


func _same_tick_exits() -> bool:
	var positive_path := _block(Vector3(1.10, 0.38, 0.66 + 0.27), Vector3(0.13, 1.7, 0.13))
	var negative_exit := _block(Vector3(-1.85, 0.38, 0.66), Vector3(0.70, 1.7, 0.70))
	var driver := _peer("driver")
	var observer := _peer("observer")
	await _ticks(3)
	_seats._enqueue(driver, VehicleSeats.Operation.EXIT, 0, 0)
	await _ticks(2)
	if not _expect(_seats.seat_of(driver) == DRIVE, "off-center obstacle passed through the swept capsule"):
		return false
	positive_path.queue_free()
	await _ticks(3)
	var version := _seats.occupancy_revision()
	_seats._enqueue(driver, VehicleSeats.Operation.EXIT, 0, 0)
	_seats._enqueue(observer, VehicleSeats.Operation.EXIT, 0, 0)
	await _ticks(2)
	negative_exit.queue_free()
	if not _expect(
		(
			_seats.seat_of(driver) == ON_FOOT
			and _seats.seat_of(observer) == FRONT
			and _seats.occupancy_revision() == version + 1
		),
		"two exits in one tick shared a walk capsule",
	):
		return false
	_report("off-center-exit-and-double-exit-blocked")
	return true


func _force_recovery() -> bool:
	var occupied: Array[Character] = []
	var epochs: Array[int] = []
	for seat in 4:
		var actor := _player(_seats.occupant(seat))
		if is_instance_valid(actor):
			occupied.append(actor)
			epochs.append(actor.walking_epoch)
	if not _expect(occupied.size() >= 1, "no connected occupant to exercise recovery"):
		return false
	_seats.vehicle.global_position = _home.origin + Vector3(53, -8, 0)
	if not await _wait(
		func(): return occupied.all(func(player): return not player.is_in_vehicle), "occupants recovered"
	):
		return false
	for index in occupied.size():
		var actor := occupied[index]
		if not _expect(
			(
				actor.walking_epoch > epochs[index]
				and actor.collision_layer == 1
				and actor.global_position.distance_to(_home.origin) < 10.0
			),
			"occupant did not get a safe position, new walking epoch and collision",
		):
			return false
	if not _expect(
		_brakes_active() and _seats.vehicle.global_position.distance_to(_home.origin) < 1.0,
		"vehicle did not reset safely"
	):
		return false
	_mark("recovered")
	_report("connected-occupants-recovered-safe-pose-new-walk-epoch")
	return await _wait(func(): return _flag("observer-checked-recovery"), "client applied recovery snapshot")


func _client(role: String) -> void:
	if not await _wait(func(): return _peer(role) > 1 and _player(_peer(role)) != null, "local avatar"):
		return
	if role == "late":
		if await _late():
			_tree.quit()
		return
	var bank := DRIVE if role == "driver" else FRONT
	var player := _player(_peer(role))
	var camera := player.get_viewport().get_camera_3d()
	player.global_position = _home.origin + Vector3(1.42 if bank == DRIVE else -1.42, -0.32, 0.65)
	if not await _wait(func(): return _flag("board-" + role), "seat request phase"):
		return
	_seats.request_entry(bank)
	if not await _wait(func(): return _seats.seat_of(_peer(role)) == bank and _flag("probe"), "confirmed seat"):
		return
	if not await _send_probes(role):
		return
	if not await _wait(func(): return _flag("drive"), "drive phase"):
		return
	var result := await _driver_client() if role == "driver" else await _observer_client(player, camera)
	if result:
		_tree.quit()


func _send_probes(role: String) -> bool:
	if role == "driver":
		_drive._driver = 0  # Keep this client receiving poses while its input stream is silent.
	var stale: int = _drive._latest_step
	await _tree.create_timer(0.42).timeout
	var gen: int = _drive.driver_generation
	var step: int = _drive._latest_step
	if role == "driver":
		for packet in [
			[gen, stale, CRUISE],
			[gen, step + 100000, CRUISE],
			[gen, step, Vector3(INF, 0, 0)],
			[gen, step, Vector3(2, 0, 0)],
			[gen + 9, step, CRUISE],
		]:
			_drive._submit_drive.rpc_id(1, packet[0], 1000, packet[1], packet[2])
			await _ticks(2)
	else:
		_drive._submit_drive.rpc_id(1, gen, 1000, step, CRUISE)
	await _ticks(5)
	_mark("probed-" + role)
	return true


func _driver_client() -> bool:
	_drive._driver = _peer("driver")
	Input.action_press("move_forward")
	if _playable:
		if not await _wait(func(): return _flag("brake"), "remote brake signal", 40000):
			return false
		Input.action_release("move_forward")
		Input.action_press("jump")
		var peer := _tree.root.multiplayer.multiplayer_peer as ENetMultiplayerPeer
		var rtt := peer.get_peer(1).get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)
		_report("remote-brake-sent-rtt-%d-ms" % rtt)
		return await _wait(func(): return _flag("recovered"), "playable run ended", 40000)
	if not await _wait(func(): return _flag("pause-stream"), "command-loss signal"):
		return false
	_drive._driver = 0
	_mark("stream-paused")
	for packet in 9:
		_drive._submit_drive.rpc_id(1, _drive.driver_generation, 1, _drive._latest_step, CRUISE)
		await _ticks(4)
	if not await _wait(func(): return _flag("resume"), "resume after timeout"):
		return false
	_drive._driver = _peer("driver")
	if not await _wait(func(): return _flag("drop"), "moving disconnect signal"):
		return false
	_mark("driver-disconnecting")
	# Stop the client tick before invalidating the socket without notifying the server.
	_seats.set_physics_process(false)
	var peer := _tree.root.multiplayer.multiplayer_peer as ENetMultiplayerPeer
	peer.get_peer(1).reset()
	_tree.root.multiplayer.multiplayer_peer = null
	return true


func _observer_client(player: Character, camera: Camera3D) -> bool:
	if not await _wait(
		func(): return _seats.vehicle.global_position.z > _home.origin.z + 1.0, "passenger received interpolated motion"
	):
		return false
	if not _expect(
		(
			_seats.vehicle.freeze
			and player.is_in_vehicle
			and player.global_position.distance_to(_seats.anchors[FRONT].global_position) < 0.30
			and camera != null
			and player.get_viewport().get_camera_3d() == camera
		),
		"passenger lost its anchor or camera",
	):
		return false
	_report("passenger-followed-replicated-car-with-same-camera")
	if not _playable and not await _replace_driver(player):
		return false
	if not await _wait(func(): return _flag("recovered") and not player.is_in_vehicle, "safe recovery observed", 40000):
		return false
	var point := player.global_position
	player.walking_position = Vector4(999, 0, 999, 0)
	if not _expect(
		point.is_equal_approx(player.global_position) and player.walking_epoch > 0 and player.collision_layer == 1,
		"old walking sample overwrote recovery",
	):
		return false
	_limit_peer_timeout(1)
	_mark("observer-checked-recovery")
	return await _wait(func(): return _network.players.is_empty(), "server stopped", 16000)


func _replace_driver(player: Character) -> bool:
	var old_generation: int = _drive.driver_generation
	if not await _wait(func(): return _flag("replace"), "driver replacement signal"):
		return false
	if not await _exit_for_replacement(player):
		return false
	player.global_position = _seats.vehicle.to_global(Vector3(1.42, -0.32, 0.66))
	await _ticks(15)
	_seats.request_entry(DRIVE)
	if not await _wait(func(): return _seats.seat_of(_peer("observer")) == DRIVE, "replacement confirmed"):
		return false
	_drive._submit_drive.rpc_id(1, old_generation, 10000, _drive._latest_step, CRUISE)
	await _ticks(3)
	_mark("old-lease-tried")
	Input.action_press("move_forward")
	return true


func _exit_for_replacement(player: Character) -> bool:
	for _attempt in 8:
		_seats._notice = ""
		_seats.request_exit()
		if not await _wait(
			func(): return not player.is_in_vehicle or not _seats._notice.is_empty(), "replacement exit response", 1500
		):
			return false
		if not player.is_in_vehicle:
			return true
		# Settling can cross the stop threshold between the server marker and the request.
		if _seats._notice != "Espere o veículo parar.":
			break
		await _ticks(15)
	return _expect(false, "replacement exit refused: " + _seats._notice)


func _late() -> bool:
	if not await _wait(func(): return _drive._latest_step >= 0 and _seats.occupant(DRIVE) != 0, "initial state"):
		return false
	if not _expect(
		(
			_seats.vehicle.global_position.z > _home.origin.z + 1.0
			and _seats.occupant(FRONT) != 0
			and _seats.occupant(2) == 1
		),
		"late peer received a spawn pose or an incomplete seat snapshot",
	):
		return false
	_limit_peer_timeout(1)
	_mark("late-confirmed")
	_report("late-peer-received-current-pose-and-three-occupants")
	return await _wait(func(): return _network.players.is_empty(), "server stopped after late join", 40000)


func _join(role: String) -> bool:
	return not _network.join_game(role, "blue", "127.0.0.1", _port)


func _fifth() -> void:
	var failed := [false]
	_network.server_disconnected.connect(func(): failed[0] = true)
	if not _expect(_join("fifth"), "fifth test could not start ENet"):
		return
	# A full ENet listener ignores the extra handshake. Bound only this
	# fixture's retry window so the connected clients can finish promptly.
	_limit_peer_timeout(1)
	if await _wait(func(): return failed[0] or not _network.players.is_empty(), "ENet connection refusal", 12000):
		if _expect(failed[0] and _network.players.is_empty(), "fifth player was registered"):
			_mark("fifth-refused")
			_report("fifth-peer-connection-failed")
			_tree.quit()


func _limit_peer_timeout(id: int) -> void:
	var network_peer := _tree.root.multiplayer.multiplayer_peer as ENetMultiplayerPeer
	network_peer.get_peer(id).set_timeout(8, 1000, 6000)


func _avatar_near(role: String, bank: int) -> bool:
	var player := _player(_peer(role))
	return is_instance_valid(player) and player.global_position.distance_to(_seats.anchors[bank].global_position) < 1.8


func _block(local_point: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	_level.add_child(body)
	body.global_transform = _seats.vehicle.global_transform * Transform3D(Basis.IDENTITY, local_point)
	return body


func _brakes_active() -> bool:
	return is_zero_approx(_seats.vehicle.engine_force) and _seats.vehicle.brake > 0.0


func _peer(role: String) -> int:
	for id: int in _network.players:
		if _network.players[id].get("nick") == role:
			return id
	return 0


func _player(id: int) -> Character:
	return _seats.players.get_node_or_null(str(id)) as Character


func _ticks(count: int) -> void:
	for tick in count:
		await _tree.physics_frame


func _wait(condition: Callable, description: String, timeout_ms := 10000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return _expect(false, "timeout: " + description)
		await _tree.physics_frame
	return true


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String) -> void:
	var file := FileAccess.open(_control.path_join(name), FileAccess.WRITE)
	if _expect(file != null, "could not create " + name):
		file.close()


func _report(event: String) -> void:
	print("SMOKE ", event)


func _expect(condition: bool, description: String) -> bool:
	if not condition:
		_fail(description)
	return condition


func _fail(description: String) -> void:
	push_error(description)
	_tree.quit(1)
