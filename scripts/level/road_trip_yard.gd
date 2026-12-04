extends "res://scripts/vehicles/fuel_yard.gd"

@export var finish_marker: Marker3D

var refueled := false
var completed := false

@onready var _objective: Label = $JourneyHUD/Objective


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
		_publish_journey(true, false)
	return result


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
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server() or completed:
		return
	if not refueled or not seats.vehicle.required_wheel_installed or seats.occupant(VehicleSeats.DRIVER) == 0:
		return
	var offset := finish_marker.to_local(seats.vehicle.global_position)
	if seats.is_parked() and absf(offset.x) <= 4.8 and offset.y >= 0.0 and offset.y <= 2.0:
		if offset.z >= 0.0 and offset.z <= 11.0:
			_publish_journey(true, true)


func _process(delta: float) -> void:
	super(delta)
	_objective.visible = (
		fuel_state_ready()
		and _actor(multiplayer.get_unique_id()) != null
		and not get_parent().is_camera_input_blocked()
	)
	if not _objective.visible:
		return
	var car := seats.vehicle
	if completed:
		_objective.text = "Viagem concluída · ESC → menu para recomeçar"
	elif car.fuel_tank.level_liters <= 0.0:
		_objective.text = "Tanque vazio · use o galão se estiver ao alcance ou volte ao menu para recomeçar"
	elif not car.required_wheel_installed:
		_objective.text = "Instale a roda dianteira direita · R"
	elif not refueled:
		_objective.text = "Vá ao posto, pegue o galão e abasteça"
	else:
		_objective.text = "Siga pelo asfalto ou pela terra e pare depois do marco"


func _send_joining_state(peer: int, info: Dictionary) -> void:
	super(peer, info)
	if multiplayer.is_server() and peer != 1:
		_receive_journey.rpc_id(peer, refueled, completed)


func _reset_parts() -> void:
	super()
	_receive_journey(false, false)


func _publish_journey(has_refueled: bool, has_completed: bool) -> void:
	_receive_journey(has_refueled, has_completed)
	if not multiplayer.get_peers().is_empty():
		_receive_journey.rpc(has_refueled, has_completed)


@rpc("authority", "reliable")
func _receive_journey(has_refueled: bool, has_completed: bool) -> void:
	refueled = has_refueled
	completed = has_completed
