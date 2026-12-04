extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var silent_host := PacketPeerUDP.new()
	if silent_host.bind(8080, "127.0.0.1") != OK:
		_fail("could not bind the silent UDP endpoint")
		return

	var level = load("res://scenes/level/level.tscn").instantiate()
	level.auto_start_dedicated_on_headless = false
	root.add_child(level)
	var menu: MainMenuUI = level.get_node("MainMenuUI")
	var address_starts_empty := menu.address_input.text.is_empty()
	menu.join_button.pressed.emit()
	if not _check(
		address_starts_empty and menu.connection_status.visible and not menu.join_button.disabled,
		"Join starts without the client's own address and asks for a host",
	):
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
