extends VehicleBody3D

const FORWARD_FORCE := 1050.0
const REVERSE_FORCE := 450.0
const FORWARD_SPEED := 11.0
const REVERSE_SPEED := 4.0
const BRAKE_FORCE := 28.0
const MAX_STEER := 0.49
const SHIFT_SPEED := 0.65

# The M0 vehicle is complete by default. The modular yard controls this gate.
var required_wheel_installed := true:
	set(value):
		required_wheel_installed = value
		if not value:
			set_drive_command(0.0, 1.0, 0.0)


func _ready() -> void:
	set_drive_command(0.0, 1.0, 0.0)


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
	var speed_limit := FORWARD_SPEED if throttle >= 0.0 else REVERSE_SPEED
	var force_limit := FORWARD_FORCE if throttle >= 0.0 else REVERSE_FORCE
	var speed_in_drive_direction := forward_speed * signf(throttle)
	var traction := 1.0 - smoothstep(speed_limit * 0.7, speed_limit, speed_in_drive_direction)

	if speed_in_drive_direction < -SHIFT_SPEED:
		brake_amount = maxf(brake_amount, absf(throttle))

	self.brake = brake_amount * BRAKE_FORCE
	engine_force = throttle * force_limit * traction if brake_amount == 0.0 else 0.0
	var steering_scale := lerpf(1.0, 0.58, minf(absf(forward_speed) / FORWARD_SPEED, 1.0))
	steering = -clampf(steer, -1.0, 1.0) * MAX_STEER * steering_scale
