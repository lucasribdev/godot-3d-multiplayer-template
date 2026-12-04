extends Node

const COURSE := "res://scenes/tests/m1_wheel_comparison.tscn"
const Yard := preload("res://scripts/vehicles/wheel_yard.gd")
const Wheel := preload("res://scripts/vehicles/modular_wheel.gd")
const BLUE := &"yard_wheel_01"
const ORANGE := &"yard_wheel_02"
const ACCEL_TICKS := 96
const TURN_TICKS := 70
const BRAKE_TICKS := 150

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var first := await _trial(BLUE)
	var second := await _trial(ORANGE)
	if first.is_empty() or second.is_empty():
		_tree.quit(1)
		return
	var difference := absf(first.lateral - second.lateral)
	if difference < 0.25:
		push_error("Same-input comparison did not reach a lateral difference of 0.25 m: %.3f m" % difference)
		_tree.quit(1)
		return
	print("PASS same input A/B; lateral difference %.3f m" % difference)
	_tree.quit()


func _trial(piece_id: StringName) -> Dictionary:
	var course := (load(COURSE) as PackedScene).instantiate()
	_tree.root.add_child(course)
	_tree.current_scene = course
	course._on_host_pressed("M1Compare", "blue")
	var yard: Yard = course.get_node("WheelYard")
	var player := yard.seats.players.get_node_or_null("1") as Character
	if piece_id == BLUE and "window" in OS.get_cmdline_user_args() and player != null:
		player.global_position = Vector3(-4.45, 2.30, 4.0)
		player._spring_arm_offset._pitch = -0.32
		print("A/B parts ready for window capture")
		await _tree.create_timer(8.0).timeout
	for tick in 65:
		await _tree.physics_frame
	var mounted := _install(yard, player, piece_id)
	var result: Dictionary = {}
	if mounted != null and await _board(yard, player):
		result = await _drive(yard, mounted, course.get_node("ComparisonPatch"))
	_tree.root.get_node("Network").leave_game()
	course.queue_free()
	await _tree.process_frame
	return result


func _install(yard: Yard, player: Character, piece_id: StringName) -> Wheel:
	var piece: Wheel = yard._parts.get(piece_id)
	if (
		player == null
		or piece == null
		or yard._parts.size() != 2
		or piece.fit != Yard.SLOT_FIT
		or not yard.seats.is_parked()
	):
		push_error("A/B setup failed for %s" % piece_id)
		return null
	player.global_position = piece.global_position + Vector3(-0.9, -0.37, 0)
	if yard.apply_action(player, Yard.Action.PICK_UP, piece_id) != Yard.Result.OK:
		push_error("A/B pickup failed")
		return null
	player.global_position = yard.seats.vehicle.to_global(Vector3(-1.75, -0.34, 1.12))
	if (
		yard.apply_action(player, Yard.Action.INSTALL, piece_id) != Yard.Result.OK
		or not is_equal_approx(yard.socket.wheel_friction_slip, piece.tire_grip)
	):
		push_error("R1 did not apply the installed variant's grip")
		return null
	return piece


func _board(yard: Yard, player: Character) -> bool:
	player.global_position = yard.seats.vehicle.to_global(Vector3(1.45, -0.34, 0.65))
	yard.seats.request_entry(0)
	for tick in 4:
		await _tree.physics_frame
	if yard.seats.occupant(0) != 1:
		push_error("A/B driver did not reach the seat")
		return false
	return true


func _drive(yard: Yard, piece: Wheel, patch: StaticBody3D) -> Dictionary:
	var car := yard.seats.vehicle
	var start := car.global_position
	var minimum_up := 1.0
	var touched_patch := false
	var turn_end := start
	Input.action_press("move_forward", 0.8)
	for tick in ACCEL_TICKS + TURN_TICKS + BRAKE_TICKS:
		if tick == ACCEL_TICKS:
			Input.action_press("move_left", 0.72)
		elif tick == ACCEL_TICKS + TURN_TICKS:
			turn_end = car.global_position
			Input.action_release("move_left")
			Input.action_release("move_forward")
			Input.action_press("jump")
		await _tree.physics_frame
		minimum_up = minf(minimum_up, car.global_basis.y.dot(Vector3.UP))
		touched_patch = touched_patch or yard.socket.get_contact_body() == patch
	Input.action_release("jump")
	var finish := car.global_position - start
	var lateral := (turn_end - start).x
	print(
		(
			"AB %s | grip %.2f | lateral %.3f m | finish (%.3f, %.3f) m | min up %.3f | patch %s | speed %.3f"
			% [
				piece.variant_name,
				piece.tire_grip,
				lateral,
				finish.x,
				finish.z,
				minimum_up,
				touched_patch,
				car.linear_velocity.length()
			]
		)
	)
	if not touched_patch or minimum_up < 0.90 or finish.z < 15.5 or absf(finish.x) > 11.5 or not yard.seats.is_parked():
		push_error("A/B course, stability or brake condition failed for %s" % piece.variant_name)
		return {}
	return {"lateral": lateral}
