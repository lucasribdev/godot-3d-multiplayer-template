extends Node3D

enum Action { PICK_UP, DROP, INSTALL, REMOVE }
enum Result {
	OK, HOST_ONLY, ON_FOOT, MOVING, UNKNOWN_PART, OUT_OF_REACH, WRONG_STATE, HAND_FULL, WRONG_FIT, OCCUPIED, NO_DROP
}

const Wheel := preload("res://scripts/vehicles/modular_wheel.gd")
const REACH := 2.0
const SLOT_FIT := &"m0_wheel"
const WORLD_LAYER := 2
const MESSAGES := {
	Result.OK: "Ação concluída.",
	Result.HOST_ONLY: "Hospede a sessão para testar a montagem.",
	Result.ON_FOOT: "Desembarque para manusear a roda.",
	Result.MOVING: "Espere o carro parar.",
	Result.UNKNOWN_PART: "Nenhuma roda disponível.",
	Result.OUT_OF_REACH: "Aproxime-se da roda ou do encaixe.",
	Result.WRONG_STATE: "A roda não está no local exigido pela ação.",
	Result.HAND_FULL: "Solte a roda que está na mão.",
	Result.WRONG_FIT: "A peça é incompatível com o encaixe R1.",
	Result.OCCUPIED: "O encaixe R1 já está ocupado.",
	Result.NO_DROP: "Não há espaço livre para soltar a roda.",
}

@export var seats: VehicleSeats
@export var socket: VehicleWheel3D
@export var slot_label: Label3D

var _parts: Dictionary[StringName, Wheel] = {}
var _pending_keys: Array[Key] = []
var _notice := ""
var _notice_until := 0
var _default_grip: float

@onready var _rack: Node3D = $Parts
@onready var _hud: Label = $WheelHUD/Status


func _ready() -> void:
	_default_grip = socket.wheel_friction_slip
	var original_tire := socket.get_node("Tire") as MeshInstance3D
	original_tire.hide()
	for child in _rack.get_children():
		if child is Wheel:
			_register(child)
	_refresh_socket()
	Network.server_disconnected.connect(_reset_parts)


## Both local input and a future server RPC can use this transition.
## The caller supplies the avatar resolved by the host and calls on a physics tick.
func apply_action(actor: Character, action: Action, piece_id: StringName) -> Result:
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return Result.HOST_ONLY
	if not is_instance_valid(actor) or actor.get_parent() != seats.players or actor.is_in_vehicle:
		return Result.ON_FOOT
	if not seats.is_parked():
		return Result.MOVING
	var piece: Wheel = _parts.get(piece_id)
	if not is_instance_valid(piece):
		return Result.UNKNOWN_PART
	return _transition(actor, action, piece)


func _transition(actor: Character, action: Action, piece: Wheel) -> Result:
	var peer := actor.get_multiplayer_authority()
	var result := _check_action(actor, peer, action, piece)
	if result != Result.OK:
		return result
	match action:
		Action.PICK_UP, Action.REMOVE:
			piece.place(Wheel.Location.HAND, _grip_pose(actor), peer)
		Action.INSTALL:
			piece.place(Wheel.Location.INSTALLED, socket.global_transform)
		Action.DROP:
			var pose := _drop_pose(actor, piece)
			if not pose.origin.is_finite():
				return Result.NO_DROP
			piece.place(Wheel.Location.GROUND, pose)
	_refresh_socket()
	return Result.OK


func _check_action(actor: Character, peer: int, action: Action, piece: Wheel) -> Result:
	match action:
		Action.PICK_UP:
			return _check_pickup(actor, peer, piece)
		Action.DROP:
			return Result.OK if _held(peer) == piece else Result.WRONG_STATE
		Action.INSTALL, Action.REMOVE:
			if not _in_reach(actor, socket.global_position):
				return Result.OUT_OF_REACH
			return _check_socket(peer, action, piece)
	return Result.WRONG_STATE


func _check_pickup(actor: Character, peer: int, piece: Wheel) -> Result:
	if piece.location != Wheel.Location.GROUND:
		return Result.WRONG_STATE
	if _held(peer) != null:
		return Result.HAND_FULL
	return Result.OK if _in_reach(actor, piece.global_position) else Result.OUT_OF_REACH


func _check_socket(peer: int, action: Action, piece: Wheel) -> Result:
	if action == Action.INSTALL:
		if _held(peer) != piece:
			return Result.WRONG_STATE
		if piece.fit != SLOT_FIT:
			return Result.WRONG_FIT
		return Result.OK if _installed() == null else Result.OCCUPIED
	if piece.location != Wheel.Location.INSTALLED:
		return Result.WRONG_STATE
	return Result.OK if _held(peer) == null else Result.HAND_FULL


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
	return true


func _held(peer: int) -> Wheel:
	for piece in _parts.values():
		if piece.location == Wheel.Location.HAND and piece.holder_peer == peer:
			return piece
	return null


func _installed() -> Wheel:
	for piece in _parts.values():
		if piece.location == Wheel.Location.INSTALLED:
			return piece
	return null


func _in_reach(actor: Character, point: Vector3) -> bool:
	return actor.global_position.distance_squared_to(point) <= REACH * REACH


func _grip_pose(actor: Character) -> Transform3D:
	# Keep the tire upright and follow the animated right hand.
	return Transform3D(actor._body.global_basis.orthonormalized(), actor.part_grip.global_position)


func _drop_pose(actor: Character, piece: Wheel) -> Transform3D:
	var space := actor.get_world_3d().direct_space_state
	var facing := actor._body.global_basis.orthonormalized()
	var tire_shape := piece.wheel_shape.shape as CylinderShape3D
	for direction: Vector3 in [-facing.z, facing.x, -facing.x, facing.z]:
		var marker := actor.global_position + direction * 1.25
		var ray := PhysicsRayQueryParameters3D.create(marker + Vector3.UP, marker - Vector3.UP * 1.25, WORLD_LAYER)
		var floor_hit := space.intersect_ray(ray)
		if floor_hit.is_empty() or floor_hit.normal.dot(Vector3.UP) < 0.7:
			continue
		var point: Vector3 = floor_hit.position + Vector3.UP * (tire_shape.radius + 0.04)
		var pose := Transform3D(facing, point)
		var clearance := PhysicsShapeQueryParameters3D.new()
		clearance.shape = tire_shape
		clearance.transform = pose * piece.wheel_shape.transform
		clearance.collision_mask = actor.walking_collision_mask
		clearance.exclude = [piece.get_rid()]
		if space.intersect_shape(clearance, 1).is_empty():
			return pose
	return Transform3D(Basis.IDENTITY, Vector3.INF)


func _refresh_socket() -> void:
	var mounted := _installed()
	socket.wheel_friction_slip = mounted.tire_grip if mounted != null else _default_grip
	seats.vehicle.required_wheel_installed = mounted != null
	slot_label.text = "R1 · %s" % (mounted.variant_name if mounted != null else "roda compatível")


func _reset_parts() -> void:
	for piece in _parts.values():
		piece.reset_to_spawn()
	_pending_keys.clear()
	_notice = ""
	_notice_until = 0
	_refresh_socket()


func _actor(peer: int) -> Character:
	return seats.players.get_node_or_null(str(peer)) as Character


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.physical_keycode not in [KEY_R, KEY_X]:
		return
	if not multiplayer.has_multiplayer_peer():
		return
	if _actor(multiplayer.get_unique_id()) == null or get_parent().is_camera_input_blocked():
		return
	if _pending_keys.size() < 2:
		_pending_keys.append(key.physical_keycode)
	get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if not _pending_keys.is_empty():
		var actor := _actor(multiplayer.get_unique_id())
		if actor != null and not get_parent().is_camera_input_blocked():
			for key in _pending_keys:
				_perform_key(actor, key)
		_pending_keys.clear()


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
	var result := apply_action(actor, action, piece_id)
	_notice = MESSAGES[result]
	_notice_until = Time.get_ticks_msec() + 1800


func _nearest_ground(point: Vector3) -> Wheel:
	var nearest: Wheel
	var distance := INF
	for piece in _parts.values():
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
	for piece in _parts.values():
		if piece.location == Wheel.Location.HAND:
			var holder := _actor(piece.holder_peer)
			if is_instance_valid(holder) and not holder.is_queued_for_deletion():
				piece.global_transform = _grip_pose(holder)
			elif multiplayer.is_server():
				piece.reset_to_spawn()
		elif piece.location == Wheel.Location.INSTALLED:
			piece.global_transform = socket.global_transform

	var local := _actor(multiplayer.get_unique_id())
	_hud.visible = local != null and not get_parent().is_camera_input_blocked()
	if _hud.visible:
		var mounted := _installed()
		var held := _held(local.get_multiplayer_authority())
		var status := mounted.variant_name if mounted != null else "Vazio · carro freado"
		_hud.text = "R: pegar / instalar / remover    X: soltar\nEncaixe dianteiro direito · %s" % status
		if held != null:
			_hud.text += "    Na mão · %s" % held.variant_name
		if Time.get_ticks_msec() < _notice_until:
			_hud.text += "\n" + _notice
