class_name SpringArmCharacter
extends Node3D

signal perspective_changed(first_person: bool)

const MOUSE_SENSIBILITY: float = 0.005

@export_category("Objects")
@export var _spring_arm: SpringArm3D = null
@export var _first_person_anchor: Node3D = null

@export_category("Camera Perspective")
@export_range(0.0, 10.0, 0.05) var third_person_distance := 5.0
@export_range(0.0, 1.0, 0.05) var first_person_distance := 0.0
@export_range(0.0, 3.0, 0.05) var third_person_height := 2.0
@export_range(1.0, 179.0, 1.0) var third_person_fov := 75.0
@export_range(1.0, 179.0, 1.0) var first_person_fov := 90.0

var is_first_person := false
var _yaw := 0.0
var _pitch := 0.0
var _seat: Marker3D
var _previous_perspective := false
var _cabin_yaw := 0.0
var _cabin_pitch := 0.0

@onready var _camera: Camera3D = _spring_arm.get_node_or_null("Camera3D") as Camera3D


func _ready() -> void:
	_yaw = rotation.y
	_pitch = _spring_arm.rotation.x if _spring_arm else 0.0
	_apply_axis_lock()
	_apply_perspective()


func _process(_delta: float) -> void:
	_apply_axis_lock()
	if is_first_person and not is_instance_valid(_seat) and _spring_arm and _first_person_anchor:
		_spring_arm.global_position = _first_person_anchor.global_position


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return

	var current_scene := get_tree().get_current_scene()
	if current_scene and current_scene.has_method("is_camera_input_blocked"):
		if current_scene.is_camera_input_blocked():
			return

	if event.is_action_pressed("toggle_camera"):
		_set_perspective(not is_first_person)
		get_viewport().set_input_as_handled()
		return

	if not (event is InputEventMouseMotion):
		return
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return

	if is_first_person and is_instance_valid(_seat):
		_cabin_yaw = clampf(_cabin_yaw - event.relative.x * MOUSE_SENSIBILITY, -PI / 2.0, PI / 2.0)
		_cabin_pitch = clampf(_cabin_pitch - event.relative.y * MOUSE_SENSIBILITY, -PI / 6.0, PI / 8.0)
	else:
		_yaw = wrapf(_yaw - event.relative.x * MOUSE_SENSIBILITY, -PI, PI)
		_pitch = clampf(_pitch - event.relative.y * MOUSE_SENSIBILITY, -PI / 4.0, PI / 24.0)
	_apply_axis_lock()


func set_vehicle_view(anchor: Marker3D) -> void:
	if anchor == null:
		_seat = null
		_set_perspective(_previous_perspective)
		return
	var entering := not is_instance_valid(_seat)
	_seat = anchor
	if entering:
		_previous_perspective = is_first_person
		_cabin_yaw = 0.0
		_cabin_pitch = 0.0
		_set_perspective(true)


func _set_perspective(first_person: bool) -> void:
	is_first_person = first_person
	_apply_perspective()
	_apply_axis_lock()
	perspective_changed.emit(is_first_person)


func _apply_axis_lock() -> void:
	if is_first_person and is_instance_valid(_seat) and _spring_arm:
		var look := Basis(Vector3.UP, PI + _cabin_yaw) * Basis(Vector3.RIGHT, _cabin_pitch)
		var eye := _seat.to_global(Vector3(0.0, 0.86, 0.02))
		_spring_arm.global_transform = Transform3D(_seat.global_basis.orthonormalized() * look, eye)
		return
	rotation = Vector3(0.0, _yaw, 0.0)
	if _spring_arm:
		_spring_arm.rotation = Vector3(_pitch, 0.0, 0.0)
	if _camera:
		_camera.rotation = Vector3.ZERO


func _apply_perspective() -> void:
	if not _spring_arm:
		return
	if is_first_person:
		_spring_arm.spring_length = first_person_distance
		if not is_instance_valid(_seat) and _first_person_anchor:
			_spring_arm.global_position = _first_person_anchor.global_position
		if _camera:
			_camera.fov = first_person_fov
	else:
		_spring_arm.spring_length = third_person_distance
		_spring_arm.position = Vector3(0.0, third_person_height, 0.0)
		if _camera:
			_camera.fov = third_person_fov
