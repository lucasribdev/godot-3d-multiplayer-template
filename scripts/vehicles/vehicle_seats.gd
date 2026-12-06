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
const DriveSync := preload("res://scripts/vehicles/vehicle_drive_sync.gd")

@export var players: Node3D
@export var vehicle: Vehicle
@export var anchors: Array[Marker3D]
@export var message: Label
@export var recovery_origin: Node3D
## Playable volume in recovery_origin's local space. Legacy scenes use their spawn-relative limits.
@export var recovery_bounds: AABB

var driver_hands_occupied: Callable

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
var _exit_reservations: Array[Vector3] = []
var _recovering := false
var _overturned_for := 0.0

@onready var _drive: DriveSync = $DriveSync


func _ready() -> void:
	_spawn = vehicle.global_transform
	_drive.setup(vehicle)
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
	_recovering = false
	_overturned_for = 0.0
	_exit_reservations.clear()
	_drive.reset_session()
	if vehicle.fuel_tank != null:
		vehicle.fuel_tank.reset_level()
	vehicle.set_drive_command(0.0, 1.0, 0.0)
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	vehicle.global_transform = _spawn
	vehicle.reset_physics_interpolation()


func _physics_process(delta: float) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	vehicle.freeze = not multiplayer.is_server()
	var input_allowed: bool = not get_parent().is_camera_input_blocked()
	if multiplayer.is_server():
		_exit_reservations.clear()
		_sample_motion(delta)
		_recover_missing_avatars()
		_recover_vehicle_if_needed(delta)
		if _offer_id != 0 and Time.get_ticks_msec() >= _offer_deadline:
			_clear_offer()
		if not _recovering:
			for request in _pending:
				_handle(request)
		_pending.clear()
		_drive.host_step(delta, input_allowed, _recovering)
	else:
		_drive.client_step(delta, input_allowed)
	_apply_occupants()


func dashboard_speed_mps() -> float:
	return _drive.dashboard_speed_mps()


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
	if to_seat == DRIVER and not _can_take_driver_seat(peer_id):
		return
	_occupants[to_seat] = peer_id
	_commit()


func _can_take_driver_seat(peer_id: int) -> bool:
	if not driver_hands_occupied.is_valid() or not driver_hands_occupied.call(peer_id):
		return true
	_notify(peer_id, "Guarde no porta-malas (H) ou solte (X) o que está na mão antes de dirigir.")
	return false


func _exit(peer_id: int, player: Character, seat: int) -> void:
	if seat == ON_FOOT:
		return
	var exit_point := _find_exit(player, anchors[seat])
	if not exit_point.is_finite():
		_notify(peer_id, "Os dois lados estão bloqueados.")
		return
	_occupants[seat] = EMPTY
	_commit({peer_id: exit_point})


func _find_exit(player: Character, anchor: Marker3D) -> Vector3:
	var side := signf(anchor.position.x)
	var space := vehicle.get_world_3d().direct_space_state
	for direction in [side, -side]:
		var marker := vehicle.to_global(Vector3(direction * EXIT_SIDE_OFFSET, 0.0, anchor.position.z))
		var point := _standing_point(marker)
		if not point.is_finite():
			continue

		var query := _capsule_query(player, point)
		if not space.intersect_shape(query, 1).is_empty():
			continue
		var end := query.transform.origin
		# Only the in-cabin portion may overlap this chassis.
		var start := _capsule_pose(player, anchor.global_position).origin
		if _conflicts_with_exit(player, start, end):
			continue
		query.transform.origin = start
		query.exclude = [player.get_rid(), vehicle.get_rid()]
		query.motion = end - start
		if not space.intersect_shape(query, 1).is_empty():
			continue
		var fractions := space.cast_motion(query)
		if fractions.size() == 2 and is_equal_approx(fractions[0], 1.0):
			_exit_reservations.append(end)
			return point
	return Vector3.INF


func _standing_point(marker: Vector3) -> Vector3:
	var ray := PhysicsRayQueryParameters3D.create(marker + Vector3.UP, marker - Vector3.UP * 1.45, WORLD_COLLISION_MASK)
	var ground := vehicle.get_world_3d().direct_space_state.intersect_ray(ray)
	if ground.is_empty() or ground.normal.dot(Vector3.UP) < 0.7:
		return Vector3.INF
	return ground.position + Vector3.UP * 0.07


func _capsule_pose(player: Character, point: Vector3) -> Transform3D:
	return Transform3D(player.global_basis, point) * player.walking_shape.transform


func _capsule_query(player: Character, point: Vector3) -> PhysicsShapeQueryParameters3D:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = player.walking_shape.shape
	query.transform = _capsule_pose(player, point)
	query.collision_mask = player.walking_collision_mask
	query.exclude = [player.get_rid()]
	return query


func _conflicts_with_exit(player: Character, start: Vector3, end: Vector3) -> bool:
	# All avatars use the same upright walking capsule. Physics may not report
	# newly reenabled bodies while handling another exit in this same tick.
	var capsule := player.walking_shape.shape as CapsuleShape3D
	var a := Vector2(start.x, start.z)
	var b := Vector2(end.x, end.z)
	for reserved in _exit_reservations:
		if reserved.y < minf(start.y, end.y) - capsule.height or reserved.y > maxf(start.y, end.y) + capsule.height:
			continue
		var p := Vector2(reserved.x, reserved.z)
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) < 2.0 * capsule.radius:
			return true
	return false


func _outside_recovery_area() -> bool:
	if not vehicle.global_transform.is_finite():
		return true
	if recovery_origin != null:
		return not recovery_bounds.has_point(recovery_origin.to_local(vehicle.global_position))
	var offset := vehicle.global_position - _spawn.origin
	return absf(offset.x) > 50.0 or absf(offset.z) > 50.0 or offset.y < -6.0 or offset.y > 25.0


func _recover_vehicle_if_needed(delta: float) -> void:
	var outside := _outside_recovery_area()
	if vehicle.global_basis.y.dot(Vector3.UP) < 0.35 and is_parked():
		_overturned_for += delta
	else:
		_overturned_for = 0.0
	if not _recovering and (outside or _overturned_for >= 2.0):
		_recovering = true
		_overturned_for = 0.0
		_stopped_for = 0.0
		_pending.clear()
		_drive.teleport(_spawn)

	if not _recovering:
		return
	var exits: Dictionary[int, Vector3] = {}
	var waiting := false
	for seat in SEAT_COUNT:
		var peer_id := occupant(seat)
		var player := _player(peer_id)
		if not is_instance_valid(player):
			continue
		var point := _safe_recovery_point(player)
		if point.is_finite():
			exits[peer_id] = point
			_occupants[seat] = EMPTY
		else:
			waiting = true
	_recovering = waiting
	if not exits.is_empty() or not waiting:
		_commit(exits)


func _safe_recovery_point(player: Character) -> Vector3:
	for index in 16:
		var angle := TAU * float(index % 8) / 8.0
		var radius := 5.0 if index < 8 else 8.0
		var marker := _spawn.origin + Vector3(cos(angle), 0.0, sin(angle)) * radius
		var point := _standing_point(marker)
		if not point.is_finite():
			continue
		var query := _capsule_query(player, point)
		var center := query.transform.origin
		if not _conflicts_with_exit(player, center, center):
			if vehicle.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty():
				_exit_reservations.append(center)
				return point
	return Vector3.INF


func _offer_swap(peer_id: int, from_seat: int, to_seat: int, version: int) -> void:
	if version != _revision or _offer_id != 0 or from_seat == ON_FOOT or from_seat == to_seat:
		return
	if (from_seat != DRIVER and to_seat != DRIVER) or occupant(to_seat) == EMPTY:
		return
	var next_driver := peer_id if to_seat == DRIVER else occupant(to_seat)
	if not _can_take_driver_seat(next_driver):
		if next_driver != peer_id:
			_notify(peer_id, "O próximo condutor precisa liberar a mão.")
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
	var next_driver := _offer_from if to_seat == DRIVER else _offer_to
	if not _can_take_driver_seat(next_driver):
		if next_driver != peer_id:
			_notify(peer_id, "O próximo condutor precisa liberar a mão.")
		_clear_offer()
		return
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


func _commit(exits: Dictionary[int, Vector3] = {}) -> void:
	_revision += 1
	_clear_offer()
	_drive.update_driver(occupant(DRIVER))
	for peer_id in exits:
		_walk_epochs[peer_id] = _revision
		_apply_exit(peer_id, exits[peer_id])
	_apply_occupants()
	if not multiplayer.get_peers().is_empty():
		_receive_occupancy.rpc(_revision, _occupants, _walk_epochs, exits, _drive.driver_generation)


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
		_drive.send_initial_pose(peer_id)
		var exits: Dictionary[int, Vector3] = {}
		_receive_occupancy.rpc_id(peer_id, _revision, _occupants, _walk_epochs, exits, _drive.driver_generation)


@rpc("authority", "reliable")
func _receive_occupancy(
	version: int,
	occupants: PackedInt32Array,
	epochs: Dictionary[int, int],
	exits: Dictionary[int, Vector3],
	driver_generation: int
) -> void:
	if version < _revision:
		return
	_revision = version
	_occupants = occupants
	_walk_epochs = epochs
	_drive.receive_driver(occupant(DRIVER), driver_generation)
	for peer_id in exits:
		_apply_exit(peer_id, exits[peer_id])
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
			player.sit_in_vehicle(anchors[seat], vehicle.get_rid(), seat == DRIVER)


func _player(peer_id: int) -> Character:
	return players.get_node_or_null(str(peer_id)) as Character if peer_id > 0 else null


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
	elif seat == DRIVER:
		message.text = "W/S: acelerar/ré    A/D: virar    Espaço: frear    F: sair    2–4: propor troca"
	else:
		message.text = "Passageiro %d    F: sair    1: propor troca com o condutor" % seat
	message.show()


func recent_notice() -> String:
	return _notice if Time.get_ticks_msec() < _notice_until else ""


func _notify(peer_id: int, text: String) -> void:
	if peer_id == 1:
		_receive_notice(text)
	elif peer_id in multiplayer.get_peers():
		_receive_notice.rpc_id(peer_id, text)


@rpc("authority", "reliable")
func _receive_notice(text: String) -> void:
	_notice = text
	_notice_until = Time.get_ticks_msec() + 1800
