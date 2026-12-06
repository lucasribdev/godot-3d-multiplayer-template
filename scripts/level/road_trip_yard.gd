extends "res://scripts/vehicles/fuel_yard.gd"

const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")
const SLICK_WHEEL_ID := &"roadtrip_slick"
const SLICK_DIRT_SPEED := 3.2

@export var finish_marker: Marker3D

var refueled := false
var waiting_for_group := false
var completed: bool:
	get:
		return not _result.is_empty()

var _trip_start_msec := -1
var _result: Dictionary = {}


func _accepts_key(key: Key) -> bool:
	return key == KEY_R or key == KEY_X


func _perform_key(actor: Character, key: Key) -> void:
	var peer := actor.get_multiplayer_authority()
	if key == KEY_X or _held(peer) != null:
		super(actor, key)
	elif _holds_can(peer):
		_submit_can_action(CanAction.REFUEL)
	else:
		_interact_with_nearest(actor)


func _nearest_interactable(actor: Character) -> Carryable:
	var target: Carryable
	var closest_distance := INF
	for piece: Carryable in [can] + _parts.values():
		if piece.location == Carryable.Location.HAND:
			continue
		var point := socket.global_position if piece.location == Carryable.Location.INSTALLED else piece.global_position
		var distance := actor.global_position.distance_squared_to(point)
		if distance < closest_distance and _in_reach(actor, point):
			target = piece
			closest_distance = distance
	return target


func _interact_with_nearest(actor: Character) -> void:
	var target := _nearest_interactable(actor)
	if target == can:
		_submit_can_action(CanAction.PICK_UP)
	elif target != null:
		var wheel := target as Wheel
		var action := Action.REMOVE if wheel.location == Carryable.Location.INSTALLED else Action.PICK_UP
		_submit_action(action, wheel.piece_id)
	else:
		_receive_result(Result.OUT_OF_REACH)


func _update_interaction_hint() -> void:
	controls_hint = ""
	if not fuel_state_ready() or not (multiplayer.is_server() or _has_snapshot):
		return
	var peer := multiplayer.get_unique_id()
	var actor := _actor(peer)
	var level := get_parent()
	if actor == null or actor.is_in_vehicle or level.is_camera_input_blocked() or level.main_menu.is_menu_visible():
		return
	var wheel := _held(peer)
	if wheel != null:
		if not seats.is_parked():
			return
		controls_hint = "X · Soltar roda"
		if _installed() == null and wheel.fit == SLOT_FIT and _in_reach(actor, socket.global_position):
			controls_hint = "R · Instalar roda %s    %s" % [wheel.variant_name, controls_hint]
	elif _holds_can(peer):
		controls_hint = "X · Soltar galão"
		var tank := seats.vehicle.fuel_tank
		if (
			can.level_liters > 0.0
			and tank.level_liters < tank.capacity_liters
			and seats.is_parked()
			and _in_reach(actor, filler.global_position)
		):
			controls_hint = "R · Abastecer    " + controls_hint
	else:
		var target := _nearest_interactable(actor)
		if target == can:
			controls_hint = "R · Pegar galão"
		elif target is Wheel and seats.is_parked():
			var action := "Remover" if target.location == Carryable.Location.INSTALLED else "Pegar"
			controls_hint = "R · %s roda %s" % [action, target.variant_name]


func _in_reach(actor: Character, point: Vector3) -> bool:
	if not super(actor, point):
		return false
	var from := actor.global_position + Vector3.UP * 0.45
	var query := PhysicsRayQueryParameters3D.create(from, point, WORLD_LAYER)
	query.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _refuel(actor: Character) -> CanResult:
	var result := super(actor)
	if result == CanResult.OK and not refueled:
		_publish_journey(true, {})
	return result


func _refresh_socket() -> void:
	super()
	var wheel := _installed()
	seats.vehicle.slow_road_forward_speed = (
		SLICK_DIRT_SPEED if wheel != null and wheel.piece_id == SLICK_WHEEL_ID else Vehicle.FORWARD_SPEED
	)


func _recover_holders() -> void:
	super()
	for piece: Wheel in _parts.values():
		if piece.location == Wheel.Location.INSTALLED:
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


func _physics_process(delta: float) -> void:
	super(delta)
	_update_interaction_hint()
	if not multiplayer.multiplayer_peer is ENetMultiplayerPeer or not multiplayer.is_server() or completed:
		return
	if _trip_start_msec < 0:
		_trip_start_msec = Time.get_ticks_msec()
	var wheel := _installed()
	var parked_at_finish := (
		refueled
		and wheel != null
		and seats.vehicle.required_wheel_installed
		and seats.occupant(VehicleSeats.DRIVER) != 0
		and seats.is_parked()
		and _in_finish_zone(seats.vehicle.global_position)
	)
	if parked_at_finish and _group_at_finish():
		_publish_journey(
			true,
			{
				"elapsed_msec": Time.get_ticks_msec() - _trip_start_msec,
				"fuel_liters": seats.vehicle.fuel_tank.level_liters,
				"wheel": wheel.variant_name,
			},
		)
	elif waiting_for_group != parked_at_finish:
		_publish_journey(refueled, {}, parked_at_finish)


func _in_finish_zone(point: Vector3) -> bool:
	var offset := finish_marker.to_local(point)
	return absf(offset.x) <= 4.8 and offset.y >= 0.0 and offset.y <= 2.0 and offset.z >= 0.0 and offset.z <= 11.0


func _group_at_finish() -> bool:
	for peer in Network.players:
		if seats.seat_of(peer) != VehicleSeats.ON_FOOT:
			continue
		var actor := _actor(peer)
		if not is_instance_valid(actor) or actor.is_queued_for_deletion() or not _in_finish_zone(actor.global_position):
			return false
	return true


func objective_text(show_fuel_amount: bool) -> String:
	var car := seats.vehicle
	if completed:
		return _format_result(show_fuel_amount)
	if waiting_for_group:
		return "Aguardando o grupo\nEmbarque ou venha para a área depois do marco."
	if car.fuel_tank.level_liters <= 0.0:
		return "Tanque vazio. Use o galão se estiver ao alcance ou volte ao menu para recomeçar."
	if not car.required_wheel_installed:
		return "Instale a roda dianteira direita."
	if not refueled:
		return "Vá ao posto e abasteça a perua."
	return "Siga pelo asfalto ou pela terra e pare depois do marco."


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
		"Viagem concluída\nTempo  %02d:%02d%s\nRoda  %s\nEsc · Voltar ao menu"
		% [minutes, seconds % 60, fuel_line, _result.wheel]
	)


func _send_joining_state(peer: int, info: Dictionary) -> void:
	super(peer, info)
	if multiplayer.is_server() and peer != 1:
		_receive_journey.rpc_id(peer, refueled, _result, waiting_for_group)


func _reset_parts() -> void:
	super()
	controls_hint = ""
	_trip_start_msec = -1
	_receive_journey(false, {}, false)


func _publish_journey(has_refueled: bool, result: Dictionary, waiting := false) -> void:
	_receive_journey(has_refueled, result, waiting)
	if not multiplayer.get_peers().is_empty():
		_receive_journey.rpc(has_refueled, result, waiting)


@rpc("authority", "reliable")
func _receive_journey(has_refueled: bool, result: Dictionary, waiting: bool) -> void:
	refueled = has_refueled
	_result = result
	waiting_for_group = waiting
