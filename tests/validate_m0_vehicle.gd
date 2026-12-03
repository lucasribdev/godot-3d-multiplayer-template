extends SceneTree

const COURSE := preload("res://scenes/tests/m0_vehicle_course.tscn")
const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")
const TARGET_SPEEDS := [3.8, 4.5, 5.2]
const WAYPOINTS := [
	Vector2(0, 6),
	Vector2(0, 12),
	Vector2(1.2, 16.5),
	Vector2(4.5, 19.8),
	Vector2(9, 21),
	Vector2(18, 21),
	Vector2(26, 21),
	Vector2(34, 21),
	Vector2(41, 21),
]


func _initialize() -> void:
	_validate.call_deferred()


func _validate() -> void:
	for target_speed: float in TARGET_SPEEDS:
		var course := COURSE.instantiate()
		course.use_local_input = false
		root.add_child(course)
		var passed := await _traverse(course, target_speed)
		course.queue_free()
		await process_frame
		if not passed:
			quit(1)
			return
	print("PASS three traversals without rollover, stalling or rescue")
	quit(0)


func _traverse(course: Node3D, target_speed: float) -> bool:
	var vehicle: Vehicle = course.get_node("Vehicle")
	var ramp := course.get_node("GroundGeometry/Ramp")
	if not _check_command(vehicle):
		return false

	for tick in 35:
		await physics_frame

	var waypoint := 0
	var lowest_upright := 1.0
	var ramp_wheels: Dictionary[StringName, bool] = {}
	var start := vehicle.global_position
	for tick in 1800:
		var position := vehicle.global_position
		var heading := vehicle.global_basis.z
		var planar := Vector2(position.x, position.z)
		var upright := vehicle.global_basis.y.dot(Vector3.UP)
		lowest_upright = minf(lowest_upright, upright)
		if upright < 0.65 or position.y < 0.0:
			return _fail("unstable during traversal", vehicle)
		for child in vehicle.get_children():
			if child is VehicleWheel3D and child.get_contact_body() == ramp:
				ramp_wheels[child.name] = true
		if planar.distance_to(WAYPOINTS[waypoint]) < 2.65 and waypoint < WAYPOINTS.size() - 1:
			waypoint += 1
		if position.x >= 39.0:
			if (
				waypoint != WAYPOINTS.size() - 1
				or ramp_wheels.size() != 4
				or position.y - start.y < 1.05
				or absf(position.z - 21.0) > 2.2
				or heading.x < 0.90
			):
				return _fail("missed waypoints, ramp contact or finish", vehicle)
			return await _brake_and_reverse(vehicle, target_speed, lowest_upright)
		var world_target := Vector3(WAYPOINTS[waypoint].x, position.y, WAYPOINTS[waypoint].y)
		var local_target := vehicle.to_local(world_target)
		var steer := -atan2(local_target.x, local_target.z) * 3.1
		var speed := vehicle.linear_velocity.dot(heading)
		vehicle.set_drive_command(clampf((target_speed - speed) * 0.8, 0.0, 1.0), 0.0, steer)
		await physics_frame

	return _fail("route timed out at waypoint %d, ramp wheels %s" % [waypoint, ramp_wheels], vehicle)


func _check_command(vehicle: Vehicle) -> bool:
	var wheels := vehicle.find_children("*", "VehicleWheel3D", false)
	if wheels.size() != 4:
		return _fail("expected four wheels", vehicle)

	vehicle.set_drive_command(1.0, 1.0, 1.0)
	if vehicle.engine_force != 0.0 or vehicle.brake <= 0.0 or vehicle.steering >= 0.0:
		return _fail("expected brake priority and positive command turning right", vehicle)
	vehicle.set_drive_command(0.0, 1.0, 0.0)
	return true


func _brake_and_reverse(vehicle: Vehicle, target_speed: float, lowest_upright: float) -> bool:
	var brake_start := vehicle.global_position
	var brake_speed := vehicle.linear_velocity.length()
	if brake_speed < 3.0:
		return _fail("vehicle entered brake zone below 3 m/s", vehicle)

	vehicle.set_drive_command(0.0, 1.0, 0.0)
	for tick in 90:
		await physics_frame
		if vehicle.global_basis.y.dot(Vector3.UP) < 0.65:
			return _fail("unstable under braking", vehicle)

	var stopped := vehicle.global_position
	var stopping_distance := brake_start.distance_to(stopped)
	if vehicle.linear_velocity.length() > 0.20 or stopping_distance > 5.0:
		return _fail("braking did not stop within 5 m and 1.5 s", vehicle)

	vehicle.set_drive_command(-0.65, 0.0, 0.0)
	for tick in 75:
		await physics_frame
	var reverse_distance := stopped.x - vehicle.global_position.x
	if reverse_distance < 0.75 or vehicle.linear_velocity.dot(vehicle.global_basis.z) > -0.5:
		return _fail("expected reverse travel from rest", vehicle)

	print(
		(
			"PASS %.1f m/s target | all wheels on ramp | brake %.2f m/s to rest in %.2f m | reverse %.2f m | upright ≥ %.3f"
			% [target_speed, brake_speed, stopping_distance, reverse_distance, lowest_upright]
		)
	)
	return true


func _fail(message: String, vehicle: Vehicle) -> bool:
	push_error(
		(
			"%s | position %s | velocity %s | forward %s | upright %.3f"
			% [
				message,
				vehicle.global_position,
				vehicle.linear_velocity,
				vehicle.global_basis.z,
				vehicle.global_basis.y.dot(Vector3.UP),
			]
		)
	)
	return false
