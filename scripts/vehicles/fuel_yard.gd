extends "res://scripts/vehicles/wheel_yard.gd"

enum CanAction { PICK_UP, DROP, REFUEL }
enum CanResult {
	OK,
	HOST_ONLY,
	ON_FOOT,
	MOVING,
	OUT_OF_REACH,
	WRONG_STATE,
	HAND_FULL,
	NO_DROP,
	TANK_FULL,
	CAN_EMPTY,
	TOO_SMALL,
	STALE,
	REPLAY
}

const FUEL_SNAPSHOT_INTERVAL := 0.10

const CAN_MESSAGES := {
	CanResult.OK: "Ação concluída.",
	CanResult.HOST_ONLY: "Aguardando confirmação do host.",
	CanResult.ON_FOOT: "Ação disponível a pé.",
	CanResult.MOVING: "Espere o carro parar.",
	CanResult.OUT_OF_REACH: "Aproxime-se do galão ou do bocal.",
	CanResult.WRONG_STATE: "Você precisa ter o galão na mão para usar essa ação.",
	CanResult.HAND_FULL: "Solte o que está na mão.",
	CanResult.NO_DROP: "Não há espaço livre para soltar o galão.",
	CanResult.TANK_FULL: "Tanque cheio.",
	CanResult.CAN_EMPTY: "Galão vazio.",
	CanResult.TOO_SMALL: "Volume insuficiente para alterar o nível do tanque.",
	CanResult.STALE: "O galão mudou de estado. Tente novamente.",
	CanResult.REPLAY: "Solicitação já processada.",
}

const FuelCan := preload("res://scripts/vehicles/fuel_can.gd")

@export var filler: Marker3D
@export var arena: Node3D
## Playable volume in the arena's local space, measured from the floor and inner wall faces.
@export var arena_bounds: AABB

var can_notice := ""
var _can_notice_until := 0
var _fuel_revision := -1
var _can_revision := 0
var _can_sequence := 0
var _last_can_sequence: Dictionary[int, int] = {}
var _fuel_elapsed := 0.0
var _last_tank_level := 0.0

@onready var can: FuelCan = $FuelCan


func _ready() -> void:
	super()
	multiplayer.peer_disconnected.connect(_forget_can_requests)
	_last_tank_level = seats.vehicle.fuel_tank.level_liters


func _reset_parts() -> void:
	super()
	can.reset_to_spawn()
	can_notice = ""
	_can_notice_until = 0
	_fuel_revision = -1
	_can_revision = 0
	_can_sequence = 0
	_last_can_sequence.clear()
	_fuel_elapsed = 0.0
	_last_tank_level = seats.vehicle.fuel_tank.level_liters


func fuel_state_ready() -> bool:
	return multiplayer.has_multiplayer_peer() and (multiplayer.is_server() or _fuel_revision >= 0)


func _hand_full(peer: int) -> bool:
	return _holds_can(peer) or super(peer)


func _holds_can(peer: int) -> bool:
	return can.location == Carryable.Location.HAND and can.holder_peer == peer


func _accepts_key(key: Key) -> bool:
	return super(key) or key == KEY_C or key == KEY_B


func _perform_key(actor: Character, key: Key) -> void:
	match key:
		KEY_C:
			_submit_can_action(CanAction.PICK_UP)
		KEY_B:
			_submit_can_action(CanAction.REFUEL)
		KEY_X:
			if _holds_can(actor.get_multiplayer_authority()):
				_submit_can_action(CanAction.DROP)
			else:
				super(actor, key)
		_:
			super(actor, key)


func _submit_can_action(action: CanAction) -> void:
	if not fuel_state_ready():
		_receive_can_result(action, CanResult.HOST_ONLY)
		return
	_can_sequence += 1
	if multiplayer.is_server():
		_enqueue_can(multiplayer.get_unique_id(), action, _can_sequence, _can_revision)
	else:
		_request_can_action.rpc_id(1, action, _can_sequence, _can_revision)


@rpc("any_peer", "reliable")
func _request_can_action(action: int, sequence: int, expected: int) -> void:
	if multiplayer.is_server():
		_enqueue_can(multiplayer.get_remote_sender_id(), action, sequence, expected)


func _enqueue_can(peer: int, action: int, sequence: int, expected: int) -> void:
	if peer > 0 and action >= CanAction.PICK_UP and action <= CanAction.REFUEL and sequence > 0 and expected >= 0:
		_queue_request({"peer": peer, "action": action, "sequence": sequence, "expected": expected})


func _forget_can_requests(peer: int) -> void:
	_last_can_sequence.erase(peer)
	for index in range(_pending_actions.size() - 1, -1, -1):
		if _pending_actions[index].peer == peer:
			_pending_actions.remove_at(index)


func _handle_request(request: Dictionary) -> void:
	if not request.has("sequence"):
		super(request)
		return
	var peer: int = request.peer
	var actor := _actor(peer)
	if not is_instance_valid(actor) or actor.get_multiplayer_authority() != peer:
		return
	var result := CanResult.REPLAY
	if request.sequence > _last_can_sequence.get(peer, 0):
		_last_can_sequence[peer] = request.sequence
		result = CanResult.STALE
		if request.expected == _can_revision:
			result = apply_can_action(actor, request.action)
	if peer == 1:
		_receive_can_result(request.action, result)
	elif peer in multiplayer.get_peers():
		_receive_can_result.rpc_id(peer, request.action, result)


@rpc("authority", "reliable")
func _receive_can_result(action: int, result: int) -> void:
	can_notice = (
		"Combustível transferido." if action == CanAction.REFUEL and result == CanResult.OK else CAN_MESSAGES[result]
	)
	_can_notice_until = Time.get_ticks_msec() + 1800


## The host applies the whole action in the yard's physics step.
func apply_can_action(actor: Character, action: CanAction) -> CanResult:
	var allowed := _check_actor(actor)
	if allowed != Result.OK:
		return CanResult.HOST_ONLY if allowed == Result.HOST_ONLY else CanResult.ON_FOOT
	var peer := actor.get_multiplayer_authority()
	if _actor(peer) != actor:
		return CanResult.ON_FOOT
	var result := CanResult.WRONG_STATE
	if action == CanAction.PICK_UP:
		result = _pick_up_can(actor, peer)
	elif _holds_can(peer):
		if action == CanAction.REFUEL:
			result = _refuel(actor)
		elif action == CanAction.DROP:
			result = _drop_can(actor)
	if result == CanResult.OK:
		_publish_can_change()
	return result


func _drop_can(actor: Character) -> CanResult:
	var pose := _drop_pose(actor, can)
	if not pose.origin.is_finite():
		return CanResult.NO_DROP
	_place_on_ground(can, pose)
	return CanResult.OK


func _pick_up_can(actor: Character, peer: int) -> CanResult:
	var result := _check_pickup(actor, peer, can)
	match result:
		Result.WRONG_STATE:
			return CanResult.WRONG_STATE
		Result.HAND_FULL:
			return CanResult.HAND_FULL
		Result.OUT_OF_REACH:
			return CanResult.OUT_OF_REACH
	_drop_reservations.erase(can)
	can.place(Carryable.Location.HAND, _grip_pose(actor), peer)
	return CanResult.OK


func _refuel(actor: Character) -> CanResult:
	if not _in_reach(actor, filler.global_position):
		return CanResult.OUT_OF_REACH
	if not seats.is_parked():
		return CanResult.MOVING
	var tank := seats.vehicle.fuel_tank
	if tank.level_liters >= tank.capacity_liters:
		return CanResult.TANK_FULL
	if can.level_liters <= 0.0:
		return CanResult.CAN_EMPTY
	var accepted := tank.accept_fuel(can.level_liters)
	if accepted == 0.0:
		return CanResult.TOO_SMALL
	can.level_liters -= accepted
	return CanResult.OK


func _recover_holders() -> void:
	super()
	if can.location == Carryable.Location.STOWED:
		return
	var position := can.global_position
	if can.location == Carryable.Location.HAND:
		var holder := _actor(can.holder_peer)
		position = (
			holder.global_position if is_instance_valid(holder) and not holder.is_queued_for_deletion() else Vector3.INF
		)
	if _in_yard(position) and can.global_transform.is_finite():
		return
	var pose := _safe_spawn(can)
	if pose.origin.is_finite():
		_place_on_ground(can, pose)
		_publish_can_change()


func _in_yard(position: Vector3) -> bool:
	return position.is_finite() and arena_bounds.has_point(arena.to_local(position))


func _physics_process(delta: float) -> void:
	super(delta)
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	_fuel_elapsed += delta
	var level := seats.vehicle.fuel_tank.level_liters
	if level != _last_tank_level and (level == 0.0 or _fuel_elapsed >= FUEL_SNAPSHOT_INTERVAL):
		_publish_fuel_state()


func _publish_can_change() -> void:
	_can_revision += 1
	_publish_fuel_state()


func _publish_fuel_state() -> void:
	_fuel_revision += 1
	_fuel_elapsed = 0.0
	_last_tank_level = seats.vehicle.fuel_tank.level_liters
	if not multiplayer.get_peers().is_empty():
		_receive_fuel_state.rpc(_fuel_revision, _fuel_record())


func _send_joining_state(peer: int, info: Dictionary) -> void:
	super(peer, info)
	if not multiplayer.is_server() or peer == 1:
		return
	if _fuel_revision < 0 or seats.vehicle.fuel_tank.level_liters != _last_tank_level:
		_publish_fuel_state()
	else:
		_receive_fuel_state.rpc_id(peer, _fuel_revision, _fuel_record())


func _fuel_record() -> Dictionary:
	return {
		"can_revision": _can_revision,
		"id": can.piece_id,
		"location": can.location,
		"holder": can.holder_peer,
		"pose": can.global_transform if can.location == Carryable.Location.GROUND else Transform3D.IDENTITY,
		"can_liters": can.level_liters,
		"tank_liters": seats.vehicle.fuel_tank.level_liters,
	}


@rpc("authority", "reliable")
func _receive_fuel_state(revision: int, record: Dictionary) -> void:
	if revision <= _fuel_revision or record.id != can.piece_id:
		return
	if _fuel_revision < 0 or record.can_revision != _can_revision:
		var pose: Transform3D = record.pose if record.location == Carryable.Location.GROUND else can.global_transform
		can.place(record.location, pose, record.holder)
	can.level_liters = record.can_liters
	seats.vehicle.fuel_tank.apply_replica_level(record.tank_liters)
	_can_revision = record.can_revision
	_fuel_revision = revision


func _process(delta: float) -> void:
	super(delta)
	var ready := fuel_state_ready()
	var holder := _actor(can.holder_peer) if ready and can.location == Carryable.Location.HAND else null
	can.visible = ready and (can.location != Carryable.Location.HAND or is_instance_valid(holder))
	if not ready:
		can.collision_layer = 0
	elif can.location == Carryable.Location.GROUND:
		can.collision_layer = 4
	elif is_instance_valid(holder):
		can.global_transform = _grip_pose(holder)
	if Time.get_ticks_msec() >= _can_notice_until:
		can_notice = ""
