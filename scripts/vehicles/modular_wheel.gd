extends "res://scripts/vehicles/yard_carryable.gd"

@export var fit: StringName = &"m0_wheel"
@export var variant_name := "Aderente"
@export_range(0.1, 10.5) var tire_grip := 3.0


func ground_extents() -> Vector2:
	var tire := carry_shape.shape as CylinderShape3D
	return Vector2(Vector2(tire.radius, tire.height * 0.5).length(), tire.radius)
