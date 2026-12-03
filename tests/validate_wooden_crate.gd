extends SceneTree

const SCENE_PATH := "res://scenes/tests/wooden_crate_test.tscn"
const EXPECTED_MATERIALS := [
	"Crate_Iron",
	"Crate_Wood_Amber",
	"Crate_Wood_Brace",
	"Crate_Wood_Frame",
	"Crate_Wood_Honey",
	"Crate_Wood_Oak",
	"Crate_Wood_Shadow",
]

var _failed := false


func _initialize() -> void:
	_validate.call_deferred()


func _validate() -> void:
	var packed_scene := load(SCENE_PATH) as PackedScene
	if packed_scene == null:
		push_error("Could not load " + SCENE_PATH)
		quit(1)
		return

	var scene := packed_scene.instantiate()
	root.add_child(scene)
	var crate := scene.get_node("Crate") as StaticBody3D
	var model := crate.get_node("Model") as Node3D
	var floor_mesh := scene.get_node("Floor") as MeshInstance3D
	_check(crate.global_transform.is_equal_approx(Transform3D.IDENTITY), "crate transform")
	_check(model.transform.is_equal_approx(Transform3D.IDENTITY), "model instance transform")
	_check(is_zero_approx((floor_mesh.global_transform * floor_mesh.get_aabb()).end.y), "floor top")
	_check_mesh(model)

	var collider := crate.get_node("CollisionShape3D") as CollisionShape3D
	var shape := collider.shape as BoxShape3D
	_check(shape != null and shape.size.is_equal_approx(Vector3.ONE), "box shape size")
	_check(collider.position.is_equal_approx(Vector3(0, 0.5, 0)), "box center above the base")

	await physics_frame
	await physics_frame
	var space := crate.get_world_3d().direct_space_state
	var top := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0, 2, 0), Vector3(0, -1, 0)))
	var side := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(2, 0.5, 0), Vector3(0, 0.5, 0)))
	var above := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(2, 1.01, 0), Vector3(0, 1.01, 0)))
	_check_hit(top, crate, Vector3.UP, "top")
	_check_hit(side, crate, Vector3(0.5, 0.5, 0), "side")
	_check(above.is_empty(), "ray clears the top of the collider")

	quit(int(_failed))


func _check_mesh(model: Node3D) -> void:
	var meshes := model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		meshes.push_front(model)
	_check(meshes.size() == 1, "one imported mesh")
	if meshes.size() != 1:
		return

	var instance := meshes[0] as MeshInstance3D
	var bounds := instance.global_transform * instance.get_aabb()
	_check(bounds.size.is_equal_approx(Vector3.ONE), "mesh dimensions %s m" % bounds.size)
	_check(
		bounds.position.is_equal_approx(Vector3(-0.5, 0, -0.5)) and bounds.end.is_equal_approx(Vector3(0.5, 1, 0.5)),
		"mesh bounds %s to %s place the pivot at the center of the base" % [bounds.position, bounds.end]
	)
	_check(instance.mesh.get_faces().size() == 1764 * 3, "1764 mesh triangles")

	var material_names: Array[String] = []
	for index in instance.mesh.get_surface_count():
		var material := instance.get_active_material(index) as StandardMaterial3D
		_check(material != null, "surface %d has a standard material" % index)
		if material == null:
			continue
		material_names.append(material.resource_name)
		_check(material.albedo_texture == null, "%s has no albedo texture" % material.resource_name)
		if material.resource_name == "Crate_Iron":
			_check(is_equal_approx(material.metallic, 0.35), "iron metallic factor")
		else:
			_check(is_zero_approx(material.metallic), "wood metallic factor")
	material_names.sort()
	_check(material_names == EXPECTED_MATERIALS, "seven active materials %s" % [material_names])


func _check_hit(hit: Dictionary, crate: StaticBody3D, point: Vector3, face: String) -> void:
	var position: Vector3 = hit.get("position", Vector3.INF)
	_check(hit.get("collider") == crate and position.is_equal_approx(point), "%s hit at %s" % [face, position])


func _check(condition: bool, description: String) -> void:
	if condition:
		print("PASS ", description)
	else:
		_failed = true
		push_error("FAIL " + description)
