extends Label

const FuelYard := preload("res://scripts/vehicles/fuel_yard.gd")

@export var seats: VehicleSeats
@export var yard: FuelYard


func _process(_delta: float) -> void:
	visible = (
		multiplayer.has_multiplayer_peer()
		and multiplayer.is_server()
		and seats.players.has_node("1")
		and not seats.get_parent().is_camera_input_blocked()
	)
	if not visible:
		return
	var car := seats.vehicle
	var tank := car.fuel_tank
	text = "Combustível · %s / %s L" % [_format_liters(tank.level_liters), _format_liters(tank.capacity_liters)]
	if tank.level_liters == 0.0:
		text += " · Tanque vazio"
	if not car.required_wheel_installed:
		text += " · Tração bloqueada: R1 vazio"
	elif tank.level_liters == 0.0:
		text += " · Sem tração"
	var location := "na mão" if yard.can.holder_peer == 1 else "no chão"
	text += "\nGalão %s · %s L    C pegar · X soltar · B abastecer" % [location, _format_liters(yard.can.level_liters)]
	if not yard.can_notice.is_empty():
		text += "\n" + yard.can_notice


func _format_liters(liters: float) -> String:
	if 0.0 < liters and liters < 0.01:
		return "< 0,01"
	return ("%.2f" % liters).replace(".", ",")
