extends Node3D

const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")

@export var use_local_input := true

@onready var _vehicle: Vehicle = $Vehicle
@onready var _camera: Camera3D = $Camera3D
@onready var _speed: Label = $HUD/Instructions/Rows/Speed


func _ready() -> void:
	_update_camera(1.0)


func _physics_process(_delta: float) -> void:
	if use_local_input:
		(
			_vehicle
			. set_drive_command(
				Input.get_axis("move_backward", "move_forward"),
				Input.get_action_strength("jump"),
				Input.get_axis("move_left", "move_right"),
			)
		)


func _process(delta: float) -> void:
	_update_camera(1.0 - exp(-7.0 * delta))
	_speed.text = "%d km/h" % roundi(_vehicle.linear_velocity.length() * 3.6)


func _update_camera(weight: float) -> void:
	var origin: Vector3 = _vehicle.global_position
	var forward: Vector3 = _vehicle.global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.01:
		forward = Vector3.MODEL_FRONT
	forward = forward.normalized()
	var desired := origin + Vector3.UP * 4.1 - forward * 7.3
	_camera.global_position = _camera.global_position.lerp(desired, weight)
	_camera.look_at(origin + Vector3.UP * 0.55 + forward * 3.2)
