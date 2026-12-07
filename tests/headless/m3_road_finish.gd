extends Node

const ROAD_TRIP := preload("res://scenes/level/first_road_trip.tscn")
const Yard := preload("res://scripts/level/road_trip_yard.gd")
const Navigation := preload("res://scripts/level/road_trip_navigation.gd")
const INSIDE_BOB := Vector3(3.5, 0.1, 167)
const INSIDE_LATE := Vector3(-3.5, 0.1, 165)
const OUTSIDE_BOB := Vector3(3.8, 0.1, 153.5)
const OUTSIDE_LATE := Vector3(3.8, 0.1, 156)

var _control: String
var _level: Node3D
var _yard: Yard
var _seats: VehicleSeats
var _local: Character

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var role := args[1]
	_control = args[2]
	_level = ROAD_TRIP.instantiate()
	_level.auto_start_dedicated_on_headless = role == "server"
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_yard = _level.get_node("WheelYard")
	_seats = _level.vehicle_seats
	if role == "server":
		if not await _run_host():
			return
	elif not await _run_client(role):
		return
	Network.leave_game()
	await _tree.process_frame
	_tree.quit()


func _run_host() -> bool:
	if not _check(multiplayer.multiplayer_peer is ENetMultiplayerPeer, "dedicated RoadTrip started"):
		return false
	print("SMOKE server-ready")
	if not await _wait(func(): return Network.players.size() == 2, "first two players registered"):
		return false
	_mark("join-late")
	if not await _wait(func(): return Network.players.size() == 3 and not Network.players.has(1), "no ghost host"):
		return false
	# The full journeys exercise service. Put this isolated test directly at the finish.
	var wheel: Yard.Wheel = _yard._parts[&"yard_wheel_01"]
	wheel.place(Yard.Wheel.Location.INSTALLED, _yard.socket.global_transform)
	_yard._publish_change(wheel)
	_yard._publish_journey(true, {})
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, Vector3(0, 0.56, 164)))
	_yard.battery.place(Yard.Carryable.Location.GROUND, Transform3D(Basis.IDENTITY, INSIDE_BOB + Vector3(0, 0.06, 0.8)))
	_yard._publish_battery()
	_mark("ready")
	if not await _hold_arrival_for_walkers():
		return false
	return await _verify_shared_finish()


func _verify_shared_finish() -> bool:
	if not await _wait(
		func(): return Network.players.size() == 2 and not _yard.waiting_for_group and not _yard.completed,
		"disconnect unlocks the panel without completing",
	):
		return false
	_mark("try-repeater")
	if not await _wait(_both_at_repeater, "two walkers reached the panel"):
		return false
	var revision := _yard._battery_revision
	_mark("press-together")
	if not await _wait(_yard.battery_installed, "the battery holder's installation was accepted"):
		return false
	if not _check(
		not _yard.completed and _yard._battery_revision == revision + 1,
		"one installation, no result during the transmission",
	):
		return false
	return await _verify_result(revision)


func _verify_result(revision: int) -> bool:
	if not await _wait(
		func(): return _yard.completed and _flag("alice-result") and _flag("bob-result"), "shared finish result"
	):
		return false
	var denied := int(_flag("alice-duplicate")) + int(_flag("bob-duplicate"))
	var host_result := JSON.stringify(_yard._result)
	if not _check(
		(
			denied == 1
			and _yard._battery_revision == revision + 1
			and host_result == FileAccess.get_file_as_string(_control.path_join("alice-result"))
			and host_result == FileAccess.get_file_as_string(_control.path_join("bob-result"))
		),
		"one completion, one rejected repeat, identical results",
	):
		return false
	_mark("result-confirmed")
	print("SMOKE dedicated | outside walker blocked use | disconnect unlocked | two requests, one result")
	return true


func _both_at_repeater() -> bool:
	var arrived := 0
	for peer in Network.players:
		var actor := _yard._actor(peer)
		if actor != null and _yard._check_repeater(actor) in [Yard.Result.OK, Yard.Result.REPEATER_BATTERY]:
			arrived += 1
	return arrived == 2


func _hold_arrival_for_walkers() -> bool:
	if not await _wait(
		func(): return _waiting_for("bob", INSIDE_BOB) and _waiting_for("late", OUTSIDE_LATE), "outside late peer"
	):
		return false
	_mark("exchange")
	if not await _wait(func(): return _waiting_for("bob", OUTSIDE_BOB), "Bob stepped outside first"):
		return false
	_mark("bob-outside")
	if not await _wait(
		func(): return _waiting_for("late", INSIDE_LATE), "outside Bob still blocks with late peer inside"
	):
		return false
	_mark("return")
	if not await _wait(func(): return _waiting_for("late", OUTSIDE_LATE), "late peer stepped outside first"):
		return false
	_mark("late-outside")
	return await _await_panel_refusal()


func _await_panel_refusal() -> bool:
	if not await _wait(func(): return _waiting_for("bob", INSIDE_BOB), "Bob returned on foot"):
		return false
	_mark("bob-returned")
	if not await _wait(func(): return _flag("blocked-at-panel") and _yard.waiting_for_group, "group blocks panel use"):
		return false
	_mark("disconnect")
	return true


func _waiting_for(nickname: String, point: Vector3) -> bool:
	for actor: Character in _level.players_container.get_children():
		if actor.nickname.text == nickname:
			return (
				not actor.is_in_vehicle
				and actor.global_position.distance_to(point) < 0.65
				and _yard.waiting_for_group
				and not _yard.completed
			)
	return false


func _run_client(role: String) -> bool:
	var menu: MainMenuUI = _level.main_menu
	menu.nick_input.text = role
	menu.address_input.text = "127.0.0.1:8080"
	menu.join_button.pressed.emit()
	if not await _wait(func(): return _flag("ready") and not menu.is_menu_visible(), "finish setup"):
		return false
	_local = _yard._actor(multiplayer.get_unique_id())
	if role == "alice" and not await _board_driver():
		return false
	if role == "late":
		return await _exchange_positions(false)
	if role == "bob" and not await _exchange_positions(true):
		return false
	if role == "bob" and not await _try_while_group_is_outside():
		return false
	return await _activate_together(role)


func _try_while_group_is_outside() -> bool:
	if not await _wait(func(): return _flag("bob-returned"), "host saw the returning walker"):
		return false
	if not await _wait(func(): return _yard.controls_hint == "R · Pegar bateria", "battery within reach for Bob"):
		return false
	_yard._request_battery.rpc_id(1, true, _yard._battery_revision)
	if not await _wait(func(): return _yard._holds_battery(multiplayer.get_unique_id()), "Bob holds battery"):
		return false
	_local.global_position = _panel_position("bob")
	if not await _wait(
		func(): return _yard.controls_hint == "R · Instalar bateria",
		"panel prompt visible",
	):
		return false
	# Submit after the host has received the new walking pose.
	await _tree.create_timer(0.35).timeout
	_yard._request_repeater.rpc_id(1)
	if not await _wait(
		func(): return _yard._notice == Yard.MESSAGES[Yard.Result.REPEATER_GROUP] and not _yard.completed,
		"host rejected a reachable request while someone is outside",
	):
		return false
	_mark("blocked-at-panel")
	return true


func _activate_together(role: String) -> bool:
	if not await _wait(func(): return _flag("try-repeater"), "host re-evaluated the group"):
		return false
	if role == "alice" and not await _leave_driver_seat():
		return false
	_local.global_position = _panel_position(role)
	if not await _wait(func(): return _flag("press-together"), "both walkers can activate"):
		return false
	_yard._request_repeater.rpc_id(1)
	var navigation: Navigation = _level.get_node("Navigation")
	if not await _wait(
		func(): return _yard.battery_installed() and navigation._heard_repeater and not _yard.completed,
		"broadcast is received before the result",
	):
		return false
	if not await _wait(
		func(): return _yard.completed and not _yard.waiting_for_group and _shows_result(),
		"shared arrival and caption",
	):
		return false
	await _tree.create_timer(0.35).timeout
	if _yard._notice in [Yard.MESSAGES[Yard.Result.REPEATER_COMPLETE], Yard.MESSAGES[Yard.Result.REPEATER_BATTERY]]:
		_mark(role + "-duplicate")
	_mark(role + "-result", JSON.stringify(_yard._result))
	return await _wait(func(): return _flag("result-confirmed"), "host verified completion was unique")


func _leave_driver_seat() -> bool:
	for _attempt in 8:
		_seats.request_exit()
		await _tree.create_timer(0.25).timeout
		if not _local.is_in_vehicle:
			return true
	return _check(false, "driver did not disembark in the final zone")


func _panel_position(role: String) -> Vector3:
	return _yard.repeater_panel.global_position + Vector3(0.8 if role == "alice" else -0.8, -0.85, -0.9)


func _exchange_positions(starts_inside: bool) -> bool:
	var outside := OUTSIDE_BOB if starts_inside else OUTSIDE_LATE
	var inside := INSIDE_BOB if starts_inside else INSIDE_LATE
	_local.global_position = inside if starts_inside else outside
	if not await _wait(func(): return _flag("exchange") and _shows_wait(), "contextual waiting notice"):
		return false
	if not starts_inside and not await _wait(func(): return _flag("bob-outside"), "Bob is outside"):
		return false
	_local.global_position = outside if starts_inside else inside
	if not await _wait(func(): return _flag("return"), "outside replacement held the arrival"):
		return false
	if starts_inside and not await _wait(func(): return _flag("late-outside"), "late peer is outside"):
		return false
	_local.global_position = inside if starts_inside else outside
	return starts_inside or await _wait(func(): return _flag("disconnect") and _shows_wait(), "leave while outside")


func _board_driver() -> bool:
	var anchor := _seats.anchors[VehicleSeats.DRIVER]
	if not await _wait(func(): return _seats.vehicle.global_position.z > 163.0, "finish pose replicated"):
		return false
	_local.global_position = anchor.global_position + Vector3(1, -0.5, 0)
	for _attempt in 16:
		if _local.is_in_vehicle:
			return true
		_seats.request_entry(VehicleSeats.DRIVER)
		await _tree.create_timer(0.25).timeout
	return _check(false, "driver could not board")


func _shows_wait() -> bool:
	var objective: Label = _level.get_node("Navigation/HUD/Objective/Text/Line")
	return _yard.waiting_for_group and "Aguardando o grupo" in objective.text and not _yard.completed


func _shows_result() -> bool:
	var objective: Label = _level.get_node("Navigation/HUD/Objective/Text/Line")
	var navigation: Navigation = _level.get_node("Navigation")
	return (
		objective.is_visible_in_tree()
		and "Tempo" in objective.text
		and "Roda" in objective.text
		and " L" not in objective.text
		and navigation._heard_repeater
		and navigation._caption.text == Navigation.REPEATER_MESSAGE
	)


func _mark(name: String, value := "ok") -> void:
	var file := FileAccess.open(_control.path_join(name), FileAccess.WRITE)
	file.store_string(value)


func _flag(name: String) -> bool:
	return FileAccess.file_exists(_control.path_join(name))


func _wait(predicate: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 9500
	while not predicate.call():
		if Time.get_ticks_msec() >= deadline:
			for actor: Character in _level.players_container.get_children():
				print(
					actor.nickname.text,
					" ",
					actor.global_position,
					" seat ",
					_seats.seat_of(actor.get_multiplayer_authority())
				)
			print("Finish waiting: ", _yard.waiting_for_group, " completed: ", _yard.completed)
			return _check(false, label)
		await _tree.physics_frame
	return true


func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("RoadTrip finish: " + label)
		_tree.quit(1)
	return ok
