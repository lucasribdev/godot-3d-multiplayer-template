extends Label

@export var seats: VehicleSeats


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
	text = "Combustível · %.2f / %.2f L" % [tank.level_liters, tank.capacity_liters]
	if tank.level_liters <= 0.0:
		text += " · Tanque vazio"
	if not car.required_wheel_installed:
		text += " · Tração bloqueada: R1 vazio"
	elif tank.level_liters <= 0.0:
		text += " · Sem tração"
