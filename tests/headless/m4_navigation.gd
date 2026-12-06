extends Node

const ROAD_TRIP := preload("res://scenes/level/first_road_trip.tscn")
const Yard := preload("res://scripts/level/road_trip_yard.gd")
const RADIO_TEXT := (
	"Se alguém estiver ouvindo, abasteçam no posto velho. Procurem a caixa-d’água azul e sigam até o repetidor da serra. "
	+ "Quando chegarem, liguem o rádio de lá."
)

var _player: Character
var _seats: VehicleSeats
var _navigation: CanvasLayer
var _map: TextureRect
var _yard: Yard


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var level := ROAD_TRIP.instantiate()
	level.auto_start_dedicated_on_headless = false
	get_tree().root.add_child(level)
	get_tree().current_scene = level
	_seats = level.vehicle_seats
	_navigation = level.get_node("Navigation")
	_map = _navigation.get_node("HUD/Map")
	_yard = level.get_node("WheelYard")
	if not _check(not _map.visible, "map is hidden before hosting"):
		return
	level.main_menu.nick_input.text = "NavigationTester"
	level.main_menu.host_button.pressed.emit()
	_player = level.players_container.get_node_or_null("1")
	if not _check(
		_yard._sockets.size() == 4 and _yard._installed() == null and _yard.wheel_setup_text() == "3 Asfalto",
		"RoadTrip starts with three Asfalto tires and empty R1",
	):
		return
	if not await _garage_navigation():
		return
	var tower: Node3D = level.get_node("Environment/RoadTrip/Landmarks/WaterTower/Tank")
	if not await _cabin_navigation(tower.global_position):
		return
	Network.leave_game()
	await get_tree().process_frame
	if not _check(not _map.visible and _navigation._caption_remaining == 0.0, "leaving clears local navigation state"):
		return
	level.main_menu.host_button.pressed.emit()
	await _press(KEY_M)
	if _check(
		not _yard.map_collected and _yard.workshop_map.is_visible_in_tree() and not _map.visible,
		"new session restores the paper and locks map consultation",
	):
		Network.leave_game()
		print("PASS M4 collection, new session reset, radio, and driver and passenger cabin view")
		get_tree().quit(0)


func _garage_navigation() -> bool:
	if not _check(_player != null, "playable host spawned"):
		return false
	for _tick in 65:
		await get_tree().physics_frame
	if not _check(
		(
			_navigation._heard_radio
			and _navigation._radio.stream.get_length() > 7.0
			and _navigation._caption.get_parent().visible
			and _navigation._caption.text == RADIO_TEXT
		),
		"garage radio played the approved Portuguese message with its caption",
	):
		return false
	var remaining: float = _navigation._caption_remaining
	await _press(KEY_N)
	if (
		not _check(
			_navigation._caption.text == RADIO_TEXT and _navigation._caption_remaining > remaining,
			"N restarts the same garage hint and caption",
		)
		or not await _pick_up_map()
	):
		return false
	await _press(KEY_M)
	if (
		not _check(_map.visible and _map.texture != null, "collected paper opens while walking")
		or not await _check_context()
	):
		return false
	await _press(KEY_M)
	if not _check(not _map.visible, "paper map closes with M"):
		return false
	return await _install_wheel()


func _pick_up_map() -> bool:
	await _press(KEY_M)
	if not _check(not _map.visible and _yard.workshop_map.is_visible_in_tree(), "M is locked before collection"):
		return false
	_player.global_position = _yard.workshop_map.global_position + Vector3(0, -0.85, 1.05)
	for _tick in 4:
		await get_tree().physics_frame
	var action: Label = _navigation._action
	if not _check(action.is_visible_in_tree() and "R · Pegar mapa" in action.text, "paper offers its pickup action"):
		return false
	await _press(KEY_R)
	return _check(
		_yard.map_collected and not _yard.workshop_map.is_visible_in_tree() and not _map.visible,
		"R removes the paper from the bench and unlocks M without opening the map",
	)


func _check_context() -> bool:
	var wheel: Node3D = _navigation.get_parent().get_node("WheelYard/Parts/LooseWheel")
	_player.global_position = wheel.global_position + Vector3(-1.1, -0.36, 0.0)
	await get_tree().physics_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var action: Label = _navigation._action
	if not _check(action.is_visible_in_tree() and "Pegar roda" in action.text, "wheel prompt is visible with the map"):
		return false
	if not _check_hud_rects() or not _check_on_foot_panels():
		return false
	_player.global_position = Vector3(-15, 0.1, 10)
	await get_tree().physics_frame
	await get_tree().process_frame
	await get_tree().process_frame
	return _check(not action.is_visible_in_tree(), "prompt disappears when the player leaves the target")


func _install_wheel() -> bool:
	var yard: Yard = _navigation.get_parent().get_node("WheelYard")
	var wheel: Yard.Wheel = yard.get_node("Parts/LooseWheel")
	_player.global_position = wheel.global_position + Vector3(-1.1, -0.36, 0.0)
	await _press(KEY_R)
	if not await _check_trunk_cycle(yard, wheel):
		return false
	_player.global_position = _seats.vehicle.to_global(Vector3(-1.75, -0.34, 1.12))
	await _press(KEY_R)
	return await _check_four_slots(yard)


func _check_four_slots(yard: Yard) -> bool:
	var car := _seats.vehicle
	for slot_index in yard._sockets.size():
		var wheel := yard._installed(slot_index)
		var anchor := yard._sockets[slot_index]
		var side := signf(car.to_local(anchor.global_position).x)
		_player.global_position = anchor.global_position + car.global_basis.x * side * 0.85 - Vector3.UP * 0.25
		await _press(KEY_R)
		car.set_drive_command(1.0, 0.0, 0.0)
		if not _check(
			yard._installed(slot_index) == null and yard._held(1) == wheel and car.engine_force == 0.0,
			"removing R%d holds its original wheel and cuts power" % (slot_index + 1),
		):
			return false
		await _press(KEY_R)
		car.set_drive_command(1.0, 0.0, 0.0)
		if not _check(
			yard._installed(slot_index) == wheel and car.required_wheel_installed and car.engine_force > 0.0,
			"reinstalling R%d restores power" % (slot_index + 1),
		):
			return false
	car.set_drive_command(0.0, 1.0, 0.0)
	return true


func _check_trunk_cycle(yard: Yard, wheel: Yard.Wheel) -> bool:
	_player.global_position = _seats.vehicle.to_global(Vector3(1.65, -0.34, 0.66))
	await _press(KEY_1)
	if not _check(
		_seats.occupant(0) == 0 and "antes de dirigir" in _seats.recent_notice(),
		"driver seat rejects a player carrying the wheel",
	):
		return false
	_player.global_position = _seats.vehicle.to_global(Vector3(0.3, -0.36, -2.45))
	await _press(KEY_H)
	if not _check(
		yard._trunk_wheel() == wheel and wheel.holder_peer == 0 and wheel.collision_layer == 0,
		"trunk has the original wheel in a non-colliding slot",
	):
		return false
	await _press(KEY_H)
	return _check(
		yard._trunk_wheel() == null and yard._held(1) == wheel,
		"the same wheel returns to the hand before installation",
	)


func _cabin_navigation(tower: Vector3) -> bool:
	if not await _board(0) or not _check_view(tower):
		return false
	if not await _check_driver_hud():
		return false
	var bay: Marker3D = _navigation.get_parent().get_node("Environment/RoadTrip/Anchors/StationParking")
	_seats._drive.teleport(bay.global_transform)
	for _tick in 160:
		await get_tree().physics_frame
		if _seats.is_parked():
			break
	_seats.request_exit()
	for _tick in 55:
		if not _player.is_in_vehicle:
			break
		await get_tree().physics_frame
	if not _check(not _player.is_in_vehicle, "driver can get out before switching seats: " + _seats._notice):
		return false
	await get_tree().process_frame
	if not _check_on_foot_panels():
		return false
	if not await _board(1) or not _check_view(tower):
		return false
	await _press(KEY_M)
	await _press(KEY_N)
	return (
		_check(
			_map.visible and not _navigation._instruments.visible and " L" in _navigation._vehicle.text,
			"passenger has the map and the fuel amount"
		)
		and _check_hud_rects()
	)


func _check_on_foot_panels() -> bool:
	return _check(
		(
			not _navigation.get_node("HUD/Vehicle").is_visible_in_tree()
			and not _navigation._instruments.is_visible_in_tree()
			and _navigation._objective.is_visible_in_tree()
		),
		"on foot both vehicle panels are hidden and the objective remains visible",
	)


func _check_driver_hud() -> bool:
	await _press(KEY_M)
	await _press(KEY_N)
	var panel: Control = _navigation._instruments
	var tank := _seats.vehicle.fuel_tank
	if not _check(
		(
			panel.visible
			and not _navigation.get_node("HUD/Vehicle").visible
			and panel.speed_kmh == 0
			and panel.fuel_liters == tank.level_liters
			and panel.capacity_liters == tank.capacity_liters
			and not panel.wheel_missing
		),
		"parked driver sees the real tank and the installed wheel in the instruments",
	):
		return false
	if not _check(_map.visible, "driver can consult the map alongside the instruments") or not _check_hud_rects():
		return false
	await _press(KEY_M)
	return true


func _check_hud_rects() -> bool:
	var caption := _navigation._caption.get_parent() as Control
	var action := _navigation.get_node("HUD/Context") as Control
	var instruments: Control = _navigation._instruments
	var map_rect := _map.get_global_rect()
	var caption_rect := caption.get_global_rect()
	return _check(
		(
			caption.visible
			and not map_rect.intersects(caption_rect)
			and (not action.visible or not action.get_global_rect().intersects(caption_rect))
			and (
				not instruments.visible
				or (
					not instruments.get_global_rect().intersects(map_rect)
					and not instruments.get_global_rect().intersects(caption_rect)
				)
			)
		),
		"paper map, contextual action, instruments and radio caption occupy distinct areas",
	)


func _board(seat: int) -> bool:
	var car := _seats.vehicle
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.56, 60.5)))
	for _tick in 160:
		await get_tree().physics_frame
		if _seats.is_parked():
			break
	_player.global_position = car.to_global(Vector3(1.65 if seat == 0 else -1.65, -0.34, 0.66))
	_seats.request_entry(seat)
	for _tick in 40:
		await get_tree().process_frame
		if _seats.occupant(seat) == 1:
			await get_tree().process_frame
			return true
	return _check(false, "could not enter seat %s" % seat)


func _check_view(tower: Vector3) -> bool:
	var camera := get_viewport().get_camera_3d()
	return _check(
		(
			_player._spring_arm_offset.is_first_person
			and camera != null
			and (-camera.global_basis.z).dot(_seats.vehicle.global_basis.z) > 0.95
			and camera.is_position_in_frustum(tower)
		),
		"the cabin camera faces the fork with the tower in frame",
	)


func _press(key: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()
	await get_tree().physics_frame
	await get_tree().physics_frame


func _check(ok: bool, detail: String) -> bool:
	if not ok:
		push_error("M4 navigation: " + detail)
		get_tree().quit(1)
	return ok
