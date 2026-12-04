extends StaticBody3D

enum Location { GROUND, HAND, INSTALLED }

@export var piece_id: StringName
@export var fit: StringName = &"m0_wheel"
@export var variant_name := "Aderente"
@export_range(0.1, 10.5) var tire_grip := 3.0

var location := Location.GROUND
var holder_peer := 0
var spawn_pose: Transform3D

@onready var wheel_shape: CollisionShape3D = $CollisionShape3D


func _ready() -> void:
	spawn_pose = global_transform


func place(next: Location, pose: Transform3D, holder := 0) -> void:
	location = next
	holder_peer = holder
	global_transform = pose
	collision_layer = 4 if next == Location.GROUND else 0
	reset_physics_interpolation()


func reset_to_spawn() -> void:
	place(Location.GROUND, spawn_pose)
