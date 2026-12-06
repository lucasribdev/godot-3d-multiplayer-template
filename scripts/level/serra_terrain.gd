@tool
extends StaticBody3D

const HALF_LANE := 3.4

@export var centerline: PackedVector3Array
@export var ridge_heights: PackedFloat32Array
@export var mud: Material
@export var grass: Material

var footprint: PackedVector2Array


func _ready() -> void:
	assert(centerline.size() >= 2 and ridge_heights.size() == centerline.size())
	var right_edge := PackedVector2Array()
	var rows: Array[PackedVector3Array] = []
	for index in centerline.size():
		var center := centerline[index]
		var left := center + Vector3.LEFT * HALF_LANE
		var right := center + Vector3.RIGHT * HALF_LANE
		footprint.append(Vector2(left.x, left.z))
		right_edge.append(Vector2(right.x, right.z))
		(
			rows
			. append(
				PackedVector3Array(
					[
						Vector3(left.x - 6.5, -0.08, center.z),
						left,
						right,
						Vector3(right.x + 6.5, ridge_heights[index], center.z),
						Vector3(16.0, -0.08, center.z),
					]
				)
			)
		)
	right_edge.reverse()
	footprint.append_array(right_edge)

	var mesh := ArrayMesh.new()
	_add_surface(mesh, rows, [1], mud)
	_add_surface(mesh, rows, [0, 2, 3], grass)
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	add_child(visual)
	var solid := CollisionShape3D.new()
	solid.shape = mesh.create_trimesh_shape()
	add_child(solid)


func _add_surface(mesh: ArrayMesh, rows: Array[PackedVector3Array], columns: Array[int], material: Material) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(material)
	for row in rows.size() - 1:
		for column in columns:
			var near_left := rows[row][column]
			var near_right := rows[row][column + 1]
			var far_left := rows[row + 1][column]
			var far_right := rows[row + 1][column + 1]
			for vertex: Vector3 in [near_left, near_right, far_left, near_right, far_right, far_left]:
				surface.add_vertex(vertex)
	surface.index()
	surface.generate_normals()
	surface.commit(mesh)
