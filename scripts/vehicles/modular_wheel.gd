extends "res://scripts/vehicles/yard_carryable.gd"

@export var fit: StringName = &"m0_wheel"
@export var variant_name := "Aderente"
@export_range(0.1, 10.5) var tire_grip := 3.0

@export_range(0.1, 10.5) var loose_grip := 3.0
@export var initial_slot := -1

var installed_slot := -1


func place(next: Location, pose: Transform3D, holder := 0) -> void:
	super(next, pose, holder)
	installed_slot = 0 if next == Location.INSTALLED else -1


func mount(slot_index: int, pose: Transform3D) -> void:
	place(Location.INSTALLED, pose)
	installed_slot = slot_index


func cargo_basis() -> Basis:
	return Basis(Vector3.UP, PI * 0.5)


func cargo_label() -> String:
	return variant_name


func ground_extents() -> Vector2:
	var tire := carry_shape.shape as CylinderShape3D
	return Vector2(Vector2(tire.radius, tire.height * 0.5).length(), tire.radius)
