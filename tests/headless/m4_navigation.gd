extends Node

const ROAD_TRIP := preload("res://scenes/level/first_road_trip.tscn")
const RADIO_TEXT := (
	"Se alguém estiver ouvindo, abasteçam no posto velho. Eu tô transmitindo perto da caixa-d’água azul. "
	+ "Vou repetir a mensagem quando o gerador voltar."
)

var _player: Character
var _seats: VehicleSeats
var _navigation: CanvasLayer
var _map: TextureRect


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
	if not _check(not _map.visible, "map is hidden before hosting"):
		return
	level.main_menu.nick_input.text = "NavigationTester"
	level.main_menu.host_button.pressed.emit()
	_player = level.players_container.get_node_or_null("1")
	if not await _garage_navigation():
		return
	var tower: Node3D = level.get_node("Environment/RoadTrip/Landmarks/WaterTower/Tank")
	if not await _cabin_navigation(tower.global_position):
		return
	Network.leave_game()
	await get_tree().process_frame
	if _check(not _map.visible and _navigation._caption_remaining == 0.0, "leaving clears local navigation state"):
		print("PASS M4 paper map, exact radio caption, driver and passenger cabin view")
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
	await _press(KEY_M)
	if not _check(_map.visible and _map.texture != null, "paper map opens while walking"):
		return false
	await _press(KEY_M)
	if not _check(not _map.visible, "paper map closes with M"):
		return false
	return await _install_wheel()


func _install_wheel() -> bool:
	var yard := _navigation.get_parent().get_node("WheelYard")
	var wheel: Node3D = yard.get_node("Parts/LooseWheel")
	_player.global_position = wheel.global_position + Vector3(-1.1, -0.36, 0.0)
	await _press(KEY_R)
	_player.global_position = _seats.vehicle.to_global(Vector3(-1.75, -0.34, 1.12))
	await _press(KEY_R)
	return _check(_seats.vehicle.required_wheel_installed, "car is ready before using the navigation camera")


func _cabin_navigation(tower: Vector3) -> bool:
	if not await _board(0) or not _check_view(tower):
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
	if not await _board(1) or not _check_view(tower):
		return false
	await _press(KEY_M)
	return _check(_map.visible, "passenger can consult the same paper map from the cabin")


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
