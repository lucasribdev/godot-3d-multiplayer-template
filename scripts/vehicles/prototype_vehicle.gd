extends VehicleBody3D

const FORWARD_FORCE := 1050.0
const REVERSE_FORCE := 450.0
const FORWARD_SPEED := 11.0
const REVERSE_SPEED := 4.0
const BRAKE_FORCE := 28.0
const MAX_STEER := 0.49
const SHIFT_SPEED := 0.65
const ROAD_EDGE_BLEND := 2.0
const FuelTank := preload("res://scripts/vehicles/vehicle_fuel_tank.gd")

@export var slow_road: CSGPolygon3D

# The M0 vehicle is complete by default. The modular yard controls this gate.
var required_wheel_installed := true:
	set(value):
		required_wheel_installed = value
		if not value:
			set_drive_command(0.0, 1.0, 0.0)

var slow_road_forward_speed := FORWARD_SPEED

var _traction_wheels: Array[VehicleWheel3D] = []

@onready var fuel_tank := get_node_or_null("FuelTank") as FuelTank


func _ready() -> void:
	set_physics_process(fuel_tank != null)
	if fuel_tank != null:
		for child in get_children():
			if child is VehicleWheel3D:
				_traction_wheels.append(child)
	set_drive_command(0.0, 1.0, 0.0)


func _physics_process(delta: float) -> void:
	# Seat commands (-10) and wheel changes (-5) apply before the vehicle's step.
	if engine_force == 0.0 or freeze or not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	for wheel in _traction_wheels:
		if wheel.use_as_traction and wheel.is_in_contact():
			var force_limit := FORWARD_FORCE if engine_force > 0.0 else REVERSE_FORCE
			fuel_tank.consume_propulsion(delta, absf(engine_force) / force_limit)
			break
	if fuel_tank.level_liters <= 0.0:
		engine_force = 0.0


## Apply before each physics step. Brake takes precedence and positive steer turns right.
## A zero command coasts. An opposing throttle brakes before changing direction.
func set_drive_command(throttle: float, brake: float, steer: float) -> void:
	if not required_wheel_installed:
		engine_force = 0.0
		self.brake = BRAKE_FORCE
		steering = 0.0
		return
	throttle = clampf(throttle, -1.0, 1.0)
	var brake_amount := clampf(brake, 0.0, 1.0)
	var forward_speed := linear_velocity.dot(global_transform.basis.z)
	var speed_limit := _forward_speed_at_position() if throttle > 0.0 else REVERSE_SPEED
	var force_limit := FORWARD_FORCE if throttle >= 0.0 else REVERSE_FORCE
	var speed_in_drive_direction := forward_speed * signf(throttle)
	var traction := 1.0 - smoothstep(speed_limit * 0.7, speed_limit, speed_in_drive_direction)

	if speed_in_drive_direction < -SHIFT_SPEED:
		brake_amount = maxf(brake_amount, absf(throttle))

	self.brake = brake_amount * BRAKE_FORCE
	var can_apply_power := brake_amount == 0.0 and (fuel_tank == null or fuel_tank.level_liters > 0.0)
	engine_force = throttle * force_limit * traction if can_apply_power else 0.0
	var steering_scale := lerpf(1.0, 0.58, minf(absf(forward_speed) / FORWARD_SPEED, 1.0))
	steering = -clampf(steer, -1.0, 1.0) * MAX_STEER * steering_scale


func _forward_speed_at_position() -> float:
	if slow_road == null or slow_road_forward_speed >= FORWARD_SPEED:
		return FORWARD_SPEED
	var local := slow_road.to_local(global_position)
	var point := Vector2(local.x, local.y)
	var polygon := slow_road.polygon
	if not Geometry2D.is_point_in_polygon(point, polygon):
		return FORWARD_SPEED
	var distance := ROAD_EDGE_BLEND
	for index in polygon.size():
		var closest := Geometry2D.get_closest_point_to_segment(
			point, polygon[index], polygon[(index + 1) % polygon.size()]
		)
		distance = minf(distance, point.distance_to(closest))
	return lerpf(FORWARD_SPEED, slow_road_forward_speed, smoothstep(0.0, ROAD_EDGE_BLEND, distance))
