class_name VehicleSeats
extends Node

enum Operation { ENTER, EXIT, OFFER, CONFIRM }

const DRIVER := 0
const EMPTY := 0
const ON_FOOT := -1
const SEAT_COUNT := 4
const ENTRY_RANGE := 2.0
const STOP_SPEED := 0.2
const STOP_TIME := 0.2
const WORLD_COLLISION_MASK := 2
const EXIT_SIDE_OFFSET := 1.85
const OFFER_MSEC := 5000
const MAX_PENDING_PER_PEER := 4
const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")

@export var players: Node3D
@export var vehicle: Vehicle
@export var anchors: Array[Marker3D]
@export var message: Label

var _occupants := PackedInt32Array([0, 0, 0, 0])
var _revision := 0
var _walk_epochs: Dictionary[int, int] = {}
var _pending: Array[Vector4i] = []
var _stopped_for := 0.0
var _offer_serial := 0
var _offer_id := 0
var _offer_from := 0
var _offer_to := 0
var _offer_deadline := 0
var _incoming_offer := 0
var _notice := ""
var _notice_until := 0
var _spawn: Transform3D


func _ready() -> void:
	_spawn = vehicle.global_transform
	Network.player_connected.connect(_sync_joining_peer)


func seat_of(peer_id: int) -> int:
	return _occupants.find(peer_id) if peer_id > 0 else ON_FOOT


func occupant(seat: int) -> int:
	return _occupants[seat] if seat >= 0 and seat < SEAT_COUNT else EMPTY


func occupancy_revision() -> int:
	return _revision


func incoming_offer() -> int:
	return _incoming_offer


func is_parked() -> bool:
	return _stopped_for + 0.00001 >= STOP_TIME


func request_entry(seat: int) -> void:
	_submit(Operation.ENTER, seat)


func request_exit() -> void:
	_submit(Operation.EXIT)


func request_swap(seat: int) -> void:
	_submit(Operation.OFFER, seat, _revision)


func confirm_swap(offer_id: int) -> void:
	_submit(Operation.CONFIRM, offer_id, _revision)


func reset_session() -> void:
	_occupants.fill(EMPTY)
	_revision = 0
	_walk_epochs.clear()
	_pending.clear()
	_clear_offer()
	_incoming_offer = 0
	_notice = ""
	_notice_until = 0
	_stopped_for = 0.0
	vehicle.set_drive_command(0.0, 1.0, 0.0)
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	vehicle.global_transform = _spawn
	vehicle.reset_physics_interpolation()


func _physics_process(delta: float) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	vehicle.freeze = not multiplayer.is_server()
	if multiplayer.is_server():
		_sample_motion(delta)
		_recover_missing_avatars()
		if _offer_id != 0 and Time.get_ticks_msec() >= _offer_deadline:
			_clear_offer()
		for request in _pending:
			_handle(request)
		_pending.clear()
		_drive_from_host()
	_apply_occupants()


func _sample_motion(delta: float) -> void:
	if (
		vehicle.linear_velocity.length_squared() <= STOP_SPEED * STOP_SPEED
		and vehicle.angular_velocity.length_squared() <= STOP_SPEED * STOP_SPEED
	):
		_stopped_for = minf(_stopped_for + delta, STOP_TIME)
	else:
		_stopped_for = 0.0


func _submit(operation: int, argument: int = 0, version: int = 0) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	if multiplayer.is_server():
		_enqueue(multiplayer.get_unique_id(), operation, argument, version)
	else:
		_request.rpc_id(1, operation, argument, version)


@rpc("any_peer", "reliable")
func _request(operation: int, argument: int, version: int) -> void:
	if multiplayer.is_server():
		_enqueue(multiplayer.get_remote_sender_id(), operation, argument, version)


func _enqueue(peer_id: int, operation: int, argument: int, version: int) -> void:
	if (
		peer_id <= 0
		or operation < Operation.ENTER
		or operation > Operation.CONFIRM
		or argument < 0
		or argument > 0x7fffffff
		or version < 0
		or version > 0x7fffffff
	):
		return
	var count := 0
	for queued in _pending:
		if queued.x == peer_id:
			count += 1
	if count < MAX_PENDING_PER_PEER:
		_pending.append(Vector4i(peer_id, operation, argument, version))


func _handle(request: Vector4i) -> void:
	var peer_id := request.x
	var player := _player(peer_id)
	if not is_instance_valid(player) or player.is_queued_for_deletion():
		return
	if not is_parked():
		_notify(peer_id, "Espere o veículo parar.")
		return

	var from_seat := seat_of(peer_id)
	match request.y:
		Operation.ENTER:
			_enter(peer_id, player, from_seat, request.z)
		Operation.EXIT:
			_exit(peer_id, player, from_seat)
		Operation.OFFER:
			_offer_swap(peer_id, from_seat, request.z, request.w)
		Operation.CONFIRM:
			_confirm_swap(peer_id, request.z, request.w)


func _enter(peer_id: int, player: Character, from_seat: int, to_seat: int) -> void:
	if from_seat != ON_FOOT or to_seat < 0 or to_seat >= SEAT_COUNT:
		return
	if player.global_position.distance_squared_to(anchors[to_seat].global_position) > ENTRY_RANGE * ENTRY_RANGE:
		_notify(peer_id, "Aproxime-se do banco.")
		return
	if occupant(to_seat) != EMPTY:
		_notify(peer_id, "Banco ocupado.")
		return
	_occupants[to_seat] = peer_id
	_commit()


func _exit(peer_id: int, player: Character, seat: int) -> void:
	if seat == ON_FOOT:
		return
	var exit_point := _find_exit(player, anchors[seat])
	if not exit_point.is_finite():
		_notify(peer_id, "Os dois lados estão bloqueados.")
		return
	_occupants[seat] = EMPTY
	_walk_epochs[peer_id] = _revision + 1
	_commit(peer_id, exit_point)


func _find_exit(player: Character, anchor: Marker3D) -> Vector3:
	var capsule := player.walking_shape
	var space := vehicle.get_world_3d().direct_space_state
	var side := signf(anchor.position.x)
	for direction in [side, -side]:
		var marker := vehicle.to_global(Vector3(direction * EXIT_SIDE_OFFSET, 0.0, anchor.position.z))
		var ground_query := PhysicsRayQueryParameters3D.create(
			marker + Vector3.UP, marker - Vector3.UP * 1.45, WORLD_COLLISION_MASK
		)
		var ground := space.intersect_ray(ground_query)
		if ground.is_empty() or ground.normal.dot(Vector3.UP) < 0.7:
			continue

		var point: Vector3 = ground.position + Vector3.UP * 0.07
		var pose := Transform3D(player.global_basis, point) * capsule.transform
		var clearance := PhysicsShapeQueryParameters3D.new()
		clearance.shape = capsule.shape
		clearance.transform = pose
		clearance.collision_mask = player.walking_collision_mask
		clearance.exclude = [player.get_rid()]
		if not space.intersect_shape(clearance, 1).is_empty():
			continue
		var path := PhysicsRayQueryParameters3D.create(
			anchor.global_position + Vector3.UP * 0.8,
			pose.origin,
			clearance.collision_mask,
			[player.get_rid(), vehicle.get_rid()]
		)
		path.hit_from_inside = true
		if space.intersect_ray(path).is_empty():
			return point
	return Vector3.INF


func _offer_swap(peer_id: int, from_seat: int, to_seat: int, version: int) -> void:
	if version != _revision or _offer_id != 0 or from_seat == ON_FOOT or from_seat == to_seat:
		return
	if (from_seat != DRIVER and to_seat != DRIVER) or occupant(to_seat) == EMPTY:
		return

	_offer_serial += 1
	_offer_id = _offer_serial
	_offer_from = peer_id
	_offer_to = occupant(to_seat)
	_offer_deadline = Time.get_ticks_msec() + OFFER_MSEC
	_send_offer(_offer_to, _offer_id)
	_notify(peer_id, "Oferta enviada. Aguardando confirmação.")


func _confirm_swap(peer_id: int, offer_id: int, version: int) -> void:
	if (
		offer_id == 0
		or offer_id != _offer_id
		or peer_id != _offer_to
		or version != _revision
		or Time.get_ticks_msec() >= _offer_deadline
	):
		return
	var from_seat := seat_of(_offer_from)
	var to_seat := seat_of(_offer_to)
	_occupants[from_seat] = _offer_to
	_occupants[to_seat] = _offer_from
	_commit()


func _recover_missing_avatars() -> void:
	var changed := false
	for seat in SEAT_COUNT:
		var peer_id := occupant(seat)
		if peer_id == EMPTY:
			continue
		var player := _player(peer_id)
		if is_instance_valid(player) and not player.is_queued_for_deletion():
			continue
		_occupants[seat] = EMPTY
		changed = true
	if changed:
		_commit()


func forget_peer(peer_id: int) -> void:
	_walk_epochs.erase(peer_id)


func _commit(exiting_peer: int = EMPTY, exit_point: Vector3 = Vector3.ZERO) -> void:
	_revision += 1
	_clear_offer()
	if exiting_peer != EMPTY:
		_apply_exit(exiting_peer, exit_point)
	_apply_occupants()
	vehicle.set_drive_command(0.0, 1.0, 0.0)
	if not multiplayer.get_peers().is_empty():
		_receive_occupancy.rpc(_revision, _occupants, _walk_epochs, exiting_peer, exit_point)


func _clear_offer() -> void:
	if _offer_to != 0:
		_send_offer(_offer_to, 0)
	_offer_id = 0
	_offer_from = 0
	_offer_to = 0
	_offer_deadline = 0


func _send_offer(peer_id: int, offer_id: int) -> void:
	if peer_id == 1:
		_receive_offer(offer_id)
	elif peer_id in multiplayer.get_peers():
		_receive_offer.rpc_id(peer_id, offer_id)


@rpc("authority", "reliable")
func _receive_offer(offer_id: int) -> void:
	_incoming_offer = offer_id


func _sync_joining_peer(peer_id: int, _info: Dictionary) -> void:
	if multiplayer.is_server() and peer_id != 1:
		_receive_occupancy.rpc_id(peer_id, _revision, _occupants, _walk_epochs, EMPTY, Vector3.ZERO)


@rpc("authority", "reliable")
func _receive_occupancy(
	version: int, occupants: PackedInt32Array, epochs: Dictionary[int, int], exiting_peer: int, exit_point: Vector3
) -> void:
	if version < _revision:
		return
	_revision = version
	_occupants = occupants
	_walk_epochs = epochs
	if exiting_peer != EMPTY:
		_apply_exit(exiting_peer, exit_point)
	_apply_occupants()


func _apply_exit(peer_id: int, point: Vector3) -> void:
	var player := _player(peer_id)
	if is_instance_valid(player):
		player.leave_vehicle_at(point, _walk_epochs[peer_id])


func _apply_occupants() -> void:
	for peer_id in _walk_epochs:
		var player := _player(peer_id)
		if is_instance_valid(player):
			player.walking_epoch = _walk_epochs[peer_id]
	for seat in SEAT_COUNT:
		var player := _player(occupant(seat))
		if is_instance_valid(player):
			player.sit_in_vehicle(anchors[seat], vehicle.get_rid())


func _player(peer_id: int) -> Character:
	return players.get_node_or_null(str(peer_id)) as Character if peer_id > 0 else null


func _drive_from_host() -> void:
	if occupant(DRIVER) != 1 or get_parent().is_camera_input_blocked():
		vehicle.set_drive_command(0.0, 1.0, 0.0)
		return
	(
		vehicle
		. set_drive_command(
			Input.get_axis("move_backward", "move_forward"),
			Input.get_action_strength("jump"),
			Input.get_axis("move_left", "move_right"),
		)
	)


func _unhandled_key_input(event: InputEvent) -> void:
	if not multiplayer.has_multiplayer_peer() or get_parent().is_camera_input_blocked():
		return
	var key_event := event as InputEventKey
	if key_event == null or not key_event.pressed or key_event.echo:
		return
	var peer_id := multiplayer.get_unique_id()
	var player := _player(peer_id)
	if not is_instance_valid(player):
		return
	var seated := seat_of(peer_id) != ON_FOOT
	var key := key_event.physical_keycode
	if key >= KEY_1 and key <= KEY_4:
		if seated:
			request_swap(key - KEY_1)
		else:
			request_entry(key - KEY_1)
	elif seated and key == KEY_F:
		request_exit()
	elif seated and key == KEY_G and incoming_offer() != 0:
		confirm_swap(incoming_offer())
	else:
		return
	get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	message.hide()
	if not multiplayer.has_multiplayer_peer() or get_parent().is_camera_input_blocked():
		return
	var peer_id := multiplayer.get_unique_id()
	var player := _player(peer_id)
	if not is_instance_valid(player):
		return
	var seat := seat_of(peer_id)
	if seat == ON_FOOT and player.global_position.distance_to(vehicle.global_position) > 3.1:
		return
	if incoming_offer() != 0:
		message.text = "G: confirmar troca com o condutor"
	elif Time.get_ticks_msec() < _notice_until:
		message.text = _notice
	elif seat == ON_FOOT:
		message.text = "1: condutor    2–4: passageiros"
	elif seat == DRIVER and multiplayer.is_server():
		message.text = "W/S: acelerar/ré    A/D: virar    Espaço: frear    F: sair    2–4: propor troca"
	elif seat == DRIVER:
		message.text = "Condutor    F: sair    2–4: propor troca"
	else:
		message.text = "Passageiro %d    F: sair    1: propor troca com o condutor" % seat
	message.show()


func _notify(peer_id: int, text: String) -> void:
	if peer_id == 1:
		_receive_notice(text)
	elif peer_id in multiplayer.get_peers():
		_receive_notice.rpc_id(peer_id, text)


@rpc("authority", "reliable")
func _receive_notice(text: String) -> void:
	_notice = text
	_notice_until = Time.get_ticks_msec() + 1800
