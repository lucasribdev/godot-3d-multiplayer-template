extends Node

const RoadTrip := preload("res://scenes/level/first_road_trip.tscn")
const Yard := preload("res://scripts/level/road_trip_yard.gd")
const ASPHALT := &"yard_wheel_01"
const TERRAIN := &"roadtrip_station_terrain_1"
const MAIN_CAN := &"yard_fuel_can_01"
const RESERVE := &"roadtrip_reserve_can"
const BATTERY := &"roadtrip_repeater_battery"
const PAIRS := [[ASPHALT, TERRAIN], [ASPHALT, MAIN_CAN], [MAIN_CAN, TERRAIN], [MAIN_CAN, RESERVE]]

var _level: Node3D
var _yard: Yard
var _seats: VehicleSeats
var _role: String
var _control: String
var _local: Character
var _peer: int

@onready var _tree := get_tree()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_role = args[1] if args.size() == 3 else "solo"
	_control = args[2] if args.size() == 3 else ""
	_level = RoadTrip.instantiate()
	_level.auto_start_dedicated_on_headless = false
	_tree.root.add_child(_level)
	_tree.current_scene = _level
	_yard = _level.get_node("WheelYard")
	_seats = _yard.seats
	var menu: MainMenuUI = _level.main_menu
	menu.nick_input.text = _role
	var host := _role == "solo" or _role == "server"
	if host:
		menu.host_button.pressed.emit()
		print("SMOKE server-ready")
	else:
		menu.address_input.text = "127.0.0.1"
		menu.join_button.pressed.emit()
	if not await _wait(func(): return not menu.is_menu_visible() and _yard.fuel_state_ready(), "session ready"):
		return
	_peer = multiplayer.get_unique_id()
	_local = _yard._actor(_peer)
	var passed: bool
	var battery_case := args.size() == 3 and args[0] == "battery_duo"
	match _role:
		"solo":
			passed = await _run_solo()
		"server":
			passed = await _battery_host() if battery_case else await _run_host()
		"alice":
			passed = await _battery_client() if battery_case else await _run_client()
		"late":
			passed = await _battery_late() if battery_case else await _run_late()
	if passed:
		await _close_session(host)


func _close_session(host: bool) -> void:
	# Clients already acknowledged the final state. Let the host close the
	# session before they exit so ENet can finish its final packets.
	if host:
		Network.leave_game()
	elif not await _wait(func(): return not multiplayer.has_multiplayer_peer(), "host closed the cargo session"):
		return
	await _tree.process_frame
	_tree.quit()


func _run_solo() -> bool:
	var reserve := _piece(RESERVE) as Yard.FuelCan
	var fuel := _yard.can.level_liters + reserve.level_liters
	if not _check(is_equal_approx(fuel, 0.80), "authored fill stayed at 0.80 L total"):
		return false
	if not await _park_in_garage():
		return false
	for pair in PAIRS:
		if not await _solo_pair(pair):
			return false
	if not await _test_full_trunk() or not await _refuel_from_reserve():
		return false
	print("PASS solo | 4 pairings, independent removal, both cans, full rejection, hands free")
	return true


func _solo_pair(pair: Array) -> bool:
	for slot in 2:
		if not await _pick(pair[slot]) or not await _stow(slot, pair[slot]):
			return false
	if not _check(
		_slots_are(pair) and _cargo_attached() and _volumes_intact(), "both stored items are visible and collision-free"
	):
		return false
	if not await _take(1, pair[1]) or not _check(_slots_are([pair[0], &""]), "taking #2 leaves #1"):
		return false
	if not await _drop(pair[1]) or not await _take(0, pair[0]) or not await _drop(pair[0]):
		return false
	return _check(_slots_are([&"", &""]), "both slots empty after individual withdrawal")


func _test_full_trunk() -> bool:
	for slot in 2:
		if not await _pick(PAIRS[0][slot]) or not await _stow(slot, PAIRS[0][slot]):
			return false
	if not await _pick(RESERVE):
		return false
	_at_trunk(0)
	await _key(KEY_H)
	if not _check(
		(
			_yard._cargo_in_hand(_peer) == _piece(RESERVE)
			and _slots_are(PAIRS[0])
			and _yard._notice == Yard.MESSAGES[Yard.Result.TRUNK_FULL]
		),
		"full trunk keeps the original item in the hand",
	):
		return false
	return await _check_driver_blocked()


func _refuel_from_reserve() -> bool:
	var reserve := _piece(RESERVE) as Yard.FuelCan
	var before := _seats.vehicle.fuel_tank.level_liters
	var amount := reserve.level_liters
	var primary := _yard.can.level_liters
	_local.global_position = _yard.filler.global_position + Vector3(-0.9, -0.25, 0)
	await _key(KEY_R)
	return _check(
		(
			reserve.level_liters < 0.000001
			and is_equal_approx(_yard.can.level_liters, primary)
			and is_equal_approx(_seats.vehicle.fuel_tank.level_liters, before + amount)
		),
		"the tank receives only the reserve held in hand",
	)


func _check_driver_blocked() -> bool:
	_local.global_position = _seats.vehicle.to_global(Vector3(1.65, -0.34, 0.66))
	_seats.request_entry(0)
	return await _wait(
		func(): return _seats.occupant(0) == 0 and "antes de dirigir" in _seats.recent_notice(),
		"the driver seat rejects a hand-held item",
	)


func _run_host() -> bool:
	if not await _wait(func(): return Network.players.size() == 2, "remote client registered"):
		return false
	if not await _park_in_garage():
		return false
	for index in PAIRS.size():
		if not await _host_pair(index):
			return false
	if not await _host_race():
		return false
	if not await _drive_and_recover():
		return false
	_mark("late-cargo", JSON.stringify(_cargo_record()))
	_mark("join-late")
	return await _wait(func(): return _flag("late-confirmed"), "late client got both slots and volumes")


func _host_pair(index: int) -> bool:
	var pair: Array = PAIRS[index]
	if not await _pick(pair[0]) or not await _stow(0, pair[0]):
		return false
	_mark("stow-%d" % index)
	if not await _wait(func(): return _flag("seen-%d" % index) and _slots_are(pair), "both replicas agree on the pair"):
		return false
	if not await _take(0, pair[0]) or not _check(_slots_are([&"", pair[1]]), "host removes only slot 1"):
		return false
	if not await _drop(pair[0]):
		return false
	_mark("take-%d" % index)
	return await _wait(
		func(): return _flag("cleared-%d" % index) and _slots_are([&"", &""]),
		"client removes only slot 2",
	)


func _run_client() -> bool:
	for index in PAIRS.size():
		if not await _client_pair(index):
			return false
	if not await _client_race():
		return false
	if not await _wait(
		func(): return _flag("moved") and _seats.vehicle.global_position.z > 2.0 and _cargo_attached(),
		"cargo follows the moving wagon",
		true,
	):
		return false
	_mark("movement-confirmed")
	if not await _wait(
		func(): return _flag("recovered") and _seats.vehicle.global_position.z < 5.0 and _cargo_attached(),
		"cargo follows the recovered wagon",
	):
		return false
	_mark("recovery-confirmed")
	return await _wait(func(): return _flag("late-confirmed"), "late client completed")


func _client_pair(index: int) -> bool:
	var pair: Array = PAIRS[index]
	if not await _wait(
		func(): return _flag("stow-%d" % index) and _slot_id(0) == pair[0],
		"host stored slot 1",
	):
		return false
	if not await _pick(pair[1]) or not await _stow(1, pair[1]):
		return false
	if not await _wait(
		func(): return _slots_are(pair) and _cargo_attached() and _volumes_intact(),
		"remote sees both IDs, volumes and attached poses after the replicated update",
	):
		return false
	_mark("seen-%d" % index)
	if not await _wait(func(): return _flag("take-%d" % index) and _slots_are([&"", pair[1]]), "slot 2 kept its ID"):
		return false
	if not await _take(1, pair[1]) or not await _drop(pair[1]):
		return false
	_mark("cleared-%d" % index)
	return true


func _host_race() -> bool:
	if not await _pick(TERRAIN) or not await _stow(0, TERRAIN) or not await _pick(MAIN_CAN):
		return false
	_at_trunk(0)
	_mark("race-prepare")
	if not await _wait(func(): return _flag("race-client-ready"), "both peers hold different cans"):
		return false
	_mark("race-go")
	_submit_last_slot(MAIN_CAN)
	if not await _wait(
		func(): return _flag("race-client-sent") and _trunk_valid_after_race() and _received_refusal_if_holding(),
		"one slot winner",
	):
		return false
	_mark("race-record", JSON.stringify(_cargo_record()))
	if not await _wait(func(): return _flag("race-confirmed"), "client saw the winner, loser, and both volumes"):
		return false
	print("SMOKE trunk | four pairings | one slot winner | loser kept original can | ", _cargo_record())
	if _yard._held_can(_peer) != null:
		if not await _check_driver_blocked() or not await _drop(MAIN_CAN):
			return false
	return true


func _client_race() -> bool:
	if not await _wait(func(): return _flag("race-prepare"), "last-slot setup") or not await _pick(RESERVE):
		return false
	_at_trunk(1)
	await _settle_position()
	_mark("race-client-ready")
	if not await _wait(func(): return _flag("race-go"), "both submit for slot 2"):
		return false
	_submit_last_slot(RESERVE)
	_mark("race-client-sent")
	if not await _wait(func(): return _flag("race-record"), "host recorded contested state"):
		return false
	var expected := FileAccess.get_file_as_string(_control.path_join("race-record"))
	if not await _wait(
		func(): return JSON.stringify(_cargo_record()) == expected and _received_refusal_if_holding(),
		"contested snapshot matches host and rejected attempt keeps the held item",
	):
		return false
	_mark("race-confirmed")
	return true


func _received_refusal_if_holding() -> bool:
	return _yard._held_can(_peer) == null or _yard._notice == Yard.MESSAGES[Yard.Result.TRUNK_FULL]


func _submit_last_slot(id: StringName) -> void:
	var revision := _yard._trunk_version(_piece(id))
	if multiplayer.is_server():
		_yard._enqueue_trunk(_peer, id, true, revision, 1)
	else:
		_yard._request_trunk.rpc_id(1, id, true, revision, 1)


func _trunk_valid_after_race() -> bool:
	var stored := _yard._trunk_item(1) as Yard.FuelCan
	if stored == null:
		return false
	var primary_won := stored == _yard.can
	var loser := _piece(RESERVE if primary_won else MAIN_CAN) as Yard.FuelCan
	return (
		_yard._trunk_item(0) == _piece(TERRAIN)
		and stored.holder_peer == 0
		and loser.location == Yard.Carryable.Location.HAND
		and (loser.holder_peer > 1 if primary_won else loser.holder_peer == 1)
		and _volumes_intact()
	)


func _volumes_intact() -> bool:
	return (
		is_equal_approx(_yard.can.level_liters, 0.76)
		and is_equal_approx((_piece(RESERVE) as Yard.FuelCan).level_liters, 0.04)
	)


func _drive_and_recover() -> bool:
	if not await _pick(ASPHALT):
		return false
	var car := _seats.vehicle
	_local.global_position = car.to_global(Vector3(-1.75, -0.34, 1.12))
	await _key(KEY_R)
	if not await _wait(func(): return car.required_wheel_installed, "R1 restored for driving"):
		return false
	_local.global_position = car.to_global(Vector3(1.65, -0.34, 0.66))
	_seats.request_entry(0)
	if not await _wait(func(): return _seats.occupant(0) == 1, "free hands allow driver entry"):
		return false
	Input.action_press("move_forward")
	var moved := await _wait(
		func(): return car.global_position.z > 3.0 and _cargo_attached(),
		"host drove with both items",
		true,
	)
	var seen := false
	if moved:
		_mark("moved")
		seen = await _wait(func(): return _flag("movement-confirmed"), "client confirmed motion")
	Input.action_release("move_forward")
	if not seen:
		return false
	return await _recover_cargo()


func _recover_cargo() -> bool:
	var before := _cargo_record()
	var epoch := _seats._drive._pose_epoch
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, Vector3(0, -10, 190)))
	if not await _wait(
		func():
			return (
				_seats._drive._pose_epoch > epoch + 1
				and not _local.is_in_vehicle
				and _cargo_attached()
				and _cargo_record() == before
			),
		"recovered cargo kept both IDs, states, and volumes",
	):
		return false
	_mark("recovered")
	if not await _wait(func(): return _flag("recovery-confirmed"), "client confirmed recovery"):
		return false
	print("SMOKE movement and recovery | same attached cargo and volumes")
	return true


func _run_late() -> bool:
	var expected := FileAccess.get_file_as_string(_control.path_join("late-cargo"))
	if not await _wait(
		func(): return JSON.stringify(_cargo_record()) == expected and _cargo_attached(),
		"joining snapshot contains both slots, poses, and both can volumes",
	):
		return false
	print("SMOKE late join | ", expected)
	_mark("late-confirmed")
	return true


func _battery_host() -> bool:
	if not await _stage_battery_test() or not await _contest_battery_as_host():
		return false
	if not await _test_battery_full() or not await _clear_space_for_battery():
		return false
	_mark("battery-stowed")
	if not await _wait(
		func(): return _flag("battery-withdrawn") and _yard.battery.holder_peer > 1, "client withdrew the same battery"
	):
		return false
	_mark("battery-remote-holder-verified")
	if not await _wait(
		func(): return _flag("battery-restowed") and _slots_are([BATTERY, RESERVE]), "client returned it to slot 1"
	):
		return false
	if not await _finish_with_battery():
		return false
	_mark("join-late")
	return await _wait(func(): return _flag("battery-late-confirmed"), "late joining client sees battery at repeater")


func _stage_battery_test() -> bool:
	if not await _wait(func(): return Network.players.size() == 2, "client registered"):
		return false
	# Both branches drive to the house in the solo regression. Isolate the shared stop here.
	var wheel := _piece(ASPHALT) as Yard.Wheel
	wheel.mount(0, _yard.socket.global_transform)
	_yard._publish_change(wheel)
	_seats._drive.teleport(Transform3D(Basis.IDENTITY, Vector3(0, 0.56, 148.5)))
	if not await _wait(
		func(): return absf(_seats.vehicle.global_position.z - 148.5) < 1.0 and _seats.is_parked(),
		"wagon stopped at the common maintenance access",
	):
		return false
	# Isolate the cargo operations from the initial repositioning of the chassis.
	_seats.vehicle.freeze = true
	_seats.vehicle.linear_velocity = Vector3.ZERO
	_seats.vehicle.angular_velocity = Vector3.ZERO
	for slot in 2:
		var id := MAIN_CAN if slot == 0 else RESERVE
		if not await _pick(id) or not await _stow(slot, id):
			return false
	_local.global_position = _yard.battery.global_position + Vector3(-0.85, -0.12, -0.38)
	return true


func _contest_battery_as_host() -> bool:
	_mark("battery-ready")
	if not await _wait(_client_at_battery, "remote actor is in battery reach"):
		return false
	var revision := _yard._battery_revision
	_mark("battery-go")
	_yard._enqueue_battery(_peer, true, revision)
	if not await _wait(
		func(): return _flag("battery-client-attempt") and _yard.battery.holder_peer != 0,
		"the two battery requests were submitted",
	):
		return false
	if not _check(_yard._battery_revision == revision + 1, "one host accepted pickup for the only battery"):
		return false
	_mark("battery-winner", str(_yard.battery.holder_peer))
	if _yard._holds_battery(_peer):
		return await _wait(func(): return _flag("battery-client-refused"), "remote stale pickup did not duplicate it")
	if not await _wait(func(): return _flag("battery-released"), "winning client left the battery on safe ground"):
		return false
	return await _pick(BATTERY)


func _client_at_battery() -> bool:
	if not _flag("battery-contender"):
		return false
	for peer in multiplayer.get_peers():
		var actor := _yard._actor(peer)
		if actor != null and _yard._in_reach(actor, _yard.battery.global_position):
			return true
	return false


func _test_battery_full() -> bool:
	_at_trunk(0)
	await _settle_position()
	await _key(KEY_H)
	if not _check(
		(
			_yard._holds_battery(1)
			and _slots_are([MAIN_CAN, RESERVE])
			and _volumes_intact()
			and _yard._notice == Yard.MESSAGES[Yard.Result.TRUNK_FULL]
		),
		"full cargo refused the battery without replacing either can",
	):
		return false
	_mark("battery-full")
	if not await _wait(func(): return _flag("battery-full-confirmed"), "client sees both cans and the battery in hand"):
		return false
	return await _check_driver_blocked()


func _clear_space_for_battery() -> bool:
	if not await _leave_on_apron(BATTERY, Vector3(10.4, 0.12, 146.6)) or not await _take(0, MAIN_CAN):
		return false
	var set_down := Vector3(13.4, 0.12, 148.3)
	if not await _leave_on_apron(MAIN_CAN, set_down) or not await _pick(BATTERY) or not await _stow(0, BATTERY):
		return false
	if not await _pick(MAIN_CAN) or not await _leave_on_apron(MAIN_CAN, set_down):
		return false
	return _check(_slots_are([BATTERY, RESERVE]) and _volumes_intact(), "returned to recover the original can")


func _finish_with_battery() -> bool:
	_seats.vehicle.freeze = false
	await _tree.physics_frame
	_local.global_position = _seats.vehicle.to_global(Vector3(1.65, -0.34, 0.66))
	_seats.request_entry(0)
	if not await _wait(func(): return _seats.occupant(0) == _peer, "can drive after stowing the battery"):
		return false
	Input.action_press("move_forward")
	var arrived := await _wait(
		func(): return _seats.vehicle.global_position.z > 161.0 and _cargo_attached(),
		"vehicle reached the repeater with its battery",
		true,
	)
	Input.action_release("move_forward")
	Input.action_press("jump")
	var parked := await _wait(_seats.is_parked, "parked by the repeater")
	Input.action_release("jump")
	if not _check(
		arrived and parked and _slots_are([BATTERY, RESERVE]), "shared trip leaves the battery ready for #72"
	):
		return false
	print("SMOKE battery | single pickup winner | full refusal | reloaded and recovered can | delivered to repeater")
	_mark("battery-arrived")
	return true


func _battery_client() -> bool:
	if not await _contest_battery_as_client():
		return false
	if not await _wait(
		func():
			return (
				_flag("battery-full")
				and _slots_are([MAIN_CAN, RESERVE])
				and _yard._holds_battery(1)
				and _volumes_intact()
			),
		"client sees both original cans and the battery in the host's hand",
	):
		return false
	_mark("battery-full-confirmed")
	if not await _take_and_restore_battery():
		return false
	if not await _wait(_battery_at_repeater, "client sees battery at the repeater"):
		return false
	return await _wait(func(): return _flag("battery-late-confirmed"), "late join verified")


func _contest_battery_as_client() -> bool:
	if not await _wait(
		func(): return _flag("battery-ready") and _yard._battery_synced,
		"battery initial snapshot",
		false,
		13000,
	):
		return false
	_local.global_position = _yard.battery.global_position + Vector3(0.8, -0.12, -0.38)
	await _settle_position()
	_mark("battery-contender")
	var revision := _yard._battery_revision
	if not await _wait(func(): return _flag("battery-go"), "host and client contend"):
		return false
	_yard._request_battery.rpc_id(1, true, revision)
	_mark("battery-client-attempt")
	if not await _wait(func(): return _flag("battery-winner") and _yard.battery.holder_peer != 0, "winner replicated"):
		return false
	if _yard._holds_battery(_peer):
		if not await _leave_on_apron(BATTERY, Vector3(10.4, 0.12, 146.6)):
			return false
		_mark("battery-released")
	else:
		if not await _wait(
			func(): return _yard._notice == Yard.MESSAGES[Yard.Result.STALE], "duplicate request refused"
		):
			return false
		_mark("battery-client-refused")
	return true


func _take_and_restore_battery() -> bool:
	if not await _wait(
		func(): return _flag("battery-stowed") and _slots_are([BATTERY, RESERVE]), "battery arrived in slot 1"
	):
		return false
	if not await _take(0, BATTERY):
		return false
	_mark("battery-withdrawn")
	if not await _wait(func(): return _flag("battery-remote-holder-verified"), "host saw remote holder"):
		return false
	if not await _stow(0, BATTERY):
		return false
	_mark("battery-restowed")
	return true


func _battery_at_repeater() -> bool:
	return (
		_flag("battery-arrived")
		and _seats.vehicle.global_position.z > 159.5
		and _slots_are([BATTERY, RESERVE])
		and _volumes_intact()
		and _cargo_attached()
	)


func _battery_late() -> bool:
	if not await _wait(_battery_at_repeater, "late snapshot matches the delivered battery and original reserve"):
		return false
	_mark("battery-late-confirmed")
	print("SMOKE late join sees one battery in slot 1 and the reserve can in slot 2")
	return true


func _leave_on_apron(id: StringName, point: Vector3) -> bool:
	_local.global_position = point
	await _settle_position()
	await _key(KEY_X)
	var piece := _piece(id)
	return await _wait(
		func():
			return (
				piece.location == Yard.Carryable.Location.GROUND
				and piece.collision_layer == 4
				and piece.global_position.distance_to(point) < 1.6
			),
		"cargo can be left and retrieved from the apron",
	)


func _park_in_garage() -> bool:
	return await _wait(_seats.is_parked, "wagon parked in the garage")


func _piece(id: StringName) -> Yard.Carryable:
	return _yard._cargo.get(id)


func _pick(id: StringName) -> bool:
	var piece := _piece(id)
	if not await _wait(
		func(): return piece != null and piece.location == Yard.Carryable.Location.GROUND, "ground " + id
	):
		return false
	_local.global_position = piece.global_position + Vector3(-0.85, -0.12, 0)
	await _settle_position()
	await _key(KEY_R)
	return await _wait(func(): return _yard._cargo_in_hand(_peer) == piece, "R picks up " + id)


func _stow(slot: int, id: StringName) -> bool:
	_at_trunk(slot)
	await _settle_position()
	if not _check(_yard._nearest_cargo_slot(_local, true) == slot, "the expected space is selected for loading"):
		return false
	if multiplayer.is_server() and not await _wait(_seats.is_parked, "parked at loading"):
		return false
	await _key(KEY_H)
	return await _wait(func(): return _yard._trunk_item(slot) == _piece(id), "H loads " + id)


func _take(slot: int, id: StringName) -> bool:
	_at_trunk(slot)
	await _settle_position()
	if not _check(_yard._nearest_cargo_slot(_local, false) == slot, "the expected space is selected for unloading"):
		return false
	await _key(KEY_H)
	return await _wait(func(): return _yard._cargo_in_hand(_peer) == _piece(id), "H unloads " + id)


func _drop(id: StringName) -> bool:
	var index := [ASPHALT, TERRAIN, MAIN_CAN, RESERVE].find(id)
	_local.global_position = Vector3(-18.5, 0.12, 12.0 + 4.0 * index)
	await _settle_position()
	await _key(KEY_X)
	return await _wait(func(): return _piece(id).location == Yard.Carryable.Location.GROUND, "X drops " + id)


func _at_trunk(slot: int) -> void:
	var x := 0.78 if slot == 0 else -0.78
	_local.global_position = _seats.vehicle.to_global(Vector3(x, -0.33, -2.32))


func _slots_are(ids: Array) -> bool:
	return _slot_id(0) == ids[0] and _slot_id(1) == ids[1]


func _slot_id(slot: int) -> StringName:
	var piece := _yard._trunk_item(slot)
	return piece.piece_id if piece != null else &""


func _cargo_record() -> Dictionary:
	var record := {"slots": [str(_slot_id(0)), str(_slot_id(1))]}
	for id in [MAIN_CAN, RESERVE]:
		var item := _piece(id) as Yard.FuelCan
		record[str(id)] = [item.location, item.holder_peer, item.stored_slot, snappedf(item.level_liters, 0.000001)]
	return record


func _cargo_attached() -> bool:
	for slot in 2:
		var piece := _yard._trunk_item(slot)
		if piece == null or not piece.visible or piece.collision_layer != 0:
			return false
		var target := _yard._cargo_pose(piece, slot)
		if piece.global_position.distance_to(target.origin) > 0.04:
			return false
		if piece.global_basis.z.dot(target.basis.z) < 0.995:
			return false
	return true


func _settle_position() -> void:
	if _role != "solo":
		await _tree.create_timer(0.28).timeout
	else:
		await _tree.physics_frame


func _key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	await _tree.physics_frame
	await _tree.physics_frame
	await _tree.process_frame


func _mark(file: String, content := "ok") -> void:
	var handle := FileAccess.open(_control.path_join(file), FileAccess.WRITE)
	handle.store_string(content)
	handle.close()


func _flag(file: String) -> bool:
	return FileAccess.file_exists(_control.path_join(file))


func _wait(predicate: Callable, detail: String, after_display := false, timeout_ms := 6500) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not predicate.call():
		if Time.get_ticks_msec() >= deadline:
			print(
				"test checkpoint | vehicle=",
				_seats.vehicle.global_position,
				" attached=",
				_cargo_attached(),
				" cargo=",
				_cargo_record()
			)
			return _check(false, detail + " | " + _yard._notice + " | " + _yard.can_notice)
		if after_display:
			# The parked and moving cargo transforms follow the latest vehicle pose in _process.
			await _tree.create_timer(0.0).timeout
		else:
			await _tree.physics_frame
	return true


func _check(ok: bool, detail: String) -> bool:
	if not ok:
		push_error("Trunk %s: %s" % [_role, detail])
		_tree.quit(1)
	return ok
