extends Node

const ARENA := preload("res://scenes/level/level.tscn")
const ROAD_TRIP := preload("res://scenes/level/first_road_trip.tscn")
const SAMPLE_TICKS := 30
const TEST_POSITION := Vector3(-15.0, 0.2, 10.0)

var _player: Character


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var arena := ARENA.instantiate()
	var arena_player: Character = arena.player_scene.instantiate()
	var arena_profile := (
		is_equal_approx(arena_player.walk_speed, 6.0)
		and is_equal_approx(arena_player.sprint_speed, 10.0)
		and is_equal_approx(arena_player.jump_velocity, 7.5)
		and arena_player.allow_double_jump
	)
	arena_player.free()
	arena.free()
	if not _check(arena_profile, "arena still uses the template movement"):
		return

	var road := ROAD_TRIP.instantiate()
	road.auto_start_dedicated_on_headless = false
	get_tree().root.add_child(road)
	get_tree().current_scene = road
	road.main_menu.nick_input.text = "MovementTester"
	road.main_menu.host_button.pressed.emit()
	_player = road.players_container.get_node_or_null("1")
	if not _check(_player != null, "RoadTrip spawns a playable host character"):
		return
	_player.global_position = TEST_POSITION
	for _tick in 50:
		await get_tree().physics_frame
	if not _check(_player.is_on_floor(), "character landed in the garage yard"):
		return

	var walk: float = await _sample_speed(false)
	var sprint: float = await _sample_speed(true)
	if not _check(absf(walk - 3.0) < 0.15 and absf(sprint - 4.75) < 0.20, "walk and sprint use the RoadTrip speeds"):
		return

	var jump_height: float = await _sample_jump()
	if not _check(
		jump_height >= 0.50 and jump_height <= 0.70 and not _player.has_double_jumped and _player.is_on_floor(),
		"jump stays low and a second press in midair does not boost it",
	):
		return
	print(
		"PASS RoadTrip | walk %.2f m/s | sprint %.2f m/s | jump %.2f m | no double jump" % [walk, sprint, jump_height]
	)
	Network.leave_game()
	get_tree().quit(0)


func _sample_speed(running: bool) -> float:
	var start := _player.global_position
	if running:
		Input.action_press("shift")
	Input.action_press("move_forward")
	for _tick in SAMPLE_TICKS:
		await get_tree().physics_frame
	var offset := _player.global_position - start
	Input.action_release("move_forward")
	Input.action_release("shift")
	await get_tree().physics_frame
	return Vector2(offset.x, offset.z).length() * Engine.physics_ticks_per_second / SAMPLE_TICKS


func _sample_jump() -> float:
	var start_height := _player.global_position.y
	var peak := start_height
	Input.action_press("jump")
	for tick in 80:
		await get_tree().physics_frame
		peak = maxf(peak, _player.global_position.y)
		match tick:
			1, 13:
				Input.action_release("jump")
			11:
				Input.action_press("jump")
		if tick > 13 and _player.is_on_floor():
			break
	Input.action_release("jump")
	return peak - start_height


func _check(ok: bool, detail: String) -> bool:
	if not ok:
		push_error("RoadTrip movement: " + detail)
		get_tree().quit(1)
	return ok
