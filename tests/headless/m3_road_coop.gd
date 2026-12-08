extends Node

const ROAD_TRIP := preload("res://scenes/level/first_road_trip.tscn")
const Yard := preload("res://scripts/level/road_trip_yard.gd")
const Navigation := preload("res://scripts/level/road_trip_navigation.gd")
const TIRE_ID := &"yard_wheel_01"
const STATION_TIRE := &"roadtrip_station_terrain_1"
const SEATS := {"alice": 1, "bob": 2, "late": 3}

var _duo: bool
var _role: String
var _control: String
var _level: Node3D
var _seats: VehicleSeats
var _local_peer: int
var _yard: Yard

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() == 3, "pass scenario, role and directory"):
		return
	_duo = args[0] == "road_duo"
	_role = args[1]
	_control = args[2]
	_level = ROAD_TRIP.instantiate()
	_level.auto_start_dedicated_on_headless = false
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_seats = _level.vehicle_seats
	_yard = _level.get_node("WheelYard")
	var menu: MainMenuUI = _level.main_menu
	menu.nick_input.text = _role
	if _role == "server":
		menu.host_button.pressed.emit()
		if not await _host():
			return
		var main_menu_button: Button = _level.pause_menu.get_node("Overlay/Panel/MarginContainer/Buttons/MainMenu")
		main_menu_button.pressed.emit()
		_mark("closed")
	else:
		menu.address_input.text = "127.0.0.1:8080"
		menu.join_button.pressed.emit()
		if _duo and _role == "late":
			if not await _check_late_result():
				return
		elif not await _client():
			return
	if await _wait(_back_at_menu, "returned to the RoadTrip session menu", 12000):
		print("SMOKE RoadTrip session ended and menu is ready")
		_tree.quit(0)


func _back_at_menu() -> bool:
	return (
		_tree.current_scene == _level
		and _level.main_menu.is_menu_visible()
		and not multiplayer.has_multiplayer_peer()
		and _level.players_container.get_child_count() == 0
	)


func _host() -> bool:
	if not _check(multiplayer.multiplayer_peer is ENetMultiplayerPeer, "playable ENet host bound"):
		return false
	_local_peer = 1
	print("SMOKE server-ready")
	if _duo:
		return await _drive_together()
	if not await _wait(func(): return Network.players.size() == 3, "two clients registered"):
		return false
	_mark("join-late")
	if not await _wait(func(): return Network.players.size() == 4, "host and three clients registered"):
		return false
	if (
		not await _contest_garage_wheel()
		or not await _board(0, false)
		or not await _wait(_four_occupants, "four different players used seats")
	):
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
	var passenger := _seats.occupant(1)
	for _attempt in 25:
		if _seats.occupant(0) == passenger:
			break
		if _seats.is_parked() and _seats._offer_id == 0:
			_seats.request_swap(1)
		await _tree.create_timer(0.24).timeout
	if not _check(_seats.occupant(0) == passenger, "seat swap committed: " + _seats._notice):
		return false
	if not await _wait(
		func(): return _seats.occupant(1) == _local_peer and _four_occupants(),
		"driver and front passenger swapped while keeping their seated pose",
	):
		return false
	_mark("swapped")
	if not await _wait(
		func(): return ["alice", "bob", "late"].all(func(role: String) -> bool: return _flag("swapped-" + role)),
		"all clients saw the swap and both avatars seated",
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
	print("SMOKE four seated occupants, replicated seat swap, cabin cameras and standing after exit")
	return true


func _client() -> bool:
	if not await _wait(func(): return not _level.main_menu.is_menu_visible(), "Join confirmed registration"):
		return false
	_local_peer = multiplayer.get_unique_id()
	if _duo:
		return await _service_as_client()
	if (
		not await _join_garage_wheel_test()
		or not _check(_tree.root.get_camera_3d() != null and _seats.anchors.size() == 4, "local camera and four seats")
		or not await _board(SEATS[_role], _role != "alice")
	):
		return false
	if not await _wait(
		func(): return _flag("station") and _four_occupants() and _seats.vehicle.global_position.z > 50.0,
		"occupied chassis reached the station",
	):
		return false
	_mark("station-" + _role)
	if (
		not await _observe_swap()
		or not await _wait(func(): return _flag("exit-" + _role), "clear exit turn")
		or not await _exit()
	):
		return false
	return await _wait(func(): return _flag("closed"), "host completed the scenario")


func _contest_garage_wheel() -> bool:
	var wheel: Node3D = _yard._parts[TIRE_ID]
	var host_player := _yard._actor(1)
	host_player.global_position = wheel.global_position + Vector3(-0.9, -0.33, 0)
	if not await _wait_for_interaction_pose(wheel, "wheel-contest"):
		return false
	var remote := _yard._actor(int(FileAccess.get_file_as_string(_control.path_join("contest-peer"))))
	if not _check(
		remote != null and host_player.get_inventory() == null and remote.get_inventory() == null, "no loadout"
	):
		return false
	# Allow the repositioned player to settle before recording the server's last accepted animation.
	await _tree.create_timer(0.35).timeout
	var animation_sequence := remote._animation_sequence
	var pickup_msec := remote._last_server_pickup_request_msec
	_mark("contest-start")
	_yard._submit_action(Yard.Action.PICK_UP, TIRE_ID)
	if not await _wait(
		func(): return _flag("contest-requested") and wheel.holder_peer > 0, "both contenders requested"
	):
		return false
	await _tree.create_timer(0.2).timeout
	if not _check(
		(
			_yard._part_versions[TIRE_ID] == 1
			and wheel.holder_peer in [1, remote.get_multiplayer_authority()]
			and remote._animation_sequence == animation_sequence
			and remote._last_server_pickup_request_msec == pickup_msec
		),
		"one wheel winner and the host rejected legacy animation and pickup",
	):
		return false
	return await _finish_wheel_contest(wheel)


func _finish_wheel_contest(wheel: Node3D) -> bool:
	_mark("contest-resolved")
	if not await _wait(func(): return _flag("contest-observed"), "client saw the exclusive holder"):
		return false
	if wheel.holder_peer == 1:
		_yard._submit_action(Yard.Action.DROP, TIRE_ID)
	if not await _wait(func(): return wheel.holder_peer == 0, "winner dropped the garage wheel"):
		return false
	print("SMOKE one RoadTrip wheel winner, no legacy loadout, and host rejected legacy requests")
	_mark("contest-done")
	return true


func _join_garage_wheel_test() -> bool:
	if _role == "alice":
		var player := _yard._actor(_local_peer)
		var wheel: Node3D = _yard._parts[TIRE_ID]
		if not _check(player.get_inventory() == null, "client spawned without a legacy inventory"):
			return false
		_mark("contest-peer", str(_local_peer))
		if not await _move_client_to(wheel.global_position + Vector3(0.9, -0.33, 0), "wheel-contest"):
			return false
		if not await _wait(func(): return _flag("contest-start"), "host opened the wheel contest"):
			return false
		player.request_animation_state.rpc_id(1, &"Attack1")
		player.request_pickup.rpc_id(1)
		_yard._request_action.rpc_id(1, Yard.Action.PICK_UP, TIRE_ID, 0, 0)
		_mark("contest-requested")
		if not await _wait(
			func(): return _flag("contest-resolved") and wheel.holder_peer > 0, "contested wheel resolved"
		):
			return false
		_mark("contest-observed")
		if wheel.holder_peer == _local_peer:
			_press_interaction(KEY_X)
	return await _wait(func(): return _flag("contest-done"), "garage wheel contest complete")


func _observe_swap() -> bool:
	if _role == "alice":
		for _attempt in 30:
			if _seats.occupant(0) == _local_peer:
				break
			var offer := _seats.incoming_offer()
			if offer > 0:
				_seats.confirm_swap(offer)
			await _tree.create_timer(0.24).timeout
	if not await _wait(
		func(): return _flag("swapped") and _seats.occupant(1) == 1 and _four_occupants(),
		"swapped players keep their pose on this peer",
	):
		return false
	_mark("swapped-" + _role)
	return true


func _drive_together() -> bool:
	if not await _contest_map_as_host():
		return false
	return await _drive_with_map()


func _drive_with_map() -> bool:
	var wheel: Node3D = _yard._parts[TIRE_ID]
	if (
		not await _wait_for_interaction_pose(wheel, "garage-wheel")
		or not await _wait_for_interaction_pose(_yard.socket, "wheel-socket")
	):
		return false
	if not await _wait(
		func(): return _seats.vehicle.required_wheel_installed and _seats.occupant(1) > 1,
		"remote wheel installation and boarding",
	):
		return false
	var bay: Marker3D = _level.get_node("Environment/RoadTrip/Anchors/StationParking")
	var approach := _route_points(["Approach"])
	# Stop at the station approach even when more waypoints are added before it.
	var to_station := approach.filter(func(point: Vector3) -> bool: return point.z <= bay.global_position.z)
	if not await _board(0, false) or not await _drive_leg(to_station, 7.0):
		return false
	_mark("duo-station")
	if not await _service_station_as_host() or not await _board(0, false):
		return false
	return await _finish_together()


func _service_station_as_host() -> bool:
	if not await _exit() or not await _wait_for_interaction_pose(_yard.can, "station-can"):
		return false
	var actor := _yard._actor(1)
	actor.global_position = _yard.can.global_position + Vector3(0, -0.10, -0.85)
	if not await _contest_can_as_host():
		return false
	if not await _wait_for_interaction_pose(_yard.filler, "fuel-filler") or not await _replace_station_tire(actor):
		return false
	if not await _wait(
		func(): return _yard.refueled and _yard.can.location == Yard.Carryable.Location.GROUND, "client refueled"
	):
		return false
	_mark("station-state.json", JSON.stringify(_station_state()))
	if not await _wait(func(): return _flag("station-agreed"), "client confirmed matching slots and fuel"):
		return false
	print(
		(
			"SMOKE station | one can pickup winner | host mounted %s | client refueled | %s"
			% [
				STATION_TIRE,
				JSON.stringify(_station_state()),
			]
		)
	)
	return true


func _contest_can_as_host() -> bool:
	var revision := _yard._can_version(_yard.can)
	_mark("can-contest")
	_yard._submit_can_action(Yard.CanAction.PICK_UP)
	if not await _wait(func(): return _yard.can.holder_peer > 0 and _flag("can-requested"), "two can pickup requests"):
		return false
	if not await _wait(func(): return _flag("can-observed"), "client saw a single can holder"):
		return false
	if not _check(_yard._can_version(_yard.can) == revision + 1, "exactly one successful can pickup"):
		return false
	if _yard.can.holder_peer == 1:
		_press_interaction(KEY_X)
		if not await _wait(func(): return _yard.can.holder_peer == 0, "host left the can for the client"):
			return false
	_mark("can-available")
	return true


func _replace_station_tire(actor: Character) -> bool:
	var spare: Yard.Wheel = _yard._parts[STATION_TIRE]
	var old := _yard._installed()
	var socket_pos := _yard.socket.global_position - _seats.vehicle.global_basis.x * 0.9 - Vector3.UP * 0.22
	actor.global_position = socket_pos
	_yard._submit_action(Yard.Action.REMOVE, old.piece_id)
	if not await _wait(func(): return _yard._held(1) == old, "host removed the original wheel"):
		return false
	var storage: Marker3D = _level.get_node("Environment/RoadTrip/Station/RemovedWheelArea")
	actor.global_position = storage.global_position + actor._body.global_basis.z * Yard.DROP_OFFSET + Vector3.UP * 0.07
	_press_interaction(KEY_X)
	if not await _wait(
		func(): return old.location == Yard.Wheel.Location.GROUND, "original wheel left in the return area"
	):
		return false
	actor.global_position = spare.global_position + Vector3(0.0, -0.36, -0.72)
	_press_interaction(KEY_R)
	if not await _wait(func(): return _yard._held(1) == spare, "host claimed the spare station wheel"):
		return false
	_mark("station-wheel-held")
	if not await _wait(func(): return _flag("station-wheel-observed"), "client saw the station wheel's single holder"):
		return false
	actor.global_position = socket_pos
	_press_interaction(KEY_R)
	return await _wait(func(): return _yard._installed() == spare, "host fitted the chosen spare in R1")


func _station_state() -> Dictionary:
	var ids := []
	for index in _yard._sockets.size():
		var wheel := _yard._installed(index)
		ids.append(str(wheel.piece_id) if wheel != null else "")
	return {
		"slots": ids,
		"tank": snappedf(_seats.vehicle.fuel_tank.level_liters, 0.000001),
		"can": snappedf(_yard.can.level_liters, 0.000001),
	}


func _contest_map_as_host() -> bool:
	var player := _yard._actor(1)
	player.global_position = _yard.workshop_map.global_position + Vector3(-0.65, -0.85, 1.05)
	if not await _wait(_map_contenders_in_range, "both contenders reached the paper"):
		return false
	_mark("map-start")
	_press_interaction(KEY_R)
	if not await _wait(
		func(): return _flag("map-client-result") and _yard.map_collected, "both peers resolved the pickup"
	):
		return false
	var host_won := _yard._notice == Yard.MESSAGES[Yard.Result.MAP_COLLECTED]
	var client_won := FileAccess.get_file_as_string(_control.path_join("map-client-result")) == "won"
	var map: TextureRect = _level.get_node("Navigation/HUD/Map")
	_press_interaction(KEY_M)
	if not _check(host_won != client_won and map.visible, "one winner and the host can open the shared map"):
		return false
	_press_interaction(KEY_M)
	_mark("map-resolved")
	print("SMOKE one confirmed paper pickup and shared map access")
	return true


func _map_contenders_in_range() -> bool:
	if not _flag("map-client-ready"):
		return false
	for id in multiplayer.get_peers():
		var actor := _yard._actor(id)
		if actor != null and _yard._map_in_reach(actor):
			return true
	return false


func _contest_map_as_client() -> bool:
	var map: TextureRect = _level.get_node("Navigation/HUD/Map")
	_press_interaction(KEY_M)
	_yard._request_map_pickup.rpc_id(1)
	await _tree.create_timer(0.3).timeout
	if not _check(not map.visible and not _yard.map_collected, "M and an out-of-range request leave the paper locked"):
		return false
	var actor := _yard._actor(_local_peer)
	actor.global_position = _yard.workshop_map.global_position + Vector3(0.65, -0.85, 1.05)
	_mark("map-client-ready")
	if not await _wait(func(): return _flag("map-start"), "both have a chance to collect"):
		return false
	_yard._request_map_pickup.rpc_id(1)
	if not await _wait(
		func(): return _yard.map_collected and not _yard.workshop_map.visible, "paper disappeared on client"
	):
		return false
	await _tree.create_timer(0.2).timeout
	_mark("map-client-result", "won" if _yard._notice == Yard.MESSAGES[Yard.Result.MAP_COLLECTED] else "shared")
	return await _wait(func(): return _flag("map-resolved"), "host verified the single pickup")


func _finish_together() -> bool:
	if not await _wait(func(): return _yard.refueled and _flag("duo-boarded"), "client refueled and opened the map"):
		return false
	if not await _drive_via_maintenance() or not await _wait_for_repeater():
		return false
	var objective: Label = _level.get_node("Navigation/HUD/Objective/Text/Line")
	if not await _wait(
		func(): return _yard._result.elapsed_msec > 0 and _heard_final() and " L" in objective.text,
		"seated host sees fuel quantity and the final caption",
	):
		return false
	_mark("result.json", JSON.stringify(_yard._result))
	_mark("result-ready")
	if not await _wait(func(): return _flag("duo-arrived"), "client received the same result"):
		return false
	if not await _wait(func(): return _flag("late-result"), "late client received the result", 16000):
		return false
	print("SMOKE two-player journey, passenger map open while driving, and identical result for all peers")
	return true


func _drive_via_maintenance() -> bool:
	var bay: Marker3D = _level.get_node("Environment/RoadTrip/Anchors/MaintenanceParking")
	var approach := _route_points(["Dirt"])
	approach.append_array([Vector3(0.4, 0, 147.3), Vector3(2.6, 0, 149.9), bay.global_position])
	if not await _drive_leg(approach, 5.1) or not await _exit(false):
		return false
	var actor := _yard._actor(_local_peer)
	actor.global_position = _yard.battery.global_position + Vector3(-0.75, -0.12, -0.26)
	await _tree.physics_frame
	_press_interaction(KEY_R)
	if not await _wait(func(): return _yard._holds_battery(_local_peer), "host picks up battery at the house"):
		return false
	actor.global_position = _seats.vehicle.to_global(Vector3(0.72, -0.33, -2.34))
	await _tree.physics_frame
	_press_interaction(KEY_H)
	if not await _wait(func(): return _yard._trunk_item(0) == _yard.battery, "host stows battery before driving"):
		return false
	print("SMOKE battery picked up at the house and stowed")
	if not await _board(0, false):
		return false
	Input.action_press("move_backward", 0.78)
	var reversed := await _wait(func(): return _seats.vehicle.global_position.x < 0.9, "reverse from maintenance")
	Input.action_release("move_backward")
	Input.action_press("jump")
	var parked := await _wait(_seats.is_parked, "settled after reversing")
	Input.action_release("jump")
	var arrival := _route_points(["Arrival"])
	return reversed and parked and await _drive_leg(arrival.slice(1), 3.6)


func _wait_for_repeater() -> bool:
	if not _check(not _yard.completed, "parking and keeping the group aboard cannot finish"):
		return false
	_mark("parked-for-repeater")
	if not await _wait_for_interaction_pose(_yard.repeater_panel, "repeater"):
		return false
	if not await _wait(_yard.battery_installed, "remote walker installed the battery"):
		return false
	if not _check(not _yard.completed and _yard._trunk_item(0) == null, "battery leaves cargo before the result"):
		return false
	_mark("join-late")
	print("SMOKE remote battery installation committed; result waits for final transmission")
	return await _wait(func(): return _yard.completed, "host published the result after the transmission", 12000)


func _heard_final() -> bool:
	var navigation: Navigation = _level.get_node("Navigation")
	return (
		navigation._heard_repeater
		and navigation._radio.stream == Navigation.REPEATER_STREAM
		and navigation._caption.text == Navigation.REPEATER_MESSAGE
	)


func _service_as_client() -> bool:
	if not await _contest_map_as_client() or not await _install_from_client() or not await _board(1, false):
		return false
	if not await _wait(func(): return _flag("duo-station"), "journey reached station", 15000):
		return false
	if not await _refuel_from_client() or not await _confirm_station_state() or not await _board(1, false):
		return false
	_press_interaction(KEY_M)
	var map := _level.get_node("Navigation/HUD/Map") as TextureRect
	if not _check(map.visible, "seated passenger opened the map"):
		return false
	_mark("duo-boarded")
	if not await _activate_as_client():
		return false
	return await _check_copied_result("duo-arrived", 12000, map)


func _activate_as_client() -> bool:
	if not await _wait(func(): return _flag("parked-for-repeater"), "host parked in the repeater yard", 45000):
		return false
	if not await _exit(false):
		return false
	var actor := _yard._actor(_local_peer)
	actor.global_position = _seats.vehicle.to_global(Vector3(0.72, -0.33, -2.34))
	if not await _wait(func(): return "H · Retirar do espaço 1" in _yard.controls_hint, "battery in reachable trunk"):
		return false
	_press_interaction(KEY_H)
	if not await _wait(func(): return _yard._holds_battery(_local_peer), "client withdrew the same battery"):
		return false
	var point := _yard.repeater_panel.global_position + Vector3(0.0, -0.85, -0.8)
	if not await _move_client_to(point, "repeater"):
		return false
	_press_interaction(KEY_R)
	return true


func _check_late_result() -> bool:
	if not await _wait(func(): return not _level.main_menu.is_menu_visible(), "late client registered"):
		return false
	var map: TextureRect = _level.get_node("Navigation/HUD/Map")
	if not await _wait(
		func(): return _yard.map_collected and not _yard.workshop_map.visible, "late joiner got the map"
	):
		return false
	_press_interaction(KEY_M)
	if not await _wait(
		func(): return _yard._has_snapshot and str(_station_state().slots[0]) == str(STATION_TIRE),
		"late client sees the station tire installed in R1",
	):
		return false
	if not await _wait(
		func(): return _yard.battery_installed() and _heard_final() and not _shows_arrival(),
		"late player sees installed battery, hears the final broadcast before the result",
	):
		return false
	return await _check_copied_result("late-result", 12000, map)


func _shows_arrival() -> bool:
	var label: Label = _level.get_node("Navigation/HUD/Objective/Text/Line")
	return "Viagem concluída" in label.text


func _check_copied_result(acknowledgment: String, timeout_ms: int, map: TextureRect = null) -> bool:
	if not await _wait(
		func(): return _yard.completed and _flag("result-ready") and _heard_final() and _shows_arrival(),
		"journey result and final caption received",
		timeout_ms
	):
		return false
	if not _check(
		JSON.stringify(_yard._result) == FileAccess.get_file_as_string(_control.path_join("result.json")),
		"client received the same elapsed time, wheel and fuel as the host",
	):
		return false
	if map != null and not _check(map.visible, "map stayed open to arrival"):
		return false
	_mark(acknowledgment)
	return await _wait(func(): return _flag("closed"), "host completed the scenario", 15000)


func _install_from_client() -> bool:
	if not await _wait(func(): return _yard.fuel_state_ready() and _yard._has_snapshot, "initial yard state"):
		return false
	var wheel: Node3D = _yard._parts[TIRE_ID]
	if not await _move_client_to(wheel.global_position + Vector3(-0.9, -0.33, 0), "garage-wheel"):
		return false
	_press_interaction(KEY_R)
	if not await _wait(func(): return _yard._held(_local_peer) != null, "wheel pickup replicated"):
		return false
	if not await _move_client_to(_yard.socket.global_position + Vector3(-0.9, -0.25, 0), "wheel-socket"):
		return false
	_press_interaction(KEY_R)
	return await _wait(func(): return _seats.vehicle.required_wheel_installed, "wheel mount replicated")


func _refuel_from_client() -> bool:
	if (
		not await _exit()
		or not await _move_client_to(_yard.can.global_position + Vector3(-0.8, 0.0, 0), "station-can")
		or not await _contest_station_can()
	):
		return false
	var status: Control = _level.get_node("Navigation/HUD/Vehicle")
	var instruments: Control = _level.get_node("Navigation/HUD/Instruments")
	var action: Label = _level.get_node("Navigation/HUD/Context/Text/Action")
	if not await _wait(
		func():
			return (
				_yard.can.holder_peer == _local_peer
				and not status.is_visible_in_tree()
				and not instruments.is_visible_in_tree()
				and action.is_visible_in_tree()
				and "X · Soltar galão" in action.text
			),
		"walking client carrying the can sees its action and no vehicle panel",
	):
		return false
	if not await _move_client_to(_yard.filler.global_position + Vector3(-0.9, -0.25, 0), "fuel-filler"):
		return false
	if not await _wait(
		func(): return _flag("station-wheel-held") and _yard._parts[STATION_TIRE].holder_peer == 1,
		"one host holder for the station wheel",
	):
		return false
	_mark("station-wheel-observed")
	_press_interaction(KEY_R)
	if not await _wait(func(): return _yard.refueled, "fuel transfer replicated"):
		return false
	_press_interaction(KEY_X)
	return await _wait(func(): return _yard.can.holder_peer == 0, "fuel can drop replicated")


func _contest_station_can() -> bool:
	if not await _wait(func(): return _flag("can-contest"), "host opened the can contest"):
		return false
	_yard._submit_can_action(Yard.CanAction.PICK_UP)
	_mark("can-requested")
	if not await _wait(func(): return _yard.can.holder_peer > 0, "can pickup resolved"):
		return false
	_mark("can-observed")
	if not await _wait(func(): return _flag("can-available"), "host agreed on the contest winner"):
		return false
	if _yard.can.holder_peer == _local_peer:
		return true
	var actor := _yard._actor(_local_peer)
	actor.global_position = _yard.can.global_position + Vector3(-0.8, 0, 0)
	# Allow the remote pose and dropped can to settle before the authorized retry.
	await _tree.create_timer(0.24).timeout
	_press_interaction(KEY_R)
	return await _wait(func(): return _yard.can.holder_peer == _local_peer, "client picked up the dropped can")


func _confirm_station_state() -> bool:
	if not await _wait(func(): return _flag("station-state.json"), "host recorded the serviced vehicle"):
		return false
	var expected := FileAccess.get_file_as_string(_control.path_join("station-state.json"))
	if not await _wait(func(): return JSON.stringify(_station_state()) == expected, "matching slots and volumes"):
		return false
	_mark("station-agreed")
	return true


func _press_interaction(key: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _move_client_to(point: Vector3, phase: String) -> bool:
	var player := _seats.players.get_node(str(_local_peer)) as Character
	player.global_position = point
	_mark("moved-" + phase)
	return await _wait(func(): return _flag("in-reach-" + phase), "host saw client near " + phase)


func _wait_for_interaction_pose(target: Node3D, phase: String) -> bool:
	await _tree.physics_frame
	var ready := func() -> bool:
		if not _flag("moved-" + phase) or not _seats.is_parked():
			return false
		for peer in multiplayer.get_peers():
			var player := _yard._actor(peer)
			if player != null and not player.is_in_vehicle and _yard._in_reach(player, target.global_position):
				return true
		return false
	if not await _wait(ready, "parked car and remote player within reach of " + phase, 10000):
		return false
	_mark("in-reach-" + phase)
	return true


func _route_points(legs: Array[String]) -> Array[Vector3]:
	var points: Array[Vector3] = []
	for leg in legs:
		for point: Marker3D in _level.get_node("Environment/RoadTrip/Routes/" + leg).get_children():
			points.append(point.global_position)
	return points


func _drive_leg(points: Array[Vector3], target_speed: float) -> bool:
	var car := _seats.vehicle
	for point in points:
		var deadline := Time.get_ticks_msec() + 7000
		while Vector2(car.global_position.x - point.x, car.global_position.z - point.z).length() >= 2.0:
			if Time.get_ticks_msec() >= deadline or car.fuel_tank.level_liters <= 0.0:
				_stop_driving()
				return _check(
					false, "car stalled near %s at %.3f L" % [car.global_position, car.fuel_tank.level_liters]
				)
			var local := car.to_local(Vector3(point.x, car.global_position.y, point.z))
			var steer := clampf(-atan2(local.x, local.z) * 2.8, -1.0, 1.0)
			var speed := car.linear_velocity.dot(car.global_basis.z)
			Input.action_press("move_forward", clampf((target_speed - speed) * 0.8, 0.0, 1.0))
			Input.action_press("move_left", maxf(-steer, 0.0))
			Input.action_press("move_right", maxf(steer, 0.0))
			await _tree.physics_frame
	_stop_driving()
	Input.action_press("jump")
	var parked := await _wait(_seats.is_parked, "parked at waypoint")
	Input.action_release("jump")
	return parked


func _stop_driving() -> void:
	for action in ["move_forward", "move_left", "move_right"]:
		Input.action_release(action)


func _board(seat: int, from_garage := true) -> bool:
	var player := _seats.players.get_node_or_null(str(_local_peer)) as Character
	if not _check(player != null, "local avatar exists"):
		return false
	var start: Marker3D = _level.get_node("Environment/RoadTrip/Anchors/PlayerStart")
	if (
		from_garage
		and not _check(player.global_position.distance_to(start.global_position) < 4.5, "garage spawn near the marker")
	):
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


func _exit(at_station := true) -> bool:
	var player := _seats.players.get_node(str(_local_peer)) as Character
	for _attempt in 8:
		_seats._notice = ""
		_seats.request_exit()
		if not await _wait(func(): return not player.is_in_vehicle or not _seats._notice.is_empty(), "exit response"):
			return false
		if not player.is_in_vehicle:
			return not at_station or _check_exit_point(player.global_position)
		if _seats._notice != "Espere o veículo parar.":
			break
		await _tree.create_timer(0.24).timeout
	return _check(false, "exit denied: " + _seats._notice)


func _check_exit_point(point: Vector3) -> bool:
	var player := _seats.players.get_node(str(_local_peer)) as Character
	if not _check(
		(
			point.z > 49.0
			and point.z < 57.0
			and point.y >= 0.0
			and player._body.animation_player.current_animation not in [&"SitDriver", &"SitPassenger"]
			and not is_instance_valid(player._spring_arm_offset._seat)
			and player.collision_layer != 0
		),
		"walkable station exit restores the on-foot pose",
	):
		return false
	_mark("outside-" + _role)
	return true


func _four_occupants() -> bool:
	var peers: Dictionary[int, bool] = {}
	for seat in 4:
		var peer := _seats.occupant(seat)
		var player := _seats.players.get_node_or_null(str(peer)) as Character
		if player == null or peers.has(peer):
			return false
		var anchor := _seats.anchors[seat]
		if player._body.global_basis.z.dot(anchor.global_basis.z) < 0.9 or not _has_seated_pose(player, seat):
			return false
		if peer == _local_peer and not _has_cabin_view(player, anchor):
			return false
		peers[peer] = true
	return true


func _has_seated_pose(player: Character, seat: int) -> bool:
	var expected := &"SitDriver" if seat == 0 else &"SitPassenger"
	if player._body.animation_player.current_animation != expected:
		return false
	var skeleton := player.part_grip.get_parent().get_parent() as Skeleton3D
	var pelvis := skeleton.get_bone_global_pose(skeleton.find_bone("pelvis")).origin
	if absf(pelvis.x) > 0.06 or pelvis.y < 0.12 or pelvis.y > 0.40:
		return false
	for side in [".L", ".R"]:
		var hip := skeleton.get_bone_global_pose(skeleton.find_bone("thigh" + side)).origin
		var knee := skeleton.get_bone_global_pose(skeleton.find_bone("shin" + side)).origin
		var ankle := skeleton.get_bone_global_pose(skeleton.find_bone("foot" + side)).origin
		if knee.z - hip.z <= 0.30 or knee.y - ankle.y <= 0.20:
			return false
	return true


func _has_cabin_view(player: Character, anchor: Marker3D) -> bool:
	var view := player._spring_arm_offset
	var camera := _tree.root.get_camera_3d()
	return (
		view.is_first_person
		and view._seat == anchor
		and camera == view._camera
		and camera.global_position.distance_to(anchor.to_global(Vector3(0.0, 0.86, 0.02))) < 0.15
		and (-camera.global_basis.z).dot(anchor.global_basis.z) > 0.9
	)


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _mark(name: String, content := "ok") -> void:
	var file := FileAccess.open(_control.path_join(name), FileAccess.WRITE)
	file.store_string(content)
	file.close()


func _wait(predicate: Callable, label: String, timeout_ms := 6500) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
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
