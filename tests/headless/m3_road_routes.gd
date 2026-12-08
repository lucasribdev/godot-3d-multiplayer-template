extends Node

const COURSE := "res://scenes/level/first_road_trip.tscn"
const Yard := preload("res://scripts/level/road_trip_yard.gd")
const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")
const Navigation := preload("res://scripts/level/road_trip_navigation.gd")
const TIRE_ID := &"yard_wheel_01"
const TERRAIN_PREFIX := "roadtrip_station_terrain_"
const TARGET_SPEED := 5.1

var _level: Node3D
var _yard: Yard
var _seats: VehicleSeats
var _road: Node3D
var _player: Character
var _start_tick: int
var _parked_tick: int
var _station_tick: int
var _high_point: float
var _contact_grip_confirmed: bool
var _maintenance_slot := -1
var _split_tick: int
var _merge_tick: int
var _split_entry: Vector4
var _split_fuel: float
var _asphalt_climb_grip := 0.0
var _asphalt_climb_gain := 0.0
var _asphalt_climb_start := Vector3.ZERO

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var entry_scene: String = ProjectSettings.get_setting("application/run/main_scene")
	if not _check(entry_scene == COURSE, "project starts directly in RoadTrip"):
		return
	_level = load(entry_scene).instantiate()
	_level.auto_start_dedicated_on_headless = false
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	var menu: MainMenuUI = _level.main_menu
	if not _check(
		menu.is_menu_visible() and menu.host_button.is_visible_in_tree() and menu.join_button.is_visible_in_tree(),
		"RoadTrip opens directly to the Host and Join menu",
	):
		return
	for branch: String in ["Asphalt", "Dirt"]:
		for terrain_count: int in [0, 2, 4]:
			if not await _drive_route(branch, terrain_count):
				return
			if branch == "Dirt" and not await _check_dirt_extras(terrain_count):
				return
			var main_menu_button: Button = _level.pause_menu.get_node("Overlay/Panel/MarginContainer/Buttons/MainMenu")
			main_menu_button.pressed.emit()
			await _tree.process_frame
			if not _check(
				(
					_tree.current_scene == _level
					and menu.is_menu_visible()
					and not multiplayer.has_multiplayer_peer()
					and _level.players_container.get_child_count() == 0
					and not _yard.completed
					and _yard._pending_result.is_empty()
					and not _level.get_node("Navigation")._heard_repeater
					and _yard._trip_start_msec < 0
					and _yard.battery.location == Yard.Carryable.Location.GROUND
					and _yard.battery.global_position.is_equal_approx(_yard.battery.spawn_pose.origin)
				),
				"leaving clears the session and returns to the RoadTrip menu",
			):
				return
	print("PASS RoadTrip startup menu, Host, both routes and return to menu")
	_tree.quit(0)


func _check_dirt_extras(terrain_count: int) -> bool:
	if terrain_count == 2:
		return await _check_turnaround() and await _check_recovery()
	return await _compare_climb(terrain_count) and (terrain_count != 0 or await _check_surface_border())


func _start_trip() -> bool:
	_yard = _level.get_node("WheelYard")
	_seats = _yard.seats
	_road = _level.get_node("Environment/RoadTrip")
	_level.main_menu.nick_input.text = "TripTester"
	_level.main_menu.host_button.pressed.emit()
	_player = _seats.players.get_node_or_null("1")
	if not _check(
		_player != null and _seats.anchors.size() == 4 and _yard.can.global_position.z > 53.0,
		"playable local host, four seats and station resource",
	):
		return false
	if not await _parked() or not await _check_gameplay_controls():
		return false
	var wheel: Node3D = _yard._parts[TIRE_ID]
	if not _check_walls(wheel):
		return false
	_player.global_position = wheel.global_position + Vector3(-1.1, -0.36, 0)
	_level.main_menu.show_menu()
	_yard._update_interaction_hint()
	var prompt_hidden_in_menu: bool = _yard.controls_hint.is_empty()
	_level.main_menu.hide_menu()
	await _press_interaction(KEY_R, "R · Pegar roda Asfalto")
	if not _check(
		_yard._held(1) == wheel and prompt_hidden_in_menu, "R picks up the garage wheel after closing the menu"
	):
		return false
	_player.global_position = _seats.vehicle.to_global(Vector3(-1.75, -0.34, 1.12))
	await _press_interaction(KEY_R, "R · Instalar roda Asfalto")
	if not _check(_yard._installed() == wheel, "R installs the held wheel"):
		return false
	return await _board_driver()


func _check_gameplay_controls() -> bool:
	await _press_interaction(KEY_I)
	await _press_interaction(KEY_E)
	Input.action_press("attack")
	await _tree.physics_frame
	await _tree.physics_frame
	Input.action_release("attack")
	if not _check(
		(
			_player.get_inventory() == null
			and not _player.is_attacking
			and not _player.is_collecting
			and not _level.is_inventory_visible()
			and not _level.inventory_ui.visible
			and _level.get_node("ItemMultiplayerSpawner").get_spawnable_scene_count() == 0
		),
		"RoadTrip has no legacy inventory, equipment, attack or collection",
	):
		return false
	return await _check_overlay_controls()


func _check_overlay_controls() -> bool:
	await _press_interaction(KEY_T)
	var chat_blocks: bool = _level.is_chat_visible() and _level.is_camera_input_blocked()
	await _press_interaction(KEY_ESCAPE)
	var chat_closed: bool = not _level.is_camera_input_blocked()
	await _press_interaction(KEY_ESCAPE)
	var pause_blocks: bool = _level.pause_menu.is_menu_visible() and _level.is_gameplay_input_blocked()
	await _press_interaction(KEY_ESCAPE)
	var pause_closed: bool = not _level.is_camera_input_blocked()
	return _check(chat_blocks and chat_closed and pause_blocks and pause_closed, "chat and pause release control")


func _check_walls(wheel: Node3D) -> bool:
	var wheel_spawn := wheel.global_position
	var can_spawn := _yard.can.global_position
	wheel.global_position = Vector3(0.0, 0.43, -7.35)
	_player.global_position = Vector3(0.0, 0.12, -8.75)
	_yard._update_interaction_hint()
	var wheel_hidden := not _yard.controls_hint.contains("Pegar roda")
	var wheel_result := _yard.apply_action(_player, Yard.Action.PICK_UP, TIRE_ID)
	wheel.global_position = wheel_spawn
	_yard.can.global_position = Vector3(12, 0.23, 59.7)
	_player.global_position = Vector3(12, 0.12, 60.65)
	_yard._update_interaction_hint()
	var can_hidden := not _yard.controls_hint.contains("Pegar galão")
	var can_result := _yard.apply_can_action(_player, Yard.CanAction.PICK_UP)
	_yard.can.global_position = can_spawn
	return _check(
		(
			wheel_hidden
			and can_hidden
			and wheel_result == Yard.Result.OUT_OF_REACH
			and can_result == Yard.CanResult.OUT_OF_REACH
		),
		"garage and station walls block interactions inside the reach radius",
	)


func _board_driver() -> bool:
	_player.global_position = _seats.vehicle.to_global(Vector3(1.65, -0.34, 0.65))
	_seats.request_entry(VehicleSeats.DRIVER)
	for _tick in 60:
		if _seats.occupant(VehicleSeats.DRIVER) == 1:
			await _tree.physics_frame
			return _check(
				_driver_faces_forward() and _yard.controls_hint.is_empty(),
				"driver faces forward and the interaction prompt is hidden while seated",
			)
		await _tree.physics_frame
	return _check(false, "driver seat available")


func _drive_route(branch: String, terrain_count: int) -> bool:
	_start_tick = Engine.get_physics_frames()
	_station_tick = -1
	_split_tick = -1
	_merge_tick = -1
	_high_point = 0.0
	_contact_grip_confirmed = false
	_maintenance_slot = 0 if branch == "Asphalt" else 1
	if not await _start_trip() or not _check_layout():
		return false
	var car := _seats.vehicle
	var route := _waypoints(branch)
	var maintenance: Marker3D = _road.get_node("Anchors/MaintenanceParking")
	var fork: Marker3D = _road.get_node("Anchors/Fork")
	var merge: Marker3D = _road.get_node("Anchors/Merge")
	var epoch: int = _seats._drive._pose_epoch
	var index := 0
	var length := 0.0
	var previous := car.global_position
	for _tick in 3600:
		var position := car.global_position
		_measure_route(car, fork, merge)
		_observe_surface(car, branch)
		length += position.distance_to(previous)
		previous = position
		if not _yard.refueled and position.z >= 51.0:
			_station_tick = Engine.get_physics_frames()
			if not await _service_station(terrain_count):
				return false
		var offset := route[index] - position
		offset.y = 0
		var target_is_fork := route[index] == fork.global_position
		var near_maintenance := _maintenance_slot >= 0 and position.z > 141.0
		var reach := 1.55 if near_maintenance else 2.0
		if (target_is_fork and _split_tick >= 0) or (not target_is_fork and offset.length() < reach):
			if route[index] == maintenance.global_position and not await _service_maintenance():
				return false
			index += 1
			if index == route.size():
				_release_drive()
				return await _finish(branch, length, epoch)
		if not _check(
			(
				_seats._drive._pose_epoch == epoch
				and car.global_basis.y.dot(Vector3.UP) > 0.82
				and car.fuel_tank.level_liters > 0.0
				and _driver_faces_forward()
			),
			(
				"trip upright and powered on %s near %s, target %s (%.3f L)"
				% [branch, position, route[index], car.fuel_tank.level_liters]
			),
		):
			return false
		_steer_toward(car, route[index], 3.6 if near_maintenance else TARGET_SPEED)
		await _tree.physics_frame
	return _check(false, "%s stalled at waypoint %d by %s" % [branch, index, car.global_position])


func _measure_route(car: Vehicle, fork: Marker3D, merge: Marker3D) -> void:
	if _split_tick < 0 and fork.to_local(car.global_position).z >= 0.0:
		_split_tick = Engine.get_physics_frames()
		var position := fork.to_local(car.global_position)
		_split_entry = Vector4(position.x, position.z, car.rotation.y, car.linear_velocity.dot(car.global_basis.z))
		_split_fuel = car.fuel_tank.level_liters
	if _merge_tick < 0 and merge.to_local(car.global_position).z >= 0.0:
		_merge_tick = Engine.get_physics_frames()


func _observe_surface(car: Vehicle, branch: String) -> void:
	_high_point = maxf(_high_point, car.global_position.y)
	if _contact_grip_confirmed or car.global_position.z < 103.0 or car.global_position.z > 113.0:
		return
	for index in _yard._sockets.size():
		var socket := _yard._sockets[index]
		var wheel := _yard._installed(index)
		var expected := wheel.tire_grip
		if branch == "Dirt":
			var climb := _yard._climb_weight(socket.get_contact_point())
			expected = wheel.loose_grip * lerpf(1.0, Yard.CLIMB_GRIP_SCALE, climb)
		if not socket.is_in_contact() or not is_equal_approx(socket.wheel_friction_slip, expected):
			return
	_contact_grip_confirmed = true


func _service_station(terrain_count: int) -> bool:
	_release_drive()
	Input.action_press("jump")
	var parked := await _parked()
	Input.action_release("jump")
	if not parked:
		return false
	var car := _seats.vehicle
	var arrival_fuel := car.fuel_tank.level_liters
	if not _check(arrival_fuel > 0.0 and arrival_fuel < 0.19, "station reached with limited starting fuel"):
		return false
	_seats.request_exit()
	for _tick in 40:
		if not _player.is_in_vehicle:
			break
		await _tree.physics_frame
	if (
		not _check(not _player.is_in_vehicle, "exit at station")
		or not await _read_maintenance_notice()
		or not await _refuel(arrival_fuel)
		or not await _check_station_stock()
		or (_maintenance_slot >= 0 and not await _load_two_cans())
	):
		return false
	for index in terrain_count:
		var slot := index if terrain_count == 4 else index * 3
		if not await _replace_wheel(slot, index):
			return false
	var expected := ["4 Asfalto", "", "2 Todo Terreno · 2 Asfalto", "", "4 Todo Terreno"]
	if not _check(
		car.required_wheel_installed and _yard.wheel_setup_text() == expected[terrain_count],
		"station leaves a driveable %s setup" % expected[terrain_count],
	):
		return false
	print("PASS station | %.3f L before refuel | %s" % [arrival_fuel, _yard.wheel_setup_text()])
	return await _board_driver()


func _check_station_stock() -> bool:
	for index in 4:
		var spare: Yard.Wheel = _yard._parts.get(TERRAIN_PREFIX + str(index + 1))
		if not _check(
			spare != null and spare.variant_name == "Todo Terreno" and spare.location == Yard.Wheel.Location.GROUND,
			"station has each of its four distinct Todo Terreno spares on the ground",
		):
			return false
		_player.global_position = spare.global_position + Vector3(0.0, -0.36, -0.72)
		if not _check(_yard._nearest_interactable(_player) == spare, "each station spare is reachable from the aisle"):
			return false
	return true


func _read_maintenance_notice() -> bool:
	_player.global_position = _yard.maintenance_notice.global_position + Vector3(0, -1.45, -0.7)
	await _press_interaction(KEY_R, "R · Ler aviso da manutenção")
	return _check(
		"Deixe um espaço no porta-malas" in _yard.interaction_notice(),
		"the driver can inspect the maintenance clue before choosing cargo",
	)


func _load_two_cans() -> bool:
	var cans: Array[Yard.Carryable] = [_yard.can, _yard._cargo[&"roadtrip_reserve_can"]]
	for slot in 2:
		var item := cans[slot]
		_player.global_position = item.global_position + Vector3(-0.75, -0.1, 0)
		await _press_interaction(KEY_R, "R · Pegar galão")
		if not _check(_yard._cargo_in_hand(1) == item, "the selected can is carried"):
			return false
		await _approach_trunk(slot)
		await _press_interaction(KEY_H, "H · Guardar no espaço %d" % (slot + 1))
		if not _check(_yard._trunk_item(slot) == item, "both cargo spaces can already be occupied"):
			return false
	return true


func _service_maintenance() -> bool:
	_release_drive()
	Input.action_press("jump")
	var parked := await _parked()
	Input.action_release("jump")
	if not parked:
		return false
	_seats.request_exit()
	for _step in 60:
		if not _player.is_in_vehicle:
			break
		await _tree.physics_frame
	if not _check(not _player.is_in_vehicle, "the maintenance apron supports disembarking"):
		return false
	if not await _recover_loose_battery() or not await _swap_for_battery() or not await _board_driver():
		return false
	return await _reverse_from_maintenance()


func _reverse_from_maintenance() -> bool:
	var car := _seats.vehicle
	Input.action_press("move_backward", 0.78)
	for _tick in 370:
		if car.global_position.x < 0.9:
			break
		await _tree.physics_frame
	Input.action_release("move_backward")
	Input.action_press("jump")
	var parked := await _parked()
	Input.action_release("jump")
	return _check(parked and car.global_position.x < 1.2, "reverse onto the shared approach before the gate")


func _recover_loose_battery() -> bool:
	var battery := _yard.battery
	battery.global_position = Vector3(0.0, 0.56, 190.0)
	for _tick in 3:
		await _tree.physics_frame
	return _check(
		(
			battery.location == Yard.Carryable.Location.GROUND
			and battery.global_position.distance_to(battery.spawn_pose.origin) < 2.0
		),
		"the loose battery recovers to the house without being duplicated",
	)


func _swap_for_battery() -> bool:
	var battery := _yard.battery
	var slot := _maintenance_slot
	var previous := _yard._trunk_item(slot)
	var other := _yard._trunk_item(1 - slot)
	var liters := (previous as Yard.FuelCan).level_liters
	if not await _pick_maintenance_item(battery, "R · Pegar bateria"):
		return false
	await _approach_trunk(slot)
	await _press_interaction(KEY_H, "Porta-malas cheio")
	if not _check(
		_yard._holds_battery(1) and _yard._trunk_item(slot) == previous and _yard._trunk_item(1 - slot) == other,
		"a full trunk leaves the battery in the hand and both cans in place",
	):
		return false
	if not await _drop_maintenance_item(battery, Vector3(10.1, 0.12, 146.4)):
		return false
	await _approach_trunk(slot)
	await _press_interaction(KEY_H, "H · Retirar do espaço %d" % (slot + 1))
	if not await _drop_maintenance_item(previous, Vector3(13.8, 0.12, 148.1)):
		return false
	if not await _pick_maintenance_item(battery, "R · Pegar bateria"):
		return false
	await _approach_trunk(slot)
	await _press_interaction(KEY_H, "H · Guardar no espaço %d" % (slot + 1))
	return await _verify_maintenance_cargo(previous as Yard.FuelCan, other, slot, liters)


func _verify_maintenance_cargo(can_left: Yard.FuelCan, other: Yard.Carryable, slot: int, liters: float) -> bool:
	if not await _pick_maintenance_item(can_left, "R · Pegar galão"):
		return false
	if not _check(is_equal_approx(can_left.level_liters, liters), "the unloaded can is recovered with the same volume"):
		return false
	if not await _drop_maintenance_item(can_left, Vector3(13.8, 0.12, 148.1)):
		return false
	if _check(
		_yard._trunk_item(slot) == _yard.battery and _yard._trunk_item(1 - slot) == other,
		"battery stored in the freed slot without moving the other can",
	):
		print(
			"PASS maintenance | full-trunk refusal, safe drops, can recovered, departure with battery in slot ",
			slot + 1
		)
		return true
	return false


func _approach_trunk(slot: int) -> void:
	var side := 0.72 if slot == 0 else -0.72
	_player.global_position = _seats.vehicle.to_global(Vector3(side, -0.33, -2.34))
	await _tree.physics_frame


func _pick_maintenance_item(item: Yard.Carryable, hint: String) -> bool:
	_player.global_position = item.global_position + Vector3(-0.75, -0.12, -0.26)
	await _press_interaction(KEY_R, hint)
	return _check(_yard._cargo_in_hand(1) == item, "carried the same object by ID " + item.piece_id)


func _drop_maintenance_item(item: Yard.Carryable, point: Vector3) -> bool:
	_player.global_position = point
	await _press_interaction(KEY_X)
	return _check(
		(
			item.location == Yard.Carryable.Location.GROUND
			and item.collision_layer == 4
			and item.global_position.distance_to(point) < 1.6
		),
		"the same cargo can be left on solid ground near the house",
	)


func _refuel(arrival_fuel: float) -> bool:
	_player.global_position = _yard.can.global_position + Vector3(-0.8, 0.0, 0)
	await _press_interaction(KEY_R, "R · Pegar galão")
	if not _check(_yard.can.holder_peer == 1, "R picks up the station can"):
		return false
	_player.global_position = _yard.filler.global_position + Vector3(-0.9, -0.30, 0)
	await _press_interaction(KEY_R, "R · Abastecer")
	if not _check(_yard.refueled and _seats.vehicle.fuel_tank.level_liters > arrival_fuel, "R refuels with the can"):
		return false
	await _press_interaction(KEY_X, "X · Soltar galão")
	return _check(_yard.can.location == Yard.Carryable.Location.GROUND, "X puts down the can")


func _replace_wheel(slot: int, index: int) -> bool:
	var socket := _yard._sockets[slot]
	var side := -1.0 if slot % 2 == 0 else 1.0
	var interaction_point := socket.global_position + _seats.vehicle.global_basis.x * side * 0.9 - Vector3.UP * 0.22
	var old_wheel := _yard._installed(slot)
	_player.global_position = interaction_point
	await _press_interaction(KEY_R, "R · Remover roda Asfalto")
	if not _check(_yard._held(1) == old_wheel, "R removes the Asfalto from the selected slot"):
		return false

	var drop_area: Marker3D = _road.get_node("Station/RemovedWheelArea")
	var drop_point := drop_area.global_position + Vector3((float(index) - 1.5) * 1.1, 0.07, 0.0)
	_player.global_position = drop_point + _player._body.global_basis.z * Yard.DROP_OFFSET
	await _press_interaction(KEY_X, "X · Soltar roda")
	if not _check(
		(
			old_wheel.location == Yard.Wheel.Location.GROUND
			and old_wheel.global_position.distance_to(drop_point) < 0.9
			and _yard._in_reach(_player, old_wheel.global_position)
		),
		"X leaves the removed wheel reachable in the marked return area",
	):
		return false

	var spare: Yard.Wheel = _yard._parts[TERRAIN_PREFIX + str(index + 1)]
	_player.global_position = spare.global_position + Vector3(0.0, -0.36, -0.72)
	await _press_interaction(KEY_R, "R · Pegar roda Todo Terreno")
	if not _check(_yard._held(1) == spare, "R picks up the selected station spare"):
		return false
	_player.global_position = interaction_point
	await _press_interaction(KEY_R, "R · Instalar roda Todo Terreno")
	return _check(
		_yard._installed(slot) == spare and is_equal_approx(socket.wheel_friction_slip, spare.tire_grip),
		"R installs the same Todo Terreno wheel and applies its grip",
	)


func _press_interaction(key: Key, expected_hint := "") -> void:
	if not expected_hint.is_empty():
		for _frame in 3:
			await _tree.process_frame
		if not _check(
			(
				_level.get_node("Navigation/HUD/Context/Text/Action").is_visible_in_tree()
				and _level.get_node("Navigation/HUD/Context/Text/Action").text.contains(expected_hint)
			),
			"on-screen prompt: " + expected_hint,
		):
			return
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()
	await _tree.physics_frame
	await _tree.physics_frame


func _driver_faces_forward() -> bool:
	return _player._body.global_basis.z.dot(_seats.vehicle.global_basis.z) > 0.9


func _steer_toward(car: Vehicle, target: Vector3, speed_target := TARGET_SPEED) -> void:
	var local := car.to_local(Vector3(target.x, car.global_position.y, target.z))
	var steer := clampf(-atan2(local.x, local.z) * 2.8, -1.0, 1.0)
	var speed := car.linear_velocity.dot(car.global_basis.z)
	Input.action_press("move_forward", clampf((speed_target - speed) * 0.8, 0.0, 1.0))
	Input.action_press("move_left", maxf(-steer, 0.0))
	Input.action_press("move_right", maxf(steer, 0.0))


func _release_drive() -> void:
	for action in ["move_forward", "move_left", "move_right"]:
		Input.action_release(action)


func _finish(branch: String, length: float, epoch: int) -> bool:
	Input.action_press("jump")
	if not await _parked():
		Input.action_release("jump")
		return false
	Input.action_release("jump")
	var car := _seats.vehicle
	await _tree.physics_frame
	_parked_tick = Engine.get_physics_frames()
	var parking_valid := _yard._ready_at_finish() and not _yard.completed
	if not _check(parking_valid and _seats._drive._pose_epoch == epoch, "parking does not complete the trip"):
		return false
	if (
		_maintenance_slot >= 0
		and not _check(
			_yard._trunk_item(_maintenance_slot) == _yard.battery,
			"the same battery reached the repeater area in its cargo slot",
		)
	):
		return false
	if not await _activate_on_foot() or not _check_result():
		return false
	if not _check(
		_contact_grip_confirmed and (_high_point > 3.1 if branch == "Dirt" else _high_point < 1.0),
		"all four contacts applied the expected grip on %s (chassis reached %.2f m)" % [branch, _high_point],
	):
		return false
	_print_route_measurement(branch)
	print(
		(
			"PASS %s | %.1f m driven | finish %s | %.3f L | solo driver installed the battery and received the transmission"
			% [branch, length, car.global_position, _yard._result.fuel_liters]
		)
	)
	return true


func _activate_on_foot() -> bool:
	if not _check(_yard._check_repeater(_player) == Yard.Result.REPEATER_ON_FOOT, "seated driver cannot activate"):
		return false
	_seats.request_exit()
	for _step in 60:
		if not _player.is_in_vehicle:
			break
		await _tree.physics_frame
	if not _check(
		not _player.is_in_vehicle and _yard._check_repeater(_player) == Yard.Result.REPEATER_REACH,
		"solo driver can exit, and the panel cannot be activated from the car",
	):
		return false
	var panel := _yard.repeater_panel.global_position + Vector3(0, -0.85, -0.8)
	_player.global_position = panel
	await _press_interaction(KEY_R, "R · Ver painel do repetidor")
	if not _check(
		_yard.interaction_notice() == Yard.MESSAGES[Yard.Result.REPEATER_BATTERY] and not _yard.completed,
		"reachable panel rejects an empty hand",
	):
		return false
	await _approach_trunk(_maintenance_slot)
	await _press_interaction(KEY_H, "H · Retirar do espaço %d" % (_maintenance_slot + 1))
	if not _check(
		_yard._holds_battery(1) and _yard._check_repeater(_player) == Yard.Result.REPEATER_REACH,
		"the same battery is in hand but still out of reach",
	):
		return false
	_player.global_position = panel
	return await _check_transmission()


func _check_transmission() -> bool:
	var revision := _yard._battery_revision
	await _press_interaction(KEY_R, "R · Instalar bateria")
	var navigation: Navigation = _level.get_node("Navigation")
	for _step in 6:
		await _tree.process_frame
	if not _check(
		(
			_yard.battery_installed()
			and _yard._battery_revision == revision + 1
			and _yard.battery.holder_peer == 0
			and _yard.battery.collision_layer == 0
			and _yard.battery.global_transform.is_equal_approx(_yard.repeater_battery_mount.global_transform)
			and not _yard.completed
			and navigation._heard_repeater
			and navigation._caption.text == Navigation.REPEATER_MESSAGE
			and navigation._caption.get_parent().visible
			and navigation._radio.stream == Navigation.REPEATER_STREAM
		),
		"the unique battery occupies the mount while the caption plays and the result is pending",
	):
		return false
	var remaining := navigation._caption_remaining
	_yard._queue_request({"peer": 1, "repeater": true})
	await _press_interaction(KEY_N)
	if not _check(
		_yard._battery_revision == revision + 1 and navigation._caption_remaining < remaining and not _yard.completed,
		"duplicate installation and N cannot restart the transmission",
	):
		return false
	for _step in ceili(Navigation.REPEATER_STREAM.get_length() * Engine.physics_ticks_per_second) + 20:
		if _yard.completed and navigation._caption_remaining <= 0.0:
			break
		await _tree.physics_frame
	return _check(_yard.completed and navigation._caption_remaining <= 0.0, "result after the transmission")


func _print_route_measurement(branch: String) -> void:
	var hz := float(Engine.physics_ticks_per_second)
	var arrival := _parked_tick
	print(
		(
			(
				"SERRA %s %s | garagem-posto %.3f s | posto-bifurcação %.3f s | ramal %.3f s | "
				+ "convergência-pátio %.3f s | total %.3f s | altura %.2f m | entrada %s %.4f L"
			)
			% [
				branch,
				_yard._result.wheel,
				(_station_tick - _start_tick) / hz,
				(_split_tick - _station_tick) / hz,
				(_merge_tick - _split_tick) / hz,
				(arrival - _merge_tick) / hz,
				(arrival - _start_tick) / hz,
				_high_point,
				_split_entry,
				_split_fuel,
			]
		)
	)


func _check_result() -> bool:
	var tank := _seats.vehicle.fuel_tank
	var result := _yard._result.duplicate()
	if not _check(
		(
			result.elapsed_msec > 0
			and result.fuel_liters == tank.level_liters
			and result.wheel == _yard.wheel_setup_text()
		),
		"arrival records real time, fuel and the mounted wheel",
	):
		return false
	var formatted := _yard._format_result(true)
	tank.consume_propulsion(0.25, 1.0)
	return _check(
		_yard._result == result and _yard._format_result(true) == formatted and formatted.contains(result.wheel),
		"arrival result remains the same after fuel is consumed",
	)


func _check_turnaround() -> bool:
	if not await _board_driver():
		return false
	var car := _seats.vehicle
	car.fuel_tank.accept_fuel(car.fuel_tank.capacity_liters)
	var bay: Marker3D = _road.get_node("Anchors/DirtTurnaround")
	var approach := Vector3(-7.0, 0.62, 75.0)
	var heading := approach.direction_to(Vector3(bay.global_position.x, approach.y, bay.global_position.z))
	_seats._drive.teleport(Transform3D(Basis.looking_at(heading, Vector3.UP, true), approach))
	await _tree.physics_frame
	for _tick in 260:
		if car.global_position.distance_to(bay.global_position) < 1.8:
			break
		_steer_toward(car, bay.global_position)
		await _tree.physics_frame
	_release_drive()
	Input.action_press("jump")
	var stopped := await _parked()
	Input.action_release("jump")
	if not _check(
		stopped and car.global_position.distance_to(bay.global_position) < 2.2 and car.global_position.y < 0.8,
		"driver reached the flat retreat bay before the climb",
	):
		return false
	Input.action_press("move_backward")
	for _tick in 260:
		if car.global_position.distance_to(approach) < 2.2:
			break
		await _tree.physics_frame
	Input.action_release("move_backward")
	Input.action_press("jump")
	stopped = await _parked()
	Input.action_release("jump")
	_seats.request_exit()
	for _tick in 50:
		if not _player.is_in_vehicle:
			break
		await _tree.physics_frame
	if _check(
		stopped and not _player.is_in_vehicle and car.global_position.distance_to(approach) < 3.0,
		"driver reversed out to the dirt entrance and could exit normally",
	):
		print("PASS retreat | drive to the bay, stop and reverse to the dirt entrance")
		return true
	return false


func _compare_climb(terrain_count: int) -> bool:
	# Both runs start on the real slope, stationary, with a full tank and zero steering.
	if not await _board_driver():
		return false
	var car := _seats.vehicle
	var tank := car.fuel_tank
	tank.accept_fuel(tank.capacity_liters)
	const START := Vector3(-8.0, 2.10, 99.0)
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, START))
	Input.action_press("jump")
	for _tick in 90:
		await _tree.physics_frame
	if not _check(
		_seats.is_parked() and car.global_position.distance_to(START) < 0.8,
		"equal climb staging: %s, velocity %s" % [car.global_position, car.linear_velocity],
	):
		return false
	var start := car.global_position
	var entry_fuel := tank.level_liters
	var grip := 0.0
	for socket in _yard._sockets:
		if not _check(socket.is_in_contact(), "all four tires contact the steep mud"):
			return false
		grip += socket.wheel_friction_slip / 4.0
	Input.action_release("jump")
	Input.action_press("move_forward")
	for _tick in 150:
		await _tree.physics_frame
	Input.action_release("move_forward")
	print(
		(
			"CLIMB %s | entry %s %.3f L | full throttle 2.50 s from rest | mean grip %.3f | forward gain %.3f m"
			% [_yard.wheel_setup_text(), start, entry_fuel, grip, car.global_position.z - start.z]
		)
	)
	if terrain_count == 0:
		_asphalt_climb_grip = grip
	elif not _check(grip > _asphalt_climb_grip * 1.5, "Todo Terreno has higher measured grip under equal conditions"):
		return false
	Input.action_press("jump")
	var parked := await _parked()
	Input.action_release("jump")
	return parked


func _check_surface_border() -> bool:
	var car := _seats.vehicle
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, Vector3(-11.2, 0.56, 86.0)))
	for _tick in 35:
		await _tree.physics_frame
	var grip := PackedFloat32Array()
	var contacts := 0
	for socket: VehicleWheel3D in _yard._sockets:
		grip.append(socket.wheel_friction_slip)
		contacts += int(socket.is_in_contact())
	if _check(
		contacts == 4 and grip[0] > 2.9 and grip[2] > 2.9 and grip[1] < 1.4 and grip[3] < 1.4,
		"four tire contacts span firm ground and mud at the same time: %s" % str(grip),
	):
		print("PASS surface boundary | all four contacts | R1–R4 grip %s" % str(grip))
		return true
	return false


func _check_recovery() -> bool:
	if not await _board_driver():
		return false
	var recovery_epoch: int = _seats._drive._pose_epoch
	var wheel: Node3D = _yard._parts[TERRAIN_PREFIX + "4"]
	var apron := Vector3(0.0, 0.56, 179.0)
	wheel.global_position = apron + Vector3(1.9, -0.06, 0.0)
	_yard.can.global_position = apron + Vector3(-2.0, -0.35, 0.0)
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, apron))
	for _step in 30:
		await _tree.physics_frame
	if not _check(
		(
			_player.is_in_vehicle
			and _seats.vehicle.global_position.z > 177.0
			and wheel.global_position.z > 177.0
			and _yard.can.global_position.z > 177.0
		),
		"new apron is in bounds for the occupied wagon, wheel and can",
	):
		return false
	var outside := Vector3(0.0, 0.56, 190.0)
	wheel.global_position = outside
	_yard.can.global_position = outside
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, outside))
	for _tick in 120:
		if (
			_seats._drive._pose_epoch >= recovery_epoch + 2
			and not _player.is_in_vehicle
			and _seats.vehicle.global_position.z < 3.0
			and _player.global_position.distance_to(_seats.vehicle.global_position) < 10.0
			and _yard._in_yard(wheel.global_position)
			and _yard._in_yard(_yard.can.global_position)
			and _yard.battery_installed()
			and _yard.battery.global_transform.is_equal_approx(_yard.repeater_battery_mount.global_transform)
		):
			print("PASS recovery | vehicle, occupant, wheel and can recover; installed battery stays mounted")
			return true
		await _tree.physics_frame
	return _check(false, "vehicle, occupant and dropped resources return from outside the road bounds")


func _parked() -> bool:
	for _tick in 180:
		if _seats.is_parked():
			return true
		await _tree.physics_frame
	return _check(false, "car did not park")


func _waypoints(branch: String) -> Array[Vector3]:
	var result: Array[Vector3] = []
	for name in ["Approach", branch]:
		for point: Marker3D in _road.get_node("Routes/" + name).get_children():
			result.append(point.global_position)
	if _maintenance_slot >= 0:
		result.append(Vector3(0.4, 0.0, 147.3))
		result.append(Vector3(2.6, 0.0, 149.9))
		result.append(_road.get_node("Anchors/MaintenanceParking").global_position)
		result.append(Vector3(0.0, 0.0, 159.0))
		result.append(Vector3(0.2, 0.0, 163.4))
	else:
		for point: Marker3D in _road.get_node("Routes/Arrival").get_children():
			result.append(point.global_position)
	return result


func _check_layout() -> bool:
	var asphalt := _road.get_node("Surfaces/LongAsphalt") as CSGPolygon3D
	var dirt := _yard.loose_surface
	if not _check(
		not asphalt.get_meshes().is_empty() and asphalt.material != dirt.mud and dirt.footprint.size() >= 6,
		"distinct asphalt and dirt mesh materials",
	):
		return false
	if not _check_bridge():
		return false
	var roadbed := _road.get_node("Ground/Roadbed")
	var old_wall := _ray(Vector3(16, 6, 16), Vector3(16, -2, 16))
	var garage := _ray(Vector3(0, 6, -3), Vector3(0, 3, -3))
	var pump := _ray(Vector3(10.6, 2.6, 55.4), Vector3(10.6, 0.2, 55.4))
	var ridge := _ray(Vector3(1.9, 10, 111), Vector3(1.9, -1, 111))
	var boundary := _ray(Vector3(0, 0.5, 186), Vector3(0, 0.5, 190))
	var west := _ray(Vector3(24, 0.35, 104), Vector3(20, 0.35, 104))
	var east := _ray(Vector3(24, 0.35, 104), Vector3(28, 0.35, 104))
	if not _check(west.has("position") and east.has("position"), "asphalt narrowing has physical sides"):
		return false
	var gap: float = east.position.x - west.position.x
	var shell_width := (_seats.vehicle.get_node("ChassisShape").shape as BoxShape3D).size.x
	if not _check(is_equal_approx(gap, 4.2) and gap - shell_width > 2.0, "clear lane fits the wagon"):
		return false
	print("NARROW | 11.0 m length | %.2f m between walls | %.2f m chassis" % [gap, shell_width])
	return _check(
		(
			old_wall.get("collider") == roadbed
			and garage.get("collider") == _road.get_node("Garage/GarageRoof")
			and pump.get("collider") == _road.get_node("Station/OldPump")
			and ridge.get("collider") == dirt
			and ridge.position.y > 6.0
			and boundary.get("collider") == _road.get_node("Ground/NorthLimit")
		),
		"continuous roadbed and solid garage, pump, ridge and new north boundary",
	)


func _check_bridge() -> bool:
	var bridge := _road.get_node("Bridge") as Node3D
	var deck := _ray(bridge.to_global(Vector3(0, 2, 0)), bridge.to_global(Vector3(0, -1, 0)))
	var stream := _ray(bridge.to_global(Vector3(6, 2, 0)), bridge.to_global(Vector3(6, -1, 0)))
	var rail := _ray(bridge.to_global(Vector3(0, 0.3, 0)), bridge.to_global(Vector3(5, 0.3, 0)))
	return _check(
		(
			deck.get("collider") == bridge.get_node("Deck")
			and stream.get("collider") == bridge.get_node("Streambed")
			and stream.position.y < deck.position.y
			and rail.get("collider") == bridge.get_node("Rails")
		),
		"the shared route crosses a solid bridge over a lower streambed with colliding rails",
	)


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return _road.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 2))


func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("M3 roads: " + label)
		_tree.quit(1)
	return ok
