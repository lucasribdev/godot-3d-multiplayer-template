extends Node3D

enum Action { PICK_UP, DROP, INSTALL, REMOVE }
enum Result {
	OK,
	HOST_ONLY,
	ON_FOOT,
	MOVING,
	UNKNOWN_PART,
	OUT_OF_REACH,
	WRONG_STATE,
	HAND_FULL,
	WRONG_FIT,
	OCCUPIED,
	NO_DROP,
	STALE,
	TRUNK_ON_FOOT,
	TRUNK_REACH,
	TRUNK_FULL,
	TRUNK_EMPTY,
	TRUNK_CHANGED,
	TRUNK_STORED,
	TRUNK_TAKEN,
	MAP_COLLECTED,
	REPEATER_REACH,
	REPEATER_ON_FOOT,
	REPEATER_PREPARATION,
	REPEATER_PARKING,
	REPEATER_GROUP,
	REPEATER_COMPLETE,
	BATTERY_TAKEN,
	BATTERY_DROPPED,
	REPEATER_BATTERY,
	REPEATER_INSTALLED,
}

const Carryable := preload("res://scripts/vehicles/yard_carryable.gd")
const Wheel := preload("res://scripts/vehicles/modular_wheel.gd")
const REACH := 2.0
const SLOT_FIT := &"m0_wheel"
const WORLD_LAYER := 2
const DROP_OFFSET := 1.25
const MAX_REQUESTS_PER_PEER := 4
const MESSAGES := {
	Result.OK: "Ação concluída.",
	Result.HOST_ONLY: "Aguardando confirmação do host.",
	Result.ON_FOOT: "Desembarque para manusear o item.",
	Result.MOVING: "Espere o carro parar.",
	Result.UNKNOWN_PART: "Nenhuma roda disponível.",
	Result.OUT_OF_REACH: "Aproxime-se do objeto ou do encaixe.",
	Result.WRONG_STATE: "A roda não está no local exigido pela ação.",
	Result.HAND_FULL: "Solte o que está na mão.",
	Result.WRONG_FIT: "A peça é incompatível com o encaixe R1.",
	Result.OCCUPIED: "O encaixe R1 já está ocupado.",
	Result.NO_DROP: "Não há espaço livre para soltar a roda.",
	Result.STALE: "A roda mudou de lugar. Tente novamente.",
	Result.TRUNK_ON_FOOT: "Desembarque para acessar o porta-malas.",
	Result.TRUNK_REACH: "Aproxime-se da traseira para acessar o porta-malas.",
	Result.TRUNK_FULL: "O espaço do porta-malas está ocupado. O item ficou na mão.",
	Result.TRUNK_EMPTY: "Não há objeto para retirar do porta-malas.",
	Result.TRUNK_CHANGED: "O porta-malas mudou. Tente novamente.",
	Result.TRUNK_STORED: "Objeto guardado no porta-malas.",
	Result.TRUNK_TAKEN: "Objeto retirado do porta-malas.",
	Result.MAP_COLLECTED: "Mapa disponível para o grupo. Consulte com M.",
	Result.REPEATER_REACH: "Aproxime-se do painel do repetidor.",
	Result.REPEATER_ON_FOOT: "Desembarque para acionar o repetidor.",
	Result.REPEATER_PREPARATION: "Abasteça a perua e monte as quatro rodas antes de acionar o repetidor.",
	Result.REPEATER_PARKING: "Pare a perua no pátio depois do pórtico.",
	Result.REPEATER_GROUP: "Aguarde o grupo no pátio para acionar o repetidor.",
	Result.REPEATER_COMPLETE: "A bateria já foi instalada no repetidor.",
	Result.REPEATER_BATTERY: "Leve a bateria reserva na mão até o painel.",
	Result.REPEATER_INSTALLED: "Bateria conectada ao repetidor.",
	Result.BATTERY_TAKEN: "Bateria na mão.",
	Result.BATTERY_DROPPED: "Bateria deixada no chão.",
}

@export var seats: VehicleSeats
@export var socket: VehicleWheel3D
@export var additional_sockets: Array[VehicleWheel3D] = []
@export var slot_label: Label3D
@export var controls_hint := "R: pegar / instalar / remover    X: soltar"

var _parts: Dictionary[StringName, Wheel] = {}
var _pending_keys: Array[Key] = []
var _pending_actions: Array[Dictionary] = []
var _version := 0
var _has_snapshot := false
var _part_versions: Dictionary[StringName, int] = {}
var _drop_reservations: Dictionary[Carryable, Vector3] = {}
var _notice := ""
var _notice_until := 0
var _sockets: Array[VehicleWheel3D] = []
var _default_grips: Array[float] = []

@onready var _rack: Node3D = $Parts
@onready var _hud: Label = $WheelHUD/Status


func _ready() -> void:
	_sockets = [socket]
	_sockets.append_array(additional_sockets)
	for anchor in _sockets:
		_default_grips.append(anchor.wheel_friction_slip)
		anchor.get_node("Tire").hide()
	for child in _rack.get_children():
		if child is Wheel:
			_register(child)
	_mount_starting_wheels()
	_refresh_socket()
	Network.server_disconnected.connect(_reset_parts)
	Network.player_connected.connect(_send_joining_state)


## The local input and the network request share this host-side transition on a physics tick.
func apply_action(actor: Character, action: Action, piece_id: StringName, slot_index := 0) -> Result:
	var allowed := _check_actor(actor)
	if allowed != Result.OK:
		return allowed
	if not seats.is_parked():
		return Result.MOVING
	var piece: Wheel = _parts.get(piece_id)
	if not is_instance_valid(piece):
		return Result.UNKNOWN_PART
	return _transition(actor, action, piece, slot_index)


func _check_actor(actor: Character) -> Result:
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return Result.HOST_ONLY
	if (
		not is_instance_valid(actor)
		or actor.is_queued_for_deletion()
		or actor.get_parent() != seats.players
		or actor.is_in_vehicle
	):
		return Result.ON_FOOT
	return Result.OK


func _transition(actor: Character, action: Action, piece: Wheel, slot_index: int) -> Result:
	var peer := actor.get_multiplayer_authority()
	var result := _check_action(actor, peer, action, piece, slot_index)
	if result != Result.OK:
		return result
	match action:
		Action.PICK_UP, Action.REMOVE:
			_drop_reservations.erase(piece)
			piece.place(Wheel.Location.HAND, _grip_pose(actor), peer)
		Action.INSTALL:
			piece.mount(slot_index, _sockets[slot_index].global_transform)
		Action.DROP:
			var pose := _drop_pose(actor, piece)
			if not pose.origin.is_finite():
				return Result.NO_DROP
			_place_on_ground(piece, pose)
	_publish_change(piece)
	return Result.OK


func _check_action(actor: Character, peer: int, action: Action, piece: Wheel, slot_index: int) -> Result:
	match action:
		Action.PICK_UP:
			return _check_pickup(actor, peer, piece)
		Action.DROP:
			return Result.OK if _held(peer) == piece else Result.WRONG_STATE
		Action.INSTALL, Action.REMOVE:
			if (
				slot_index < 0
				or slot_index >= _sockets.size()
				or not _in_reach(actor, _sockets[slot_index].global_position)
			):
				return Result.OUT_OF_REACH
			return _check_socket(peer, action, piece, slot_index)
	return Result.WRONG_STATE


func _check_pickup(actor: Character, peer: int, piece: Carryable) -> Result:
	if piece.location != Wheel.Location.GROUND:
		return Result.WRONG_STATE
	if _hand_full(peer):
		return Result.HAND_FULL
	return Result.OK if _in_reach(actor, piece.global_position) else Result.OUT_OF_REACH


func _check_socket(peer: int, action: Action, piece: Wheel, slot_index: int) -> Result:
	if action == Action.INSTALL:
		if _held(peer) != piece:
			return Result.WRONG_STATE
		if piece.fit != SLOT_FIT:
			return Result.WRONG_FIT
		return Result.OK if _installed(slot_index) == null else Result.OCCUPIED
	if piece.location != Wheel.Location.INSTALLED or piece.installed_slot != slot_index:
		return Result.WRONG_STATE
	return Result.HAND_FULL if _hand_full(peer) else Result.OK


func _register(piece: Wheel) -> bool:
	if _parts.get(piece.piece_id) == piece:
		return true
	if piece.piece_id.is_empty() or _parts.has(piece.piece_id):
		push_warning("Roda ignorada em %s: ID vazio ou duplicado (%s)." % [piece.get_path(), piece.piece_id])
		piece.hide()
		piece.collision_layer = 0
		piece.collision_mask = 0
		piece.queue_free()
		return false
	_parts[piece.piece_id] = piece
	_part_versions[piece.piece_id] = 0
	return true


func _hand_full(peer: int) -> bool:
	return _held(peer) != null


func _held(peer: int) -> Wheel:
	for piece: Wheel in _parts.values():
		if piece.location == Wheel.Location.HAND and piece.holder_peer == peer:
			return piece
	return null


func _installed(slot_index := 0) -> Wheel:
	for piece: Wheel in _parts.values():
		if piece.location == Wheel.Location.INSTALLED and piece.installed_slot == slot_index:
			return piece
	return null


func _in_reach(actor: Character, point: Vector3) -> bool:
	return actor.global_position.distance_squared_to(point) <= REACH * REACH


func _grip_pose(actor: Character) -> Transform3D:
	# Keep the tire upright and follow the animated right hand.
	return Transform3D(actor._body.global_basis.orthonormalized(), actor.part_grip.global_position)


func _drop_pose(actor: Character, piece: Carryable) -> Transform3D:
	var facing := actor._body.global_basis.orthonormalized()
	for direction: Vector3 in [-facing.z, facing.x, -facing.x, facing.z]:
		var target := actor.global_position + direction * DROP_OFFSET
		var pose := _ground_pose(piece, target, facing, actor.walking_collision_mask)
		if pose.origin.is_finite():
			return pose
	return Transform3D(Basis.IDENTITY, Vector3.INF)


func _ground_pose(piece: Carryable, target: Vector3, orientation: Basis, mask := 7) -> Transform3D:
	var space := get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(target + Vector3.UP, target - Vector3.UP * 1.25, WORLD_LAYER)
	var floor_hit := space.intersect_ray(ray)
	var invalid := Transform3D(Basis.IDENTITY, Vector3.INF)
	if floor_hit.is_empty() or floor_hit.normal.dot(Vector3.UP) < 0.7:
		return invalid
	var point: Vector3 = floor_hit.position + Vector3.UP * (piece.ground_extents().y + 0.04)
	if _reserved(piece, point):
		return invalid
	var pose := Transform3D(orientation, point)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = piece.carry_shape.shape
	query.transform = pose * piece.carry_shape.transform
	query.collision_mask = mask
	query.exclude = [piece.get_rid()]
	return pose if space.intersect_shape(query, 1).is_empty() else invalid


func _reserved(piece: Carryable, point: Vector3) -> bool:
	# Physics may still see the old layers and poses of pieces placed this tick.
	var extents := piece.ground_extents()
	for other in _drop_reservations:
		if other == piece:
			continue
		var other_extents := other.ground_extents()
		var offset := point - _drop_reservations[other]
		if (
			absf(offset.y) < extents.y + other_extents.y
			and Vector2(offset.x, offset.z).length() < extents.x + other_extents.x
		):
			return true
	return false


func _place_on_ground(piece: Carryable, pose: Transform3D) -> void:
	_drop_reservations[piece] = pose.origin
	piece.place(Carryable.Location.GROUND, pose)


func _recover_holders() -> void:
	for piece: Wheel in _parts.values():
		if piece.location != Wheel.Location.HAND:
			continue
		var holder := _actor(piece.holder_peer)
		if is_instance_valid(holder) and not holder.is_queued_for_deletion():
			continue
		var pose := _safe_spawn(piece)
		if pose.origin.is_finite():
			_place_on_ground(piece, pose)
			_publish_change(piece)


func _safe_spawn(piece: Carryable) -> Transform3D:
	var spawn := piece.spawn_pose
	var pose := _ground_pose(piece, spawn.origin, spawn.basis)
	if pose.origin.is_finite():
		return pose
	for ring in range(1, 5):
		for index in 8:
			var angle := TAU * index / 8.0
			var offset := Vector3(cos(angle), 0.0, sin(angle)) * ring * DROP_OFFSET
			pose = _ground_pose(piece, spawn.origin + offset, spawn.basis)
			if pose.origin.is_finite():
				return pose
	return pose


func _refresh_socket() -> void:
	var complete := true
	for slot_index in _sockets.size():
		var mounted := _installed(slot_index)
		_sockets[slot_index].wheel_friction_slip = mounted.tire_grip if mounted != null else _default_grips[slot_index]
		complete = complete and mounted != null
	seats.vehicle.required_wheel_installed = complete
	var primary := _installed()
	slot_label.text = "R1 · %s" % (primary.variant_name if primary != null else "roda compatível")


func _mount_starting_wheels() -> void:
	for piece: Wheel in _parts.values():
		var slot_index := piece.initial_slot
		if slot_index >= 0 and slot_index < _sockets.size() and _installed(slot_index) == null:
			piece.mount(slot_index, _sockets[slot_index].global_transform)


func _reset_parts() -> void:
	for piece: Wheel in _parts.values():
		piece.reset_to_spawn()
	_mount_starting_wheels()
	_pending_keys.clear()
	_pending_actions.clear()
	_drop_reservations.clear()
	_version = 0
	_has_snapshot = false
	for id in _parts:
		_part_versions[id] = 0
	_notice = ""
	_notice_until = 0
	_refresh_socket()


func _actor(peer: int) -> Character:
	return seats.players.get_node_or_null(str(peer)) as Character


func _accepts_key(key: Key) -> bool:
	return key == KEY_R or key == KEY_X


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or not _accepts_key(key.physical_keycode):
		return
	if not multiplayer.has_multiplayer_peer():
		return
	if _actor(multiplayer.get_unique_id()) == null or get_parent().is_camera_input_blocked():
		return
	if _pending_keys.size() < 2:
		_pending_keys.append(key.physical_keycode)
	get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	if multiplayer.is_server():
		_drop_reservations.clear()
		_recover_holders()
	if not _pending_keys.is_empty():
		var actor := _actor(multiplayer.get_unique_id())
		if actor != null and not get_parent().is_camera_input_blocked():
			for key in _pending_keys:
				_perform_key(actor, key)
		_pending_keys.clear()

	if multiplayer.is_server():
		for request in _pending_actions:
			_handle_request(request)
		_pending_actions.clear()


func _perform_key(actor: Character, key: Key) -> void:
	var held := _held(actor.get_multiplayer_authority())
	var mounted := _installed()
	var part: Wheel
	var action: Action
	if key == KEY_X:
		part = held
		action = Action.DROP
	elif held != null:
		part = held
		action = Action.INSTALL
	elif mounted != null and _in_reach(actor, socket.global_position):
		part = mounted
		action = Action.REMOVE
	else:
		part = _nearest_ground(actor.global_position)
		action = Action.PICK_UP
	var piece_id := part.piece_id if part != null else &""
	if part == null:
		_receive_result(Result.UNKNOWN_PART)
		return
	_submit_action(action, piece_id)


func _submit_action(action: Action, id: StringName, slot_index := 0) -> void:
	var expected: int = _part_versions.get(id, 0)
	if multiplayer.is_server():
		_enqueue(multiplayer.get_unique_id(), action, id, expected, slot_index)
	elif _has_snapshot:
		_request_action.rpc_id(1, action, id, expected, slot_index)
	else:
		_receive_result(Result.HOST_ONLY)


@rpc("any_peer", "reliable")
func _request_action(action: int, id: StringName, expected: int, slot_index: int) -> void:
	if multiplayer.is_server():
		_enqueue(multiplayer.get_remote_sender_id(), action, id, expected, slot_index)


func _enqueue(peer: int, action: int, id: StringName, expected: int, slot_index := 0) -> void:
	if peer <= 0 or not _parts.has(id) or action < Action.PICK_UP or action > Action.REMOVE or expected < 0:
		return
	_queue_request({"peer": peer, "action": action, "id": id, "expected": expected, "slot": slot_index})


func _queue_request(request: Dictionary) -> void:
	var count := 0
	for pending in _pending_actions:
		if pending.peer == request.peer:
			count += 1
	if count < MAX_REQUESTS_PER_PEER:
		_pending_actions.append(request)


func _handle_request(request: Dictionary) -> void:
	var peer: int = request.peer
	var actor := _actor(peer)
	if not is_instance_valid(actor) or actor.get_multiplayer_authority() != peer:
		return
	var result := Result.STALE
	if request.expected == _part_versions[request.id]:
		result = apply_action(actor, request.action, request.id, request.slot)
	if peer == 1:
		_receive_result(result)
	elif peer in multiplayer.get_peers():
		_receive_result.rpc_id(peer, result)


@rpc("authority", "reliable")
func _receive_result(result: int) -> void:
	_notice = MESSAGES[result]
	if _sockets.size() > 1:
		_notice = _notice.replace("encaixe R1", "encaixe")
	_notice_until = Time.get_ticks_msec() + 1800


func _publish_change(piece: Wheel) -> void:
	_version += 1
	_part_versions[piece.piece_id] = _version
	_refresh_socket()
	if not multiplayer.get_peers().is_empty():
		_receive_snapshot.rpc(_version, _snapshot())


func _snapshot() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for piece: Wheel in _parts.values():
		var ground_pose: Transform3D = (
			piece.global_transform if piece.location == Wheel.Location.GROUND else Transform3D.IDENTITY
		)
		(
			records
			. append(
				{
					"id": piece.piece_id,
					"location": piece.location,
					"holder": piece.holder_peer,
					"slot": piece.installed_slot,
					"stored_slot": piece.stored_slot,
					"pose": ground_pose,
					"version": _part_versions[piece.piece_id],
				}
			)
		)
	return records


func _send_joining_state(peer: int, _info: Dictionary) -> void:
	if multiplayer.is_server() and peer != 1:
		_receive_snapshot.rpc_id(peer, _version, _snapshot())


@rpc("authority", "reliable")
func _receive_snapshot(version: int, records: Array[Dictionary]) -> void:
	if _has_snapshot and version <= _version:
		return
	_version = version
	_has_snapshot = true
	for record in records:
		var piece: Wheel = _parts.get(record.id)
		if not is_instance_valid(piece):
			continue
		var pose: Transform3D = record.pose if record.location == Wheel.Location.GROUND else piece.global_transform
		if record.location == Wheel.Location.INSTALLED:
			piece.mount(record.slot, _sockets[record.slot].global_transform)
		elif record.location == Wheel.Location.STOWED:
			piece.stow(record.stored_slot, pose)
		else:
			piece.place(record.location, pose, record.holder)
		_part_versions[piece.piece_id] = record.version
	_refresh_socket()


func _nearest_ground(point: Vector3) -> Wheel:
	var nearest: Wheel
	var distance := INF
	for piece: Wheel in _parts.values():
		if piece.location == Wheel.Location.GROUND:
			var candidate := point.distance_squared_to(piece.global_position)
			if candidate < distance:
				nearest = piece
				distance = candidate
	return nearest


func _process(_delta: float) -> void:
	if not multiplayer.has_multiplayer_peer():
		_hud.hide()
		return
	if not multiplayer.is_server() and not _has_snapshot:
		for piece: Wheel in _parts.values():
			piece.hide()
			piece.collision_layer = 0
		_hud.hide()
		return
	for piece: Wheel in _parts.values():
		var holder := _actor(piece.holder_peer) if piece.location == Wheel.Location.HAND else null
		var waiting: bool = (
			piece.location == Wheel.Location.HAND and (not is_instance_valid(holder) or holder.is_queued_for_deletion())
		)
		piece.visible = not waiting
		if not waiting and holder != null:
			piece.global_transform = _grip_pose(holder)
		elif piece.location == Wheel.Location.INSTALLED:
			piece.global_transform = _sockets[piece.installed_slot].global_transform

	var local := _actor(multiplayer.get_unique_id())
	_hud.visible = local != null and not get_parent().is_camera_input_blocked()
	if _hud.visible:
		var mounted := _installed()
		var held := _held(local.get_multiplayer_authority())
		var status := mounted.variant_name if mounted != null else "Vazio · carro freado"
		_hud.text = "Encaixe dianteiro direito · %s" % status
		if not controls_hint.is_empty():
			_hud.text = controls_hint + "\n" + _hud.text
		if held != null:
			_hud.text += "    Na mão · %s" % held.variant_name
		if Time.get_ticks_msec() < _notice_until:
			_hud.text += "\n" + _notice
