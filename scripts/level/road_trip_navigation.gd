extends CanvasLayer

const RADIO_MESSAGE := (
	"Se alguém estiver ouvindo, abasteçam no posto velho. Eu tô transmitindo perto da caixa-d’água azul. "
	+ "Vou repetir a mensagem quando o gerador voltar."
)

var _heard_radio := false
var _radio_delay := 0.7
var _caption_remaining := 0.0

@onready var _map: TextureRect = $HUD/Map
@onready var _controls: Label = $HUD/Controls
@onready var _caption: Label = $HUD/Caption/Line
@onready var _radio: AudioStreamPlayer = $Radio
@onready var _socket_label: Label3D = $"../Environment/Vehicle/SocketLabel"
@onready var _filler_label: Label3D = $"../Environment/Vehicle/FuelFiller/Label"


func _ready() -> void:
	_caption.text = RADIO_MESSAGE
	Network.server_disconnected.connect(_reset_navigation)


func _process(delta: float) -> void:
	var player := _local_player()
	var available := player != null
	var inside_cabin: bool = available and player.is_in_vehicle and player._spring_arm_offset.is_first_person
	_socket_label.visible = not inside_cabin
	_filler_label.visible = not inside_cabin
	var active: bool = available and not get_parent().is_camera_input_blocked()
	_controls.visible = active
	_caption_remaining = maxf(0.0, _caption_remaining - delta)
	_caption.get_parent().visible = active and _caption_remaining > 0.0
	if not active:
		_map.hide()
	if available and not _heard_radio:
		_radio_delay -= delta
		if _radio_delay <= 0.0:
			_play_radio()


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var player := _local_player()
	if player == null or get_parent().is_camera_input_blocked():
		return
	match event.physical_keycode:
		KEY_M:
			_map.visible = not _map.visible
			if _map.visible:
				var seat: int = get_parent().vehicle_seats.seat_of(multiplayer.get_unique_id())
				print("RoadTrip navigation: map_open player=%s seat=%d" % [player.nickname.text, seat + 1])
		KEY_N:
			_play_radio()
		_:
			return
	get_viewport().set_input_as_handled()


func _local_player() -> Character:
	var level := get_parent()
	if not multiplayer.multiplayer_peer is ENetMultiplayerPeer or level.main_menu.is_menu_visible():
		return null
	return level.players_container.get_node_or_null(str(multiplayer.get_unique_id())) as Character


func _play_radio() -> void:
	_heard_radio = true
	_caption_remaining = _radio.stream.get_length()
	if DisplayServer.get_name() != "headless":
		_radio.play()


func _reset_navigation() -> void:
	_heard_radio = false
	_radio_delay = 0.7
	_caption_remaining = 0.0
	_radio.stop()
	_caption.get_parent().hide()
	_map.hide()
