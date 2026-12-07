extends CanvasLayer

const Yard := preload("res://scripts/level/road_trip_yard.gd")
const Instruments := preload("res://scripts/ui/road_trip_instruments.gd")
const FuelHUD := preload("res://scripts/vehicles/fuel_yard_hud.gd")
const GARAGE_STREAM := preload("res://assets/environment/navigation/garage_radio.wav")
const REPEATER_STREAM := Yard.REPEATER_STREAM
const PASSENGER_MAP := preload("res://scenes/level/roadtrip_passenger_map.tscn")
const FRONT_PASSENGER := 1
const PAPER_DEPTH := 0.42
const RADIO_MESSAGE := (
	"Se alguém estiver ouvindo, abasteçam no posto velho. Procurem a caixa-d’água azul e sigam até o repetidor da serra. "
	+ "Quando chegarem, liguem o rádio de lá."
)
const REPEATER_MESSAGE := (
	"Se vocês chegaram ao repetidor, a transmissão ainda funciona. Mantenham a perua pronta. "
	+ "Eu volto a chamar quando o gerador firmar."
)

var _heard_radio := false
var _heard_repeater := false
var _radio_delay := 0.7
var _caption_remaining := 0.0
var _passenger_map: MeshInstance3D

@onready var _map: TextureRect = $HUD/Map
@onready var _controls: Label = $HUD/Controls
@onready var _objective: Label = $HUD/Objective/Text/Line
@onready var _objective_title: Label = $HUD/Objective/Text/Title
@onready var _instruments: Instruments = $HUD/Instruments
@onready var _passenger_panel: PanelContainer = $HUD/Vehicle
@onready var _vehicle: Label = $HUD/Vehicle/Text/Line
@onready var _vehicle_title: Label = $HUD/Vehicle/Text/Title
@onready var _action: Label = $HUD/Context/Text/Action
@onready var _notice: Label = $HUD/Context/Text/Notice
@onready var _caption: Label = $HUD/Caption/Line
@onready var _radio: AudioStreamPlayer = $Radio
@onready var _yard: Yard = $"../WheelYard"
@onready var _socket_label: Label3D = $"../Environment/Vehicle/SocketLabel"
@onready var _additional_labels: Array[Label3D] = _yard.additional_slot_labels
@onready var _filler_label: Label3D = $"../Environment/Vehicle/FuelFiller/Label"


func _ready() -> void:
	Network.server_disconnected.connect(_reset_navigation)


func _process(delta: float) -> void:
	var player := _local_player()
	var available := player != null
	var inside_cabin: bool = available and player.is_in_vehicle and player._spring_arm_offset.is_first_person
	_socket_label.visible = not inside_cabin
	for label in _additional_labels:
		label.visible = not inside_cabin
	_filler_label.visible = not inside_cabin
	var active: bool = available and not get_parent().is_camera_input_blocked()
	_update_trip_ui(player if active else null)
	_controls.visible = active
	var controls := PackedStringArray()
	if _yard.map_collected:
		controls.append("M · Fechar mapa" if _map.visible else "M · Mapa")
	if not _yard.battery_installed():
		controls.append("N · Rádio")
	_controls.text = "     ".join(controls)
	_caption_remaining = maxf(0.0, _caption_remaining - delta)
	_caption.get_parent().visible = active and _caption_remaining > 0.0
	if not active:
		_map.hide()
	_update_passenger_map(player if active else null)
	if available and _yard.fuel_state_ready():
		_update_radio(delta)


func _update_passenger_map(player: Character) -> void:
	var camera: Camera3D
	if (
		_map.visible
		and is_instance_valid(player)
		and player.is_in_vehicle
		and player._spring_arm_offset.is_first_person
		and _yard.seats.seat_of(player.get_multiplayer_authority()) == FRONT_PASSENGER
	):
		camera = get_viewport().get_camera_3d()

	# Keep the HUD map as the fallback outside the front passenger's cabin view.
	var show_paper := camera != null
	_map.self_modulate.a = 0.0 if show_paper else 1.0
	var caption_panel := _caption.get_parent() as Control
	caption_panel.anchor_left = 0.04 if show_paper else 0.31
	caption_panel.anchor_right = 0.49 if show_paper else 0.68

	if not show_paper:
		if is_instance_valid(_passenger_map):
			_passenger_map.hide()
		return

	if not is_instance_valid(_passenger_map):
		_passenger_map = PASSENGER_MAP.instantiate()
		camera.add_child(_passenger_map)
	elif _passenger_map.get_parent() != camera:
		_passenger_map.reparent(camera, false)

	# Fit the sheet in the lower part of the windshield at different aspect ratios.
	var screen := get_viewport().get_visible_rect().size
	var center := screen * Vector2(0.75, 0.707)
	var aspect := _map.texture.get_size().aspect()
	var half_width := minf(screen.x * 0.205, screen.y * 0.177 * aspect)
	var center_local := camera.to_local(camera.project_position(center, PAPER_DEPTH))
	var edge_local := camera.to_local(camera.project_position(center + Vector2(half_width, 0), PAPER_DEPTH))
	_passenger_map.position = center_local
	_passenger_map.scale = Vector3.ONE * (2.0 * (edge_local.x - center_local.x))
	_passenger_map.show()


func _update_radio(delta: float) -> void:
	if _yard.battery_installed():
		if not _heard_repeater:
			_heard_repeater = true
			_play_radio(REPEATER_STREAM, REPEATER_MESSAGE)
	elif not _heard_radio:
		_radio_delay -= delta
		if _radio_delay <= 0.0:
			_play_garage_radio()


func _update_trip_ui(player: Character) -> void:
	var active := player != null and _yard.fuel_state_ready()
	$HUD/Objective.visible = active
	var seats := _yard.seats
	var peer := player.get_multiplayer_authority() if active else 0
	var seat := seats.seat_of(peer) if active else VehicleSeats.ON_FOOT
	var show_result := _yard.completed and _heard_repeater and _caption_remaining <= 0.0
	var in_cabin := active and not show_result and seat != VehicleSeats.ON_FOOT
	var driver := in_cabin and seat == VehicleSeats.DRIVER
	_passenger_panel.visible = in_cabin and not driver
	_instruments.visible = driver
	if not active:
		$HUD/Context.hide()
		return
	_objective_title.text = "CHEGADA" if _yard.battery_installed() or _yard.waiting_for_group else "OBJETIVO"
	_objective.text = _yard.objective_text(seat != VehicleSeats.ON_FOOT, show_result)
	if driver:
		var car := seats.vehicle
		var tank := car.fuel_tank
		_instruments.update_readings(
			seats.dashboard_speed_mps(), tank.level_liters, tank.capacity_liters, not car.required_wheel_installed
		)
	elif in_cabin:
		_update_passenger_status(seat, peer)
	if show_result:
		$HUD/Context.hide()
		return
	_action.text = _yard.controls_hint if not _yard.controls_hint.is_empty() else _seat_actions(player, seat)
	_notice.text = seats.recent_notice() if seat != VehicleSeats.ON_FOOT else _yard.interaction_notice()
	if _notice.text.is_empty() and seat == VehicleSeats.ON_FOOT:
		_notice.text = seats.recent_notice()
	_action.visible = not _action.text.is_empty()
	_notice.visible = not _notice.text.is_empty()
	$HUD/Context.visible = _action.visible or _notice.visible


func _update_passenger_status(seat: int, peer: int) -> void:
	var tank := _yard.seats.vehicle.fuel_tank
	_vehicle_title.text = "PASSAGEIRO · BANCO %d" % (seat + 1)
	var wheels := _yard.wheel_setup_text()
	_vehicle.text = (
		"Combustível  %s / %s L\nRodas  %s"
		% [FuelHUD.format_liters(tank.level_liters), FuelHUD.format_liters(tank.capacity_liters), wheels]
	)
	if not _yard.seats.vehicle.required_wheel_installed:
		_vehicle.text += "\nRoda faltando"
	var held_can := _yard._held_can(peer)
	if held_can != null:
		_vehicle.text += "\n%s na mão  %s L" % [held_can.cargo_name, FuelHUD.format_liters(held_can.level_liters)]


func _seat_actions(player: Character, seat: int) -> String:
	var seats := _yard.seats
	var parked := seats.is_parked()
	if seat == VehicleSeats.ON_FOOT:
		var free_nearby := PackedStringArray()
		for index in seats.anchors.size():
			if parked and seats.occupant(index) == 0:
				if player.global_position.distance_to(seats.anchors[index].global_position) <= VehicleSeats.ENTRY_RANGE:
					free_nearby.append(str(index + 1))
		return "%s · Embarcar" % " / ".join(free_nearby) if not free_nearby.is_empty() else ""
	var actions := PackedStringArray()
	if seat == VehicleSeats.DRIVER and seats.vehicle.required_wheel_installed:
		if seats.vehicle.fuel_tank.level_liters > 0.0:
			actions.append("W/S · Acelerar e dar ré")
		actions.append("A/D · Virar   Espaço · Frear")
	if parked:
		actions.append("F · Desembarcar")
		if seats.incoming_offer() != 0:
			actions.append("G · Confirmar troca")
		elif seat != VehicleSeats.DRIVER and seats.occupant(VehicleSeats.DRIVER) != 0:
			actions.append("1 · Propor troca com o condutor")
		elif seat == VehicleSeats.DRIVER:
			var occupied := PackedStringArray()
			for index in range(1, seats.anchors.size()):
				if seats.occupant(index) != 0:
					occupied.append(str(index + 1))
			if not occupied.is_empty():
				actions.append("%s · Propor troca" % " / ".join(occupied))
	return "\n".join(actions)


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var player := _local_player()
	if player == null or get_parent().is_camera_input_blocked():
		return
	match event.physical_keycode:
		KEY_M:
			if not _yard.map_collected:
				return
			_map.visible = not _map.visible
			if _map.visible:
				var seat: int = get_parent().vehicle_seats.seat_of(multiplayer.get_unique_id())
				print("RoadTrip navigation: map_open player=%s seat=%d" % [player.nickname.text, seat + 1])
		KEY_N:
			if _yard.battery_installed():
				return
			_play_garage_radio()
		_:
			return
	get_viewport().set_input_as_handled()


func _local_player() -> Character:
	var level := get_parent()
	if not multiplayer.multiplayer_peer is ENetMultiplayerPeer or level.main_menu.is_menu_visible():
		return null
	return level.players_container.get_node_or_null(str(multiplayer.get_unique_id())) as Character


func _play_garage_radio() -> void:
	_heard_radio = true
	_play_radio(GARAGE_STREAM, RADIO_MESSAGE)


func _play_radio(stream: AudioStream, caption: String) -> void:
	_radio.stream = stream
	_caption.text = caption
	_caption_remaining = stream.get_length()
	if DisplayServer.get_name() != "headless":
		_radio.play()


func _reset_navigation() -> void:
	_heard_radio = false
	_heard_repeater = false
	_radio_delay = 0.7
	_caption_remaining = 0.0
	_radio.stop()
	_caption.get_parent().hide()
	_map.hide()
	_update_passenger_map(null)
