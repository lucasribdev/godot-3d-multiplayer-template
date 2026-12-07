extends "res://scripts/vehicles/fuel_yard.gd"

const SURFACE_EDGE_BLEND := 1.0
const CLIMB_GRIP_SCALE := 0.4
const REPEATER_STREAM := preload("res://assets/environment/navigation/repeater_radio.wav")
const MAINTENANCE_CLUE := (
	"A bateria reserva do repetidor está na casa de manutenção, depois da junção. " + "Deixe um espaço no porta-malas."
)

const SerraTerrain := preload("res://scripts/level/serra_terrain.gd")

@export var loose_surface: SerraTerrain
@export var additional_slot_labels: Array[Label3D] = []

@export var finish_marker: Marker3D
@export var repeater_panel: Marker3D
@export var repeater_battery_mount: Marker3D
@export var workshop_map: MeshInstance3D
@export var battery: Carryable
@export var maintenance_notice: Label3D

var map_collected := false
var refueled := false
var waiting_for_group := false
var completed: bool:
	get:
		return not _result.is_empty()

var _trip_start_msec := -1
var _result: Dictionary = {}
var _pending_result: Dictionary = {}
var _transmission_remaining := 0.0
var _trunk_near := false
var _battery_revision := 0
var _battery_synced := false
var _cargo: Dictionary[StringName, Carryable] = {}

@onready var _trunk_access: Marker3D = seats.vehicle.get_node("TrunkAccess")
@onready var _cargo_slots: Array[Marker3D] = [
	seats.vehicle.get_node("CargoSlot1"),
	seats.vehicle.get_node("CargoSlot2"),
]
@onready var _trunk_hinge: Node3D = seats.vehicle.get_node("TrunkHinge")
@onready var _trunk_slots: Label3D = seats.vehicle.get_node("TrunkSlots")


func _ready() -> void:
	super()
	for piece: Carryable in _parts.values() + _cans.values():
		_cargo[piece.piece_id] = piece
	_cargo[battery.piece_id] = battery
	seats.driver_hands_occupied = _hand_full
	var hatch := seats.vehicle.get_node("Wagon").find_child("Porta-malas", true, false) as Node3D
	if hatch != null:
		hatch.reparent(_trunk_hinge)


func _accepts_key(key: Key) -> bool:
	return key == KEY_R or key == KEY_X or key == KEY_H


func _perform_key(actor: Character, key: Key) -> void:
	var peer := actor.get_multiplayer_authority()
	if key == KEY_H:
		_use_trunk(actor)
	elif key == KEY_R and not battery_installed() and _in_reach(actor, repeater_panel.global_position):
		can_notice = ""
		if multiplayer.is_server():
			_queue_request({"peer": peer, "repeater": true})
		else:
			_request_repeater.rpc_id(1)
	elif key == KEY_R and _map_in_reach(actor):
		if multiplayer.is_server():
			_queue_request({"peer": peer, "map": true})
		else:
			_request_map_pickup.rpc_id(1)
	elif key == KEY_R and _clue_in_reach(actor):
		can_notice = ""
		_notice = MAINTENANCE_CLUE
		_notice_until = Time.get_ticks_msec() + 7500
	elif _holds_battery(peer):
		if key == KEY_X:
			_submit_battery(false)
	elif key == KEY_X:
		super(actor, key)
	elif _held(peer) != null:
		var slot_index := _nearest_socket(actor)
		if slot_index >= 0:
			_submit_action(Action.INSTALL, _held(peer).piece_id, slot_index)
		else:
			_receive_result(Result.OUT_OF_REACH)
	elif _holds_can(peer):
		_submit_can_action(CanAction.REFUEL)
	else:
		_interact_with_nearest(actor)


func _clue_in_reach(actor: Character) -> bool:
	return not _hand_full(actor.get_multiplayer_authority()) and _in_reach(actor, maintenance_notice.global_position)


func battery_installed() -> bool:
	return battery.location == Carryable.Location.INSTALLED


func _holds_battery(peer: int) -> bool:
	return battery.location == Carryable.Location.HAND and battery.holder_peer == peer


func _hand_full(peer: int) -> bool:
	return _holds_battery(peer) or super(peer)


func _submit_battery(pick_up: bool) -> void:
	if multiplayer.is_server():
		_enqueue_battery(multiplayer.get_unique_id(), pick_up, _battery_revision)
	elif _battery_synced:
		_request_battery.rpc_id(1, pick_up, _battery_revision)


@rpc("any_peer", "reliable")
func _request_battery(pick_up: bool, expected: int) -> void:
	if multiplayer.is_server():
		_enqueue_battery(multiplayer.get_remote_sender_id(), pick_up, expected)


func _enqueue_battery(peer: int, pick_up: bool, expected: int) -> void:
	if peer > 0 and expected >= 0:
		_queue_request({"peer": peer, "battery": pick_up, "expected": expected})


func _handle_battery_request(actor: Character, request: Dictionary) -> Result:
	if request.expected != _battery_revision:
		return Result.STALE
	var allowed := _check_actor(actor)
	if allowed != Result.OK:
		return allowed
	var peer := actor.get_multiplayer_authority()
	if request.battery:
		return _take_battery(actor, peer)
	if not _holds_battery(peer):
		return Result.WRONG_STATE
	var pose := _drop_pose(actor, battery)
	if not pose.origin.is_finite():
		return Result.NO_DROP
	_place_on_ground(battery, pose)
	_publish_battery()
	return Result.BATTERY_DROPPED


func _take_battery(actor: Character, peer: int) -> Result:
	var checked := _check_pickup(actor, peer, battery)
	if checked != Result.OK:
		return checked
	_drop_reservations.erase(battery)
	battery.place(Carryable.Location.HAND, _grip_pose(actor), peer)
	_publish_battery()
	return Result.BATTERY_TAKEN


func _battery_record() -> Dictionary:
	return {
		"id": battery.piece_id,
		"location": battery.location,
		"holder": battery.holder_peer,
		"slot": battery.stored_slot,
		"pose": battery.global_transform if battery.location == Carryable.Location.GROUND else Transform3D.IDENTITY,
	}


func _publish_battery() -> void:
	_battery_revision += 1
	if not multiplayer.get_peers().is_empty():
		_receive_battery.rpc(_battery_revision, _battery_record())


@rpc("authority", "reliable")
func _receive_battery(revision: int, state: Dictionary) -> void:
	if (_battery_synced and revision <= _battery_revision) or state.id != battery.piece_id:
		return
	_battery_synced = true
	_battery_revision = revision
	if state.location == Carryable.Location.INSTALLED:
		battery.place(Carryable.Location.INSTALLED, repeater_battery_mount.global_transform)
	elif state.location == Carryable.Location.STOWED:
		battery.stow(state.slot, _cargo_pose(battery, state.slot))
	else:
		var pose: Transform3D = state.pose if state.location == Carryable.Location.GROUND else battery.global_transform
		battery.place(state.location, pose, state.holder)


func _map_in_reach(actor: Character) -> bool:
	if map_collected or actor.is_in_vehicle:
		return false
	var target := workshop_map.global_position + Vector3.UP * 0.04
	if actor.global_position.distance_squared_to(target) > REACH * REACH:
		return false
	# Look over the top of the bench, instead of casting through its front from waist height.
	var from := actor.global_position + Vector3.UP * 1.35
	var query := PhysicsRayQueryParameters3D.create(from, target, WORLD_LAYER)
	query.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


@rpc("any_peer", "reliable")
func _request_map_pickup() -> void:
	if multiplayer.is_server():
		_queue_request({"peer": multiplayer.get_remote_sender_id(), "map": true})


func _collect_map(peer: int) -> void:
	var actor := _actor(peer)
	if _check_actor(actor) != Result.OK or actor.get_multiplayer_authority() != peer or not _map_in_reach(actor):
		return
	map_collected = true
	_publish_journey(refueled, _result, waiting_for_group)
	if peer == 1:
		_receive_result(Result.MAP_COLLECTED)
	else:
		_receive_result.rpc_id(peer, Result.MAP_COLLECTED)


func _nearest_interactable(actor: Character) -> Carryable:
	var target: Carryable
	var closest_distance := INF
	for piece: Carryable in _cargo.values():
		if piece.location == Carryable.Location.HAND or piece.location == Carryable.Location.STOWED:
			continue
		if piece == battery and (battery_installed() or not (multiplayer.is_server() or _battery_synced)):
			continue
		var point := (
			_sockets[(piece as Wheel).installed_slot].global_position
			if piece.location == Carryable.Location.INSTALLED
			else piece.global_position
		)
		var distance := actor.global_position.distance_squared_to(point)
		if distance < closest_distance and _in_reach(actor, point):
			target = piece
			closest_distance = distance
	return target


func _interact_with_nearest(actor: Character) -> void:
	var target := _nearest_interactable(actor)
	if target is FuelCan:
		_submit_can_action(CanAction.PICK_UP, target)
	elif target == battery:
		_submit_battery(true)
	elif target != null:
		var wheel := target as Wheel
		var action := Action.REMOVE if wheel.location == Carryable.Location.INSTALLED else Action.PICK_UP
		_submit_action(action, wheel.piece_id, maxi(wheel.installed_slot, 0))
	else:
		_receive_result(Result.OUT_OF_REACH)


func _nearest_socket(actor: Character) -> int:
	var nearest := -1
	var best := INF
	for slot_index in _sockets.size():
		var point := _sockets[slot_index].global_position
		var distance := actor.global_position.distance_squared_to(point)
		if distance < best and _in_reach(actor, point):
			nearest = slot_index
			best = distance
	return nearest


func _parked_for_hint() -> bool:
	return seats.is_parked() if multiplayer.is_server() else seats.dashboard_speed_mps() <= VehicleSeats.STOP_SPEED


func _update_interaction_hint() -> void:
	controls_hint = ""
	if not fuel_state_ready() or not (multiplayer.is_server() or _has_snapshot):
		return
	var peer := multiplayer.get_unique_id()
	var actor := _actor(peer)
	var level := get_parent()
	if actor == null or actor.is_in_vehicle or level.is_camera_input_blocked() or level.main_menu.is_menu_visible():
		return
	if not battery_installed() and _in_reach(actor, repeater_panel.global_position):
		controls_hint = "R · Instalar bateria" if _holds_battery(peer) else "R · Ver painel do repetidor"
		return
	if _map_in_reach(actor):
		controls_hint = "R · Pegar mapa"
		return
	if _clue_in_reach(actor):
		controls_hint = "R · Ler aviso da manutenção"
		return
	var wheel := _held(peer)
	if _holds_battery(peer):
		controls_hint = "X · Soltar bateria"
	elif wheel != null:
		if not _parked_for_hint():
			return
		controls_hint = "X · Soltar roda"
		var slot_index := _nearest_socket(actor)
		if slot_index >= 0 and _installed(slot_index) == null and wheel.fit == SLOT_FIT:
			controls_hint = "R · Instalar roda %s em R%d    %s" % [wheel.variant_name, slot_index + 1, controls_hint]
	elif _holds_can(peer):
		var held_can := _held_can(peer)
		controls_hint = "X · Soltar " + held_can.cargo_name.to_lower()
		var tank := seats.vehicle.fuel_tank
		if (
			held_can.level_liters > 0.0
			and tank.level_liters < tank.capacity_liters
			and _parked_for_hint()
			and _in_reach(actor, filler.global_position)
		):
			controls_hint = "R · Abastecer    " + controls_hint
	else:
		var target := _nearest_interactable(actor)
		if target is FuelCan:
			controls_hint = "R · Pegar " + (target as FuelCan).cargo_name.to_lower()
		elif target == battery:
			controls_hint = "R · Pegar bateria"
		elif target is Wheel and _parked_for_hint():
			var action := "Remover" if target.location == Carryable.Location.INSTALLED else "Pegar"
			controls_hint = "R · %s roda %s" % [action, target.variant_name]
			if target.location == Carryable.Location.INSTALLED:
				controls_hint += " de R%d" % (target.installed_slot + 1)


func _trunk_in_reach(actor: Character) -> bool:
	return seats.vehicle.to_local(actor.global_position).z <= -1.58 and _in_reach(actor, _trunk_access.global_position)


func _trunk_item(slot_index: int) -> Carryable:
	for piece: Carryable in _cargo.values():
		if piece.location == Carryable.Location.STOWED and piece.stored_slot == slot_index:
			return piece
	return null


func _cargo_in_hand(peer: int) -> Carryable:
	if _holds_battery(peer):
		return battery
	var wheel: Carryable = _held(peer)
	return wheel if wheel != null else _held_can(peer)


func _nearest_cargo_slot(actor: Character, stow: bool) -> int:
	var nearest := -1
	var best := INF
	for index in _cargo_slots.size():
		if (_trunk_item(index) == null) != stow:
			continue
		var distance := actor.global_position.distance_squared_to(_cargo_slots[index].global_position)
		if distance < best:
			nearest = index
			best = distance
	return nearest


func _use_trunk(actor: Character) -> void:
	if actor.is_in_vehicle:
		_receive_result(Result.TRUNK_ON_FOOT)
		return
	if not _trunk_in_reach(actor):
		_receive_result(Result.TRUNK_REACH)
		return
	if not fuel_state_ready() or not (multiplayer.is_server() or _has_snapshot):
		_receive_result(Result.HOST_ONLY)
		return
	var peer := actor.get_multiplayer_authority()
	var piece := _cargo_in_hand(peer)
	var stow := piece != null
	var index := _nearest_cargo_slot(actor, stow)
	if index < 0:
		_receive_result(Result.TRUNK_FULL if stow else Result.TRUNK_EMPTY)
		return
	if not stow:
		piece = _trunk_item(index)
	var expected := _trunk_version(piece)
	if multiplayer.is_server():
		_enqueue_trunk(peer, piece.piece_id, stow, expected, index)
	else:
		_request_trunk.rpc_id(1, piece.piece_id, stow, expected, index)


func _trunk_version(piece: Carryable) -> int:
	if piece == battery:
		return _battery_revision
	return _can_version(piece as FuelCan) if piece is FuelCan else _part_versions[piece.piece_id]


@rpc("any_peer", "reliable")
func _request_trunk(id: StringName, stow: bool, expected: int, slot_index: int) -> void:
	if multiplayer.is_server():
		_enqueue_trunk(multiplayer.get_remote_sender_id(), id, stow, expected, slot_index)


func _enqueue_trunk(peer: int, id: StringName, stow: bool, expected: int, slot_index: int) -> void:
	if peer > 0 and expected >= 0 and slot_index >= 0 and slot_index < _cargo_slots.size() and _cargo.has(id):
		_queue_request({"peer": peer, "id": id, "stow": stow, "expected": expected, "cargo_slot": slot_index})


func _handle_request(request: Dictionary) -> void:
	if request.has("repeater"):
		_handle_repeater_request(request.peer)
		return
	if request.has("map"):
		_collect_map(request.peer)
		return
	if not request.has("stow") and not request.has("battery"):
		super(request)
		return
	var peer: int = request.peer
	var actor := _actor(peer)
	if not is_instance_valid(actor) or actor.get_multiplayer_authority() != peer:
		return
	var result := Result.TRUNK_CHANGED
	if request.has("battery"):
		result = _handle_battery_request(actor, request)
	else:
		var piece := _cargo[request.id]
		if request.expected == _trunk_version(piece):
			result = _move_trunk_piece(actor, piece, request.stow, request.cargo_slot)
	if peer == 1:
		_receive_result(result)
	elif peer in multiplayer.get_peers():
		_receive_result.rpc_id(peer, result)


func _move_trunk_piece(actor: Character, piece: Carryable, stow: bool, slot_index: int) -> Result:
	var allowed := _check_trunk_request(actor, piece, stow, slot_index)
	if allowed != Result.OK:
		return allowed
	if stow:
		piece.stow(slot_index, _cargo_pose(piece, slot_index))
	else:
		piece.place(Carryable.Location.HAND, _grip_pose(actor), actor.get_multiplayer_authority())
	if piece == battery:
		_publish_battery()
	elif piece is FuelCan:
		_publish_can_change(piece)
	else:
		_publish_change(piece as Wheel)
	return Result.TRUNK_STORED if stow else Result.TRUNK_TAKEN


func _check_trunk_request(actor: Character, piece: Carryable, stow: bool, slot_index: int) -> Result:
	var allowed := _check_actor(actor)
	if allowed != Result.OK:
		return Result.TRUNK_ON_FOOT if allowed == Result.ON_FOOT else allowed
	var parked := seats.is_parked()
	if not parked or not _trunk_in_reach(actor):
		return Result.TRUNK_REACH if parked else Result.MOVING
	var peer := actor.get_multiplayer_authority()
	var stored := _trunk_item(slot_index)
	if stow:
		if piece != _cargo_in_hand(peer):
			return Result.TRUNK_CHANGED
		return Result.TRUNK_FULL if stored != null else Result.OK
	if _hand_full(peer):
		return Result.HAND_FULL
	return Result.OK if stored == piece else Result.TRUNK_CHANGED


func _cargo_pose(piece: Carryable, slot_index: int) -> Transform3D:
	var height := piece.ground_extents().y + 0.02
	return _cargo_slots[slot_index].global_transform * Transform3D(piece.cargo_basis(), Vector3.UP * height)


func _cargo_label(slot_index: int) -> String:
	var piece := _trunk_item(slot_index)
	return piece.cargo_label() if piece != null else "Livre"


func _update_trunk_hint() -> void:
	_trunk_near = false
	if not fuel_state_ready() or not (multiplayer.is_server() or _has_snapshot):
		return
	var peer := multiplayer.get_unique_id()
	var actor := _actor(peer)
	if actor == null or actor.is_in_vehicle or get_parent().is_camera_input_blocked():
		return
	if not _parked_for_hint() or not _trunk_in_reach(actor):
		return
	_trunk_near = true
	var piece := _cargo_in_hand(peer)
	var index := _nearest_cargo_slot(actor, piece != null)
	var hint := ""
	if piece != null:
		hint = "H · Guardar no espaço %d" % (index + 1) if index >= 0 else "Porta-malas cheio · Item na mão"
	elif index >= 0:
		hint = "H · Retirar do espaço %d" % (index + 1)
	if not hint.is_empty():
		controls_hint = hint if controls_hint.is_empty() else hint + "\n" + controls_hint


func _process(delta: float) -> void:
	super(delta)
	_update_battery_visual()
	for piece: Carryable in _cargo.values():
		if piece.location == Carryable.Location.STOWED:
			piece.global_transform = _cargo_pose(piece, piece.stored_slot)
	_trunk_hinge.rotation.x = move_toward(_trunk_hinge.rotation.x, -1.45 if _trunk_near else 0.0, delta * 5.0)
	_trunk_slots.visible = _trunk_near
	if _trunk_near:
		_trunk_slots.text = "Porta-malas\n1 · %s    2 · %s" % [_cargo_label(0), _cargo_label(1)]


func _update_battery_visual() -> void:
	var ready := multiplayer.has_multiplayer_peer() and (multiplayer.is_server() or _battery_synced)
	var holder := _actor(battery.holder_peer) if ready and battery.location == Carryable.Location.HAND else null
	battery.visible = ready and (battery.location != Carryable.Location.HAND or is_instance_valid(holder))
	battery.collision_layer = 4 if ready and battery.location == Carryable.Location.GROUND else 0
	if is_instance_valid(holder):
		battery.global_transform = _grip_pose(holder)


func _in_reach(actor: Character, point: Vector3) -> bool:
	if not super(actor, point):
		return false
	var from := actor.global_position + Vector3.UP * 0.45
	var query := PhysicsRayQueryParameters3D.create(from, point, WORLD_LAYER)
	query.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _refuel(actor: Character, item: FuelCan) -> CanResult:
	var result := super(actor, item)
	if result == CanResult.OK and not refueled:
		_publish_journey(true, {})
	return result


func _refresh_socket() -> void:
	super()
	for index in additional_slot_labels.size():
		var mounted := _installed(index + 1)
		var name := mounted.variant_name if mounted != null else "vazio"
		additional_slot_labels[index].text = "R%d · %s" % [index + 2, name]


func _apply_surface_grip() -> void:
	for slot_index in _sockets.size():
		var wheel := _installed(slot_index)
		var anchor := _sockets[slot_index]
		if wheel == null or not anchor.is_in_contact():
			continue
		var contact := anchor.get_contact_point()
		var loose := _loose_surface_weight(contact)
		var climb := _climb_weight(contact)
		var mud_grip := wheel.loose_grip * lerpf(1.0, CLIMB_GRIP_SCALE, climb)
		anchor.wheel_friction_slip = lerpf(wheel.tire_grip, mud_grip, loose)


func _climb_weight(contact: Vector3) -> float:
	if loose_surface == null:
		return 0.0
	var z := loose_surface.to_local(contact).z
	# Blend into and out of the steep section without changing the flat retreat bay.
	return smoothstep(89.0, 95.0, z) * (1.0 - smoothstep(107.0, 113.0, z))


func _loose_surface_weight(contact: Vector3) -> float:
	if loose_surface == null:
		return 0.0
	var local := loose_surface.to_local(contact)
	var point := Vector2(local.x, local.z)
	var polygon := loose_surface.footprint
	if not Geometry2D.is_point_in_polygon(point, polygon):
		return 0.0
	var distance := SURFACE_EDGE_BLEND
	for index in polygon.size():
		var edge := Geometry2D.get_closest_point_to_segment(
			point, polygon[index], polygon[(index + 1) % polygon.size()]
		)
		distance = minf(distance, point.distance_to(edge))
	return smoothstep(0.0, SURFACE_EDGE_BLEND, distance)


func wheel_setup_text() -> String:
	# List the mix in socket order, keeping the same spelling as the wheel labels.
	var counts: Dictionary[String, int] = {}
	for slot_index in _sockets.size():
		var wheel := _installed(slot_index)
		if wheel != null:
			counts[wheel.variant_name] = counts.get(wheel.variant_name, 0) + 1
	var setup := PackedStringArray()
	for name in counts:
		setup.append("%d %s" % [counts[name], name])
	return " · ".join(setup) if not setup.is_empty() else "Nenhuma instalada"


func _recover_holders() -> void:
	super()
	_recover_battery()
	for piece: Wheel in _parts.values():
		if piece.location == Wheel.Location.INSTALLED or piece.location == Wheel.Location.STOWED:
			continue
		var position := piece.global_position
		if piece.location == Wheel.Location.HAND:
			var holder := _actor(piece.holder_peer)
			if not is_instance_valid(holder) or holder.is_queued_for_deletion():
				continue
			position = holder.global_position
		if _in_yard(position) and piece.global_transform.is_finite():
			continue
		var pose := _safe_spawn(piece)
		if pose.origin.is_finite():
			_place_on_ground(piece, pose)
			_publish_change(piece)


func _recover_battery() -> void:
	if battery_installed() or battery.location == Carryable.Location.STOWED:
		return
	var position := battery.global_position
	if battery.location == Carryable.Location.HAND:
		var holder := _actor(battery.holder_peer)
		position = (
			holder.global_position if is_instance_valid(holder) and not holder.is_queued_for_deletion() else Vector3.INF
		)
	if _in_yard(position) and battery.global_transform.is_finite():
		return
	var pose := _safe_spawn(battery)
	if pose.origin.is_finite():
		_place_on_ground(battery, pose)
		_publish_battery()


func _physics_process(delta: float) -> void:
	super(delta)
	_update_interaction_hint()
	_update_trunk_hint()
	if not multiplayer.multiplayer_peer is ENetMultiplayerPeer or not multiplayer.is_server():
		return
	_apply_surface_grip()
	if completed:
		return
	if _trip_start_msec < 0:
		_trip_start_msec = Time.get_ticks_msec()
	if battery_installed():
		_transmission_remaining -= delta
		if _transmission_remaining <= 0.0:
			var result := _pending_result
			_pending_result = {}
			_publish_journey(refueled, result)
		return
	var waiting := _ready_at_finish() and not _group_at_finish()
	if waiting_for_group != waiting:
		_publish_journey(refueled, {}, waiting)


@rpc("any_peer", "reliable")
func _request_repeater() -> void:
	if multiplayer.is_server():
		_queue_request({"peer": multiplayer.get_remote_sender_id(), "repeater": true})


func _handle_repeater_request(peer: int) -> void:
	var actor := _actor(peer)
	if not is_instance_valid(actor) or actor.get_multiplayer_authority() != peer:
		return
	var result := _check_repeater(actor)
	if result == Result.OK:
		battery.place(Carryable.Location.INSTALLED, repeater_battery_mount.global_transform)
		_pending_result = {
			"elapsed_msec": Time.get_ticks_msec() - _trip_start_msec,
			"fuel_liters": seats.vehicle.fuel_tank.level_liters,
			"wheel": wheel_setup_text(),
		}
		_transmission_remaining = REPEATER_STREAM.get_length()
		_publish_battery()
		if waiting_for_group:
			_publish_journey(refueled, {})
		result = Result.REPEATER_INSTALLED
	if peer == 1:
		_receive_result(result)
	elif peer in multiplayer.get_peers():
		_receive_result.rpc_id(peer, result)


func _check_repeater(actor: Character) -> Result:
	if battery_installed():
		return Result.REPEATER_COMPLETE
	if _check_actor(actor) != Result.OK:
		return Result.REPEATER_ON_FOOT
	if not _walker_in_finish_zone(actor.global_position) or not _in_reach(actor, repeater_panel.global_position):
		return Result.REPEATER_REACH
	if not _ready_at_finish():
		return (
			Result.REPEATER_PARKING
			if refueled and seats.vehicle.required_wheel_installed
			else Result.REPEATER_PREPARATION
		)
	if not _group_at_finish():
		return Result.REPEATER_GROUP
	return Result.OK if _holds_battery(actor.get_multiplayer_authority()) else Result.REPEATER_BATTERY


func _ready_at_finish() -> bool:
	return (
		refueled
		and seats.vehicle.required_wheel_installed
		and seats.is_parked()
		and _in_finish_zone(seats.vehicle.global_position)
	)


func _in_finish_zone(point: Vector3) -> bool:
	var offset := finish_marker.to_local(point)
	return absf(offset.x) <= 4.8 and offset.y >= 0.0 and offset.y <= 2.0 and offset.z >= 0.0 and offset.z <= 11.0


func _walker_in_finish_zone(point: Vector3) -> bool:
	if _in_finish_zone(point):
		return true
	# The footpath toward the panel extends west of the vehicle's parking zone.
	var offset := finish_marker.to_local(point)
	return (
		offset.x >= -8.5
		and offset.x < -4.8
		and offset.y >= 0.0
		and offset.y <= 2.0
		and offset.z >= 5.5
		and offset.z <= 11.0
	)


func _group_at_finish() -> bool:
	for peer in Network.players:
		if seats.seat_of(peer) != VehicleSeats.ON_FOOT:
			continue
		var actor := _actor(peer)
		if (
			not is_instance_valid(actor)
			or actor.is_queued_for_deletion()
			or not _walker_in_finish_zone(actor.global_position)
		):
			return false
	return true


func objective_text(show_fuel_amount: bool, show_result := true) -> String:
	var car := seats.vehicle
	if battery_installed():
		return (
			_format_result(show_fuel_amount)
			if completed and show_result
			else "Bateria instalada. Ouça a transmissão do repetidor."
		)
	if waiting_for_group:
		return "Aguardando o grupo\nEmbarque ou venha para a área depois do marco."
	if _in_finish_zone(car.global_position) and _parked_for_hint() and refueled and car.required_wheel_installed:
		return (
			"Desembarque, retire a bateria da carga e leve-a ao repetidor."
			if show_fuel_amount
			else "Leve a bateria ao repetidor perto da caixa-d’água azul."
		)
	if car.fuel_tank.level_liters <= 0.0:
		return "Tanque vazio. Use o galão se estiver ao alcance ou volte ao menu para recomeçar."
	if not car.required_wheel_installed:
		var missing := PackedStringArray()
		for slot_index in _sockets.size():
			if _installed(slot_index) == null:
				missing.append("R%d" % (slot_index + 1))
		return "Complete os encaixes da perua. Falta: " + ", ".join(missing) + "."
	return (
		"Siga pelo asfalto ou pelo barro e estacione no pátio do repetidor."
		if refueled
		else "Vá ao posto e abasteça a perua."
	)


func interaction_notice() -> String:
	if not can_notice.is_empty():
		return can_notice
	return _notice if Time.get_ticks_msec() < _notice_until else ""


func _format_result(show_fuel_amount: bool) -> String:
	var seconds := floori(_result.elapsed_msec / 1000.0)
	var minutes := floori(seconds / 60.0)
	var fuel_line := ""
	if show_fuel_amount:
		var liters := ("%.2f" % _result.fuel_liters).replace(".", ",")
		fuel_line = "\nCombustível  %s L" % liters
	elif _result.fuel_liters <= 0.0:
		fuel_line = "\nTanque vazio"
	return (
		"Viagem concluída\nTempo  %02d:%02d%s\nRodas  %s\nEsc · Voltar ao menu"
		% [minutes, seconds % 60, fuel_line, _result.wheel]
	)


func _send_joining_state(peer: int, info: Dictionary) -> void:
	super(peer, info)
	if multiplayer.is_server() and peer != 1:
		_receive_journey.rpc_id(peer, refueled, _result, waiting_for_group, map_collected)
		_receive_battery.rpc_id(peer, _battery_revision, _battery_record())


func _reset_parts() -> void:
	super()
	controls_hint = ""
	_trunk_near = false
	_trip_start_msec = -1
	_battery_revision = 0
	_battery_synced = false
	_pending_result = {}
	_transmission_remaining = 0.0
	battery.reset_to_spawn()
	_receive_journey(false, {}, false, false)


func _publish_journey(has_refueled: bool, result: Dictionary, waiting := false) -> void:
	_receive_journey(has_refueled, result, waiting, map_collected)
	if not multiplayer.get_peers().is_empty():
		_receive_journey.rpc(has_refueled, result, waiting, map_collected)


@rpc("authority", "reliable")
func _receive_journey(has_refueled: bool, result: Dictionary, waiting: bool, has_map: bool) -> void:
	map_collected = has_map
	workshop_map.visible = not has_map
	refueled = has_refueled
	_result = result
	waiting_for_group = waiting
