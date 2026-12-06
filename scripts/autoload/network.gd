extends Node

signal player_connected(peer_id, player_info)
signal server_disconnected
signal join_progress(message: String)
signal join_failed(message: String)
signal join_succeeded

enum JoinStage { IDLE, CONNECTING, REGISTERING }

const SERVER_ADDRESS: String = "127.0.0.1"
const SERVER_PORT: int = 8080
const MAX_PLAYERS: int = 4
const MAX_NICK_LENGTH := 24
const MAX_ADDRESS_LENGTH := 253
const JOIN_TIMEOUT_SECONDS := 15.0
const HOSTNAME_LABEL := "[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
const HOSTNAME_PATTERN := "^" + HOSTNAME_LABEL + "(?:\\." + HOSTNAME_LABEL + ")*\\.?$"

var players = {}
var player_info = {"nick": "host", "skin": Character.SkinColor.BLUE}
var _session_active := false
var _join_stage := JoinStage.IDLE
var _join_timer := Timer.new()
var _host_packet_timer := Timer.new()
var _hostname_pattern := RegEx.create_from_string(HOSTNAME_PATTERN)


func _ready() -> void:
	_join_timer.one_shot = true
	_join_timer.wait_time = JOIN_TIMEOUT_SECONDS
	_join_timer.timeout.connect(_on_join_timeout)
	add_child(_join_timer)
	_host_packet_timer.wait_time = 0.5
	_host_packet_timer.timeout.connect(_report_first_host_packet)
	add_child(_host_packet_timer)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.peer_disconnected.connect(_on_player_disconnected)
	multiplayer.peer_connected.connect(_on_player_connected)
	multiplayer.connected_to_server.connect(_on_connected_ok)


func start_host(nickname: String, skin_color_str: String, dedicated := false):
	var peer = ENetMultiplayerPeer.new()
	var error = peer.create_server(SERVER_PORT, MAX_PLAYERS if dedicated else MAX_PLAYERS - 1)
	if error:
		return error

	peer.host.compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	_session_active = true
	print("Multiplayer: host listening on UDP port %d." % peer.host.get_local_port())
	if OS.is_debug_build():
		_host_packet_timer.start()

	player_info["nick"] = sanitize_nickname(nickname, "Anfitrião " + str(multiplayer.get_unique_id()))
	player_info["skin"] = skin_str_to_e(skin_color_str)

	if dedicated:
		return

	players[1] = player_info
	player_connected.emit(1, player_info)


func join_game(nickname: String, skin_color_str: String, address := SERVER_ADDRESS, port := SERVER_PORT):
	address = sanitize_address(address)
	if address.is_empty() or port < 1 or port > 65535:
		return ERR_INVALID_PARAMETER

	var peer = ENetMultiplayerPeer.new()
	var error = peer.create_client(address, port)
	if error:
		return error

	peer.host.compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	_session_active = true

	player_info["nick"] = sanitize_nickname(nickname, "Jogador " + str(multiplayer.get_unique_id()))
	player_info["skin"] = skin_str_to_e(skin_color_str)
	_join_stage = JoinStage.CONNECTING
	_join_timer.start()
	print("Multiplayer: connecting over UDP port %d." % port)
	if OS.is_debug_build():
		var remote := peer.get_peer(1)
		print("Multiplayer: Join endpoint %s, UDP %d." % [remote.get_remote_address(), remote.get_remote_port()])
	join_progress.emit("Conectando ao anfitrião…")


func _on_connected_ok():
	_join_stage = JoinStage.REGISTERING
	_join_timer.start()
	print("Multiplayer: transport connected, waiting for player registration.")
	join_progress.emit("Conectado. Entrando na partida…")
	var peer_id = multiplayer.get_unique_id()
	players[peer_id] = player_info
	player_connected.emit(peer_id, player_info)
	_register_player.rpc_id(1, player_info)


func _on_player_connected(id):
	if not multiplayer.is_server():
		return
	print("Multiplayer: host accepted an ENet connection (peer %d)." % id)
	for peer_id in players:
		_sync_registered_player.rpc_id(id, peer_id, players[peer_id])


@rpc("any_peer", "reliable")
func _register_player(new_player_info):
	if not multiplayer.is_server():
		return
	if not (new_player_info is Dictionary):
		return
	var new_player_id = multiplayer.get_remote_sender_id()
	if new_player_id == 0:
		return
	if players.has(new_player_id):
		return
	var sanitized_info = sanitize_player_info(new_player_info, "Jogador " + str(new_player_id))
	players[new_player_id] = sanitized_info
	print("Multiplayer: host registered player (peer %d)." % new_player_id)
	player_connected.emit(new_player_id, sanitized_info)
	_sync_registered_player.rpc(new_player_id, sanitized_info)


func _on_player_disconnected(id):
	players.erase(id)


func _on_connection_failed():
	_fail_join("Não foi possível conectar ao anfitrião.")


func _on_server_disconnected():
	if _join_stage != JoinStage.IDLE:
		_fail_join("O anfitrião desconectou antes da sua entrada.")
		return
	_finish_session()


func leave_game() -> void:
	var peer := multiplayer.multiplayer_peer
	if peer:
		peer.close()
	_finish_session()


func _finish_session() -> void:
	var had_session := _session_active or multiplayer.multiplayer_peer != null or not players.is_empty()
	_session_active = false
	_join_timer.stop()
	_host_packet_timer.stop()
	_join_stage = JoinStage.IDLE
	multiplayer.multiplayer_peer = null
	players.clear()
	if had_session:
		server_disconnected.emit()


func _report_first_host_packet() -> void:
	var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if peer == null or peer.host == null:
		_host_packet_timer.stop()
		return
	var received := peer.host.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_PACKETS)
	if received > 0:
		var sent := peer.host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_PACKETS)
		print("Multiplayer: host received UDP traffic on the game socket (received=%d, sent=%d)." % [received, sent])
		_host_packet_timer.stop()


func _on_join_timeout() -> void:
	if OS.is_debug_build() and _join_stage != JoinStage.IDLE:
		var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		if peer != null and peer.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED:
			var sent := peer.host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_PACKETS)
			var received := peer.host.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_PACKETS)
			print("Multiplayer: Join UDP totals at timeout (sent=%d, received=%d)." % [sent, received])
	if _join_stage == JoinStage.CONNECTING:
		_fail_join("O anfitrião não respondeu a tempo.")
	elif _join_stage == JoinStage.REGISTERING:
		_fail_join("A conexão abriu, mas o anfitrião não registrou o jogador.")


func _fail_join(message: String) -> void:
	print("Multiplayer: ", message)
	leave_game()
	join_failed.emit(message)


func skin_str_to_e(s):
	match str(s).strip_edges().to_lower():
		"blue":
			return Character.SkinColor.BLUE
		"yellow":
			return Character.SkinColor.YELLOW
		"green":
			return Character.SkinColor.GREEN
		"red":
			return Character.SkinColor.RED
		_:
			return Character.SkinColor.BLUE


@rpc("authority", "reliable")
func _sync_registered_player(peer_id: int, registered_player_info: Dictionary):
	if multiplayer.is_server():
		return
	if _join_stage == JoinStage.REGISTERING and peer_id == multiplayer.get_unique_id():
		_join_timer.stop()
		_join_stage = JoinStage.IDLE
		print("Multiplayer: player registered by the host.")
		join_succeeded.emit()
	if players.has(peer_id):
		return
	var sanitized_info = sanitize_player_info(registered_player_info, "Jogador " + str(peer_id))
	players[peer_id] = sanitized_info
	player_connected.emit(peer_id, sanitized_info)


func sanitize_player_info(info: Dictionary, fallback_nick: String) -> Dictionary:
	return {
		"nick": sanitize_nickname(str(info.get("nick", "")), fallback_nick),
		"skin": sanitize_skin_value(info.get("skin", Character.SkinColor.BLUE))
	}


func sanitize_nickname(nickname: String, fallback: String) -> String:
	var clean := ""
	var last_was_space := false
	for i in range(nickname.length()):
		var codepoint := nickname.unicode_at(i)
		if codepoint <= 31 or codepoint == 127:
			if not last_was_space:
				clean += " "
				last_was_space = true
			continue

		var character := nickname.substr(i, 1)
		if character == " ":
			if last_was_space:
				continue
			last_was_space = true
		else:
			last_was_space = false
		clean += character

	clean = clean.strip_edges()
	if clean.is_empty():
		clean = fallback.strip_edges()
	if clean.length() > MAX_NICK_LENGTH:
		clean = clean.substr(0, MAX_NICK_LENGTH).strip_edges()
	if clean.is_empty():
		clean = "Jogador"
	return clean


## Parses the menu's IPv4 or hostname, optionally followed by a decimal UDP port.
func parse_join_endpoint(input: String) -> Dictionary:
	var parts := input.strip_edges().split(":", true, 2)
	if parts.size() > 2 or parts[0].is_empty():
		return {}
	var address := sanitize_address(parts[0])
	if address != parts[0] or address.is_empty():
		return {}
	if not address.is_valid_ip_address():
		if address.replace(".", "").is_valid_int() or _hostname_pattern.search(address) == null:
			return {}
	var port := SERVER_PORT
	if parts.size() == 2:
		var port_text := parts[1]
		if port_text.length() > 5 or not port_text.is_valid_int() or port_text.begins_with("+"):
			return {}
		port = port_text.to_int()
		if port < 1 or port > 65535:
			return {}
	return {"address": address, "port": port}


func sanitize_address(address: String) -> String:
	var clean = address.strip_edges()
	if clean.is_empty():
		return SERVER_ADDRESS
	if clean.length() > MAX_ADDRESS_LENGTH:
		return ""
	if clean.contains("://") or clean.contains("/") or clean.contains("\\") or clean.contains(":"):
		return ""
	return clean


func sanitize_skin_value(value) -> Character.SkinColor:
	if value is int:
		match value:
			Character.SkinColor.BLUE, Character.SkinColor.YELLOW, Character.SkinColor.GREEN, Character.SkinColor.RED:
				return value
			_:
				return Character.SkinColor.BLUE
	return skin_str_to_e(str(value))
