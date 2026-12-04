extends "res://scripts/vehicles/wheel_yard.gd"

enum CanAction { PICK_UP, DROP, REFUEL }
enum CanResult {
	OK, HOST_ONLY, ON_FOOT, MOVING, OUT_OF_REACH, WRONG_STATE, HAND_FULL, NO_DROP, TANK_FULL, CAN_EMPTY, TOO_SMALL
}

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
}

const FuelCan := preload("res://scripts/vehicles/fuel_can.gd")

@export var filler: Marker3D

var can_notice := ""
var _can_notice_until := 0

@onready var can: FuelCan = $FuelCan


func _reset_parts() -> void:
	super()
	can.reset_to_spawn()
	can_notice = ""
	_can_notice_until = 0


func _hand_full(peer: int) -> bool:
	return _holds_can(peer) or super(peer)


func _holds_can(peer: int) -> bool:
	return can.location == Carryable.Location.HAND and can.holder_peer == peer


func _accepts_key(key: Key) -> bool:
	return super(key) or key == KEY_C or key == KEY_B


func _perform_key(actor: Character, key: Key) -> void:
	if multiplayer.is_server():
		match key:
			KEY_C:
				_report_can_action(actor, CanAction.PICK_UP)
				return
			KEY_B:
				_report_can_action(actor, CanAction.REFUEL)
				return
			KEY_X:
				if _holds_can(actor.get_multiplayer_authority()):
					_report_can_action(actor, CanAction.DROP)
					return
	if key != KEY_C and key != KEY_B:
		super(actor, key)


func _report_can_action(actor: Character, action: CanAction) -> void:
	var result := apply_can_action(actor, action)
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
	if action == CanAction.PICK_UP:
		return _pick_up_can(actor, peer)
	if not _holds_can(peer):
		return CanResult.WRONG_STATE
	if action == CanAction.REFUEL:
		return _refuel(actor)
	return _drop_can(actor) if action == CanAction.DROP else CanResult.WRONG_STATE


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


func _process(delta: float) -> void:
	super(delta)
	var local_host := not multiplayer.has_multiplayer_peer() or multiplayer.is_server()
	if can.visible != local_host:
		can.visible = local_host
		can.collision_layer = 4 if local_host and can.location == Carryable.Location.GROUND else 0
	if not local_host:
		return
	if can.location == Carryable.Location.HAND:
		var holder := _actor(can.holder_peer)
		if is_instance_valid(holder):
			can.global_transform = _grip_pose(holder)
	if Time.get_ticks_msec() >= _can_notice_until:
		can_notice = ""
