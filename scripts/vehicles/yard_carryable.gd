extends StaticBody3D

enum Location { GROUND, HAND, INSTALLED, STOWED }

@export var piece_id: StringName

var location := Location.GROUND
var holder_peer := 0
var stored_slot := -1
var spawn_pose: Transform3D

@onready var carry_shape: CollisionShape3D = $CollisionShape3D


func _ready() -> void:
	spawn_pose = global_transform


func place(next: Location, pose: Transform3D, holder := 0) -> void:
	location = next
	holder_peer = holder
	stored_slot = -1
	global_transform = pose
	collision_layer = 4 if next == Location.GROUND else 0
	reset_physics_interpolation()


func stow(slot_index: int, pose: Transform3D) -> void:
	place(Location.STOWED, pose)
	stored_slot = slot_index


func reset_to_spawn() -> void:
	place(Location.GROUND, spawn_pose)


func cargo_basis() -> Basis:
	return Basis.IDENTITY


func cargo_label() -> String:
	return name


## Horizontal bounding radius and half-height of an upright object.
func ground_extents() -> Vector2:
	var box := carry_shape.shape as BoxShape3D
	return Vector2(Vector2(box.size.x, box.size.z).length(), box.size.y) * 0.5
