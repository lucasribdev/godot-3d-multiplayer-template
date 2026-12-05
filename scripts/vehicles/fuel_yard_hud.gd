extends Label

const FuelYard := preload("res://scripts/vehicles/fuel_yard.gd")

@export var seats: VehicleSeats
@export var yard: FuelYard
@export var controls_hint := "C pegar · X soltar · B abastecer"


func _process(_delta: float) -> void:
	visible = (
		yard.fuel_state_ready()
		and seats.players.has_node(str(multiplayer.get_unique_id()))
		and not seats.get_parent().is_camera_input_blocked()
	)
	if not visible:
		return
	var car := seats.vehicle
	var tank := car.fuel_tank
	text = "Combustível · %s / %s L" % [format_liters(tank.level_liters), format_liters(tank.capacity_liters)]
	if tank.level_liters == 0.0:
		text += " · Tanque vazio"
	if not car.required_wheel_installed:
		text += " · Tração bloqueada: R1 vazio"
	elif tank.level_liters == 0.0:
		text += " · Sem tração"
	var location := "no chão"
	if yard.can.holder_peer > 0:
		location = "na mão" if yard.can.holder_peer == multiplayer.get_unique_id() else "com outro jogador"
	text += "\nGalão %s · %s L" % [location, format_liters(yard.can.level_liters)]
	if not controls_hint.is_empty():
		text += "    " + controls_hint
	if not yard.can_notice.is_empty():
		text += "\n" + yard.can_notice


static func format_liters(liters: float) -> String:
	if 0.0 < liters and liters < 0.01:
		return "< 0,01"
	return ("%.2f" % liters).replace(".", ",")
