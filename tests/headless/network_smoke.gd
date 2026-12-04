extends SceneTree

const ALICE := "SmokeAlice"
const BOB := "SmokeBob"
const PHASE_TIMEOUT_MS := 12000

var network
var control_dir: String
var session_ended := false
var join_confirmed := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] not in ["server", "alice", "bob"]:
		_fail("Expected a role and control directory")
		return
	control_dir = args[1]
	network = root.get_node("Network")
	network.server_disconnected.connect(func(): session_ended = true)
	network.join_succeeded.connect(func(): join_confirmed = true)
	if args[0] == "server":
		await _server()
	else:
		await _client(args[0] == "alice")


func _server() -> void:
	network.start_host("SmokeServer", "blue", true)
	if not _check(
		root.multiplayer.multiplayer_peer != null and root.multiplayer.is_server(), "Could not open the ENet server"
	):
		return
	_report("server-ready")
	if not await _wait_for(func(): return _has_players([ALICE]), "Alice registration"):
		return
	_report("alice-registered")
	if not await _wait_for(func(): return _has_players([ALICE, BOB]), "both registrations"):
		return
	if not _check(root.multiplayer.get_peers().size() == 2, "Expected two remote peers"):
		return
	_report("both-registered")
	if not await _wait_for(func(): return _has_players([ALICE]), "Bob removal"):
		return
	if not _check(root.multiplayer.get_peers().size() == 1, "Expected one remaining peer"):
		return
	_report("bob-removed")
	if await _wait_for(func(): return _control("stop-server"), "server stop"):
		_leave()


func _client(is_alice: bool) -> void:
	var nickname := ALICE if is_alice else BOB
	var skin := "blue" if is_alice else "green"
	if not _check(not network.join_game(nickname, skin, "127.0.0.1"), "Could not join"):
		return
	if not await _wait_for(func(): return join_confirmed and _has_players([ALICE, BOB]), "replicated registrations"):
		return
	var local_id := root.multiplayer.get_unique_id()
	if not _check(
		local_id != 1 and network.players.get(local_id, {}).get("nick") == nickname,
		"Local peer and replicated records do not agree"
	):
		return
	_report("both-replicated")
	if not is_alice:
		if await _wait_for(func(): return _control("bob-leave"), "Bob leave"):
			_leave()
		return
	if not await _wait_for(func(): return _has_players([ALICE]), "Bob removal on Alice"):
		return
	_report("bob-removed")
	if not await _wait_for(func(): return session_ended, "server disconnect on Alice"):
		return
	if _check(_session_is_clean(), "Client retained session data after server disconnect"):
		_report("server-disconnected")
		quit()


func _has_players(expected: Array) -> bool:
	var actual: Array = []
	for info in network.players.values():
		actual.append(info["nick"])
	actual.sort()
	return actual == expected


func _control(name: String) -> bool:
	return FileAccess.file_exists(control_dir.path_join(name))


func _session_is_clean() -> bool:
	return session_ended and network.players.is_empty() and root.multiplayer.multiplayer_peer == null


func _leave() -> void:
	network.leave_game()
	if _check(_session_is_clean(), "leave_game did not clear the local session"):
		_report("session-closed")
		quit()


func _wait_for(ready: Callable, description: String) -> bool:
	var deadline := Time.get_ticks_msec() + PHASE_TIMEOUT_MS
	while not ready.call():
		if Time.get_ticks_msec() >= deadline:
			_fail("Timed out waiting for " + description)
			return false
		await process_frame
	return true


func _report(event: String) -> void:
	print("SMOKE ", event)


func _check(condition: bool, error: String) -> bool:
	if not condition:
		_fail(error)
	return condition


func _fail(error: String) -> void:
	push_error("SMOKE: " + error)
	quit(1)
