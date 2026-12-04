extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not _check_endpoints():
		return
	await _run_menu()


func _check_endpoints() -> bool:
	var network := root.get_node("Network")
	var valid := {
		"127.0.0.1": {"address": "127.0.0.1", "port": 8080},
		" 127.0.0.1:28080 ": {"address": "127.0.0.1", "port": 28080},
		"road-trip.example": {"address": "road-trip.example", "port": 8080},
		"road-trip.example.:65535": {"address": "road-trip.example.", "port": 65535},
		"localhost:1": {"address": "localhost", "port": 1},
	}
	for input: String in valid:
		if not _check(network.parse_join_endpoint(input) == valid[input], "valid endpoint: " + input):
			return false
	var invalid := [
		"",
		" ",
		":28080",
		"127.0.0.1:",
		"127.0.0.1:0",
		"127.0.0.1:65536",
		"127.0.0.1:+8080",
		"127.0.0.1:-8080",
		"127.0.0.1:80ab",
		"127.0.0.1: 8080",
		"127.0.0.1:80:90",
		"http://127.0.0.1:8080",
		"bad host:8080",
		"bad/host",
		"-bad.example",
		"256.0.0.1",
		"::1",
	]
	for input: String in invalid:
		if not _check(network.parse_join_endpoint(input).is_empty(), "invalid endpoint: " + input):
			return false
	print("PASS Join parser accepts default and alternate ports and rejects malformed endpoints")
	return true


func _run_menu() -> void:
	var silent_host := PacketPeerUDP.new()
	if silent_host.bind(8080, "127.0.0.1") != OK:
		_fail("could not bind the silent UDP endpoint")
		return

	var level = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	level.auto_start_dedicated_on_headless = false
	root.add_child(level)
	var menu: MainMenuUI = level.get_node("MainMenuUI")
	if not _check_invalid_menu_input(menu):
		return

	menu.address_input.text = "127.0.0.1"
	menu.join_button.pressed.emit()
	if not _check(
		menu.is_menu_visible() and menu.join_button.disabled and menu.cancel_join_button.visible,
		"pending connection keeps its status and cancel button visible",
	):
		return

	var deadline := Time.get_ticks_msec() + 18000
	while menu.join_button.disabled and Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
	if not _check(
		(
			root.multiplayer.multiplayer_peer == null
			and not menu.join_button.disabled
			and not menu.cancel_join_button.visible
			and menu.connection_status.text == "The host did not respond in time."
			and silent_host.get_available_packet_count() > 0
		),
		"client sends UDP and timeout closes the attempt and lets the user retry",
	):
		return
	print("PASS Join sent UDP and the silent endpoint returned the menu with a timeout")

	menu.join_button.pressed.emit()
	if not _check(menu.cancel_join_button.visible, "retry started"):
		return
	menu.cancel_join_button.pressed.emit()
	if not _check(
		root.multiplayer.multiplayer_peer == null and menu.connection_status.text == "Connection cancelled.",
		"cancel closes the retry and keeps the menu usable",
	):
		return
	print("PASS Join retry and cancel")
	silent_host.close()
	await _probe_host(menu)


func _check_invalid_menu_input(menu: MainMenuUI) -> bool:
	var address_starts_empty := menu.address_input.text.is_empty()
	menu.join_button.pressed.emit()
	if not _check(
		address_starts_empty and menu.connection_status.visible and not menu.join_button.disabled,
		"Join starts without the client's own address and asks for a host",
	):
		return false
	menu.address_input.text = "127.0.0.1:65536"
	menu.join_button.pressed.emit()
	return _check(
		(
			not (root.multiplayer.multiplayer_peer is ENetMultiplayerPeer)
			and not menu.join_button.disabled
			and "1–65535" in menu.connection_status.text
		),
		"invalid UDP port leaves Join available with actionable feedback",
	)


func _probe_host(menu: MainMenuUI) -> void:
	menu.host_button.pressed.emit()
	var network := root.get_node("Network")
	var timer: Timer = network._host_packet_timer
	if not _check(not menu.is_menu_visible() and not timer.is_stopped(), "host is listening"):
		return

	var sender := PacketPeerUDP.new()
	if not _check(
		sender.connect_to_host("127.0.0.1", 8080) == OK and sender.put_packet("diagnostic".to_utf8_buffer()) == OK,
		"raw UDP datagram sent to the host",
	):
		return
	await create_timer(1.0).timeout
	if not _check(
		timer.is_stopped() and root.multiplayer.get_peers().is_empty(), "UDP arrival detected before ENet join"
	):
		return
	network.leave_game()
	print("PASS Host detects traffic independently of player registration")
	quit()


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_fail(message)
	return condition


func _fail(message: String) -> void:
	push_error("Join menu: " + message)
	quit(1)
