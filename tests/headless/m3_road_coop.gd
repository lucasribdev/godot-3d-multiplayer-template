extends Node

const ARENA := preload("res://scenes/level/level.tscn")
const SCENARIO_PATH := "res://scenes/level/first_road_trip.tscn"
const SEATS := {"alice": 1, "bob": 2, "late": 3}

var _role: String
var _control: String
var _level: Node3D
var _seats: VehicleSeats
var _local_peer: int

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() == 3, "pass scenario, role and directory"):
		return
	_role = args[1]
	_control = args[2]
	var arena := ARENA.instantiate()
	arena.auto_start_dedicated_on_headless = false
	_tree.root.add_child(arena)
	_tree.current_scene = arena
	arena.main_menu.scenario_button.pressed.emit()
	await _tree.scene_changed
	_level = _tree.current_scene
	if not _check(_level.scene_file_path == SCENARIO_PATH, "select ROAD TRIP from arena menu"):
		return
	_seats = _level.vehicle_seats
	var menu: MainMenuUI = _level.main_menu
	menu.nick_input.text = _role
	if _role == "server":
		menu.host_button.pressed.emit()
		if await _host():
			_tree.quit(0)
	else:
		menu.address_input.text = "127.0.0.1:8080"
		menu.join_button.pressed.emit()
		if await _client():
			_tree.quit(0)


func _host() -> bool:
	if not _check(multiplayer.multiplayer_peer is ENetMultiplayerPeer, "playable ENet host bound"):
		return false
	_local_peer = 1
	print("SMOKE server-ready")
	if not await _wait(func(): return Network.players.size() == 3, "two clients registered"):
		return false
	_mark("join-late")
	if not await _wait(func(): return Network.players.size() == 4, "host and three clients registered"):
		return false
	if not await _board(0) or not await _wait(_four_occupants, "four different players used seats"):
		return false
	return await _park_and_disembark()


func _park_and_disembark() -> bool:
	# Move the occupied chassis to the authored bay to isolate the four-person exit geometry.
	var bay: Marker3D = _level.get_node("Environment/RoadTrip/Anchors/StationParking")
	_seats._drive.teleport(bay.global_transform)
	if not await _wait(_seats.is_parked, "settled in the station bay"):
		return false
	_mark("station")
	if not await _wait(
		func(): return ["alice", "bob", "late"].all(func(role: String) -> bool: return _flag("station-" + role)),
		"clients agreed on the occupied car in the station bay",
	):
		return false
	return await _exit_participants()


func _exit_participants() -> bool:
	for role in ["server", "alice", "bob", "late"]:
		_mark("exit-" + role)
		if role == "server" and not await _exit():
			return false
		if not await _wait(func(): return _flag("outside-" + role), "exit in bay: " + role):
			return false
	if not _check(_seats.occupant(0) == 0 and _seats.occupant(3) == 0, "seats cleared after exit"):
		return false
	print("SMOKE M3 four seats and four clear exits at the station")
	Network.leave_game()
	_mark("closed")
	return true


func _client() -> bool:
	if not await _wait(func(): return not _level.main_menu.is_menu_visible(), "Join confirmed registration"):
		return false
	_local_peer = multiplayer.get_unique_id()
	if not _check(_tree.root.get_camera_3d() != null and _seats.anchors.size() == 4, "local camera and four seats"):
		return false
	if not await _board(SEATS[_role]):
		return false
	if not await _wait(
		func(): return _flag("station") and _four_occupants() and _seats.vehicle.global_position.z > 50.0,
		"occupied chassis reached the station",
	):
		return false
	_mark("station-" + _role)
	if not await _wait(func(): return _flag("exit-" + _role), "clear exit turn") or not await _exit():
		return false
	return await _wait(func(): return _flag("closed"), "host completed the scenario")


func _board(seat: int) -> bool:
	var player := _seats.players.get_node_or_null(str(_local_peer)) as Character
	if not _check(player != null, "local avatar exists"):
		return false
	var start: Marker3D = _level.get_node("Environment/RoadTrip/Anchors/PlayerStart")
	if not _check(player.global_position.distance_to(start.global_position) < 4.5, "garage spawn near the marker"):
		return false
	var side := 1.65 if seat == 0 or seat == 2 else -1.65
	var longitudinal := 0.66 if seat < 2 else -0.69
	player.global_position = _seats.vehicle.to_global(Vector3(side, -0.34, longitudinal))
	await _tree.create_timer(0.24).timeout
	for _attempt in 8:
		_seats.request_entry(seat)
		for _tick in 15:
			if _seats.occupant(seat) == _local_peer:
				return true
			await _tree.physics_frame
	return _check(false, "seat %d was not confirmed" % seat)


func _exit() -> bool:
	var player := _seats.players.get_node(str(_local_peer)) as Character
	for _attempt in 8:
		_seats._notice = ""
		_seats.request_exit()
		if not await _wait(func(): return not player.is_in_vehicle or not _seats._notice.is_empty(), "exit response"):
			return false
		if not player.is_in_vehicle:
			return _check_exit_point(player.global_position)
		if _seats._notice != "Espere o veículo parar.":
			break
		await _tree.create_timer(0.24).timeout
	return _check(false, "station exit denied: " + _seats._notice)


func _check_exit_point(point: Vector3) -> bool:
	if not _check(point.z > 50.0 and point.z < 57.0 and point.y >= 0.0, "walkable station exit"):
		return false
	_mark("outside-" + _role)
	return true


func _four_occupants() -> bool:
	var peers: Dictionary[int, bool] = {}
	for seat in 4:
		var peer := _seats.occupant(seat)
		if peer == 0 or peers.has(peer):
			return false
		peers[peer] = true
	return true


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String) -> void:
	var file := FileAccess.open(_control.path_join(name), FileAccess.WRITE)
	file.store_string("ok")
	file.close()


func _wait(predicate: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 6500
	while not predicate.call():
		if Time.get_ticks_msec() >= deadline:
			return _check(false, "timeout waiting for " + label)
		await _tree.physics_frame
	return true


func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("M3 coop %s: %s" % [_role, label])
		_tree.quit(1)
	return ok
