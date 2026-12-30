extends Node

## Phase 5 Hybrid-Authority Multiplayer Manager
## - Primary Transport: GodotSteam (SteamMultiplayerPeer + Steam P2P Lobbies, 2–8 players)
##   auto-detected at runtime when the GodotSteam GDExtension is installed in addons/godotsteam/.
## - Immediate Fallback Transport: ENetMultiplayerPeer (LAN / Direct IP / Localhost) so online
##   testing works out-of-the-box before installing Steam SDK binaries.
## - Authority: Owner-Authoritative vehicles (25 Hz unreliable state sync) + Host-Authoritative roster.

signal status_changed(status_text: String)
signal peer_joined_game(peer_id: int, info: Dictionary)
signal peer_left_game(peer_id: int)
signal vehicle_state_received(peer_id: int, vehicle_id: int, state: Dictionary)

const MAX_PLAYERS := 8
const DEFAULT_PORT := 7777
const STEAM_APP_ID := 480 ## Spacewar test AppID for GodotSteam development

var steam_addon_present: bool = false
var steam_available: bool = false
var current_lobby_id: int = 0
var local_player_name: String = "Driver"
var local_car_preset: String = "civic"
var pending_auto_enter_car: String = ""
var peers: Dictionary = {} ## peer_id -> {name, car_preset}

var _steam_singleton: Object = null


func _ready() -> void:
	_detect_godotsteam()

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _process(_dt: float) -> void:
	if steam_available and _steam_singleton and _steam_singleton.has_method("run_callbacks"):
		_steam_singleton.call("run_callbacks")


func _detect_godotsteam() -> void:
	# Lazy initialization: do NOT call steamInitEx(480) on startup so Steam Input
	# does not hijack XInput gamepads during solo play.
	steam_addon_present = Engine.has_singleton("Steam") and ClassDB.class_exists("SteamMultiplayerPeer")
	if steam_addon_present:
		_steam_singleton = Engine.get_singleton("Steam")
	steam_available = false
	local_player_name = "Driver_%d" % (randi() % 900 + 100)


func init_steam() -> String:
	if steam_available:
		return "OK"
	if not steam_addon_present:
		return "GodotSteam GDExtension not found in addons/godotsteam/."
	if _steam_singleton == null:
		_steam_singleton = Engine.get_singleton("Steam")
	var init_res = _steam_singleton.call("steamInitEx", STEAM_APP_ID, true)
	if typeof(init_res) == TYPE_DICTIONARY and int(init_res.get("status", 1)) == 0:
		steam_available = true
		if _steam_singleton.has_method("getPersonaName"):
			local_player_name = str(_steam_singleton.call("getPersonaName"))
		if _steam_singleton.has_signal("lobby_created") and not _steam_singleton.is_connected("lobby_created", _on_steam_lobby_created):
			_steam_singleton.connect("lobby_created", _on_steam_lobby_created)
		if _steam_singleton.has_signal("lobby_joined") and not _steam_singleton.is_connected("lobby_joined", _on_steam_lobby_joined):
			_steam_singleton.connect("lobby_joined", _on_steam_lobby_joined)
		if _steam_singleton.has_signal("join_requested") and not _steam_singleton.is_connected("join_requested", _on_steam_join_requested):
			_steam_singleton.connect("join_requested", _on_steam_join_requested)
		return "OK"
	return "Steam failed to initialize (make sure Steam client is running)."


func is_online() -> bool:
	return (
		multiplayer.multiplayer_peer != null
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	)


func get_status_text() -> String:
	if not is_online():
		return "OFFLINE SOLO | Press [ESC] for Steam / LAN Multiplayer"
	var role := "HOST" if multiplayer.is_server() else "CLIENT"
	var transport := "STEAM" if current_lobby_id != 0 else "ENet"
	return "ONLINE %s (%s) | Players: %d/%d" % [role, transport, maxi(peers.size(), 1), MAX_PLAYERS]


func host_steam_lobby() -> String:
	disconnect_session()
	if not steam_available:
		var res := init_steam()
		if res != "OK":
			return res
	_steam_singleton.call("createLobby", 2, MAX_PLAYERS) # LOBBY_TYPE_PUBLIC = 2
	status_changed.emit("Creating Steam P2P Lobby...")
	return "OK"


func join_steam_lobby(lobby_id: int) -> String:
	if lobby_id <= 0:
		return "Invalid Steam Lobby ID."
	disconnect_session()
	if not steam_available:
		var res := init_steam()
		if res != "OK":
			return res
	_steam_singleton.call("joinLobby", lobby_id)
	status_changed.emit("Joining Steam Lobby %d..." % lobby_id)
	return "OK"


func _on_steam_lobby_created(connect_status: int, lobby_id: int) -> void:
	if connect_status != 1:
		status_changed.emit("Steam Lobby creation failed.")
		return
	current_lobby_id = lobby_id
	_steam_singleton.call("setLobbyData", lobby_id, "name", "%s's Track" % local_player_name)
	_steam_singleton.call("setLobbyData", lobby_id, "game", "ProjectDonatelli")

	var peer = ClassDB.instantiate("SteamMultiplayerPeer")
	if peer == null:
		status_changed.emit("SteamMultiplayerPeer unavailable.")
		return
	var err: int = int(peer.call("create_host", 0))
	if err != OK:
		status_changed.emit("SteamMultiplayerPeer host failed (err %d)." % err)
		return
	multiplayer.multiplayer_peer = peer
	_register_local_peer()
	status_changed.emit("STEAM HOST | Lobby ID: %d | Players: 1/%d" % [lobby_id, MAX_PLAYERS])


func _on_steam_lobby_joined(lobby_id: int, _perms: int, _locked: bool, response: int) -> void:
	if response != 1:
		status_changed.emit("Failed to join Steam Lobby.")
		return
	current_lobby_id = lobby_id
	var host_steam_id: int = int(_steam_singleton.call("getLobbyOwner", lobby_id))
	var my_steam_id: int = int(_steam_singleton.call("getSteamID"))
	if host_steam_id == 0 or host_steam_id == my_steam_id:
		return

	var peer = ClassDB.instantiate("SteamMultiplayerPeer")
	if peer == null:
		status_changed.emit("SteamMultiplayerPeer unavailable.")
		return
	var err: int = int(peer.call("create_client", host_steam_id, 0))
	if err != OK:
		status_changed.emit("SteamMultiplayerPeer client failed (err %d)." % err)
		return
	multiplayer.multiplayer_peer = peer
	status_changed.emit("STEAM CLIENT | Joined Lobby %d" % lobby_id)


func _on_steam_join_requested(lobby_id: int, _friend_id: int) -> void:
	if steam_available and lobby_id != 0:
		join_steam_lobby(lobby_id)


func open_steam_invite_overlay() -> void:
	if steam_available and current_lobby_id != 0 and _steam_singleton.has_method("activateGameOverlayInviteDialog"):
		_steam_singleton.call("activateGameOverlayInviteDialog", current_lobby_id)


# --- ENet LAN / Direct-IP Transport (Works Immediately) ---

func host_enet(port: int = DEFAULT_PORT) -> String:
	disconnect_session()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_PLAYERS)
	if err != OK:
		return "Failed to host ENet server on port %d (err %d)" % [port, err]
	multiplayer.multiplayer_peer = peer
	_register_local_peer()
	status_changed.emit("ONLINE HOST (ENet :%d) | Players: 1/%d" % [port, MAX_PLAYERS])
	return "OK"


func join_enet(address: String = "127.0.0.1", port: int = DEFAULT_PORT) -> String:
	disconnect_session()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return "Failed to connect to %s:%d (err %d)" % [address, port, err]
	multiplayer.multiplayer_peer = peer
	status_changed.emit("Connecting to %s:%d..." % [address, port])
	return "OK"


func disconnect_session() -> void:
	var my_id := multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1
	if steam_available and current_lobby_id != 0:
		_steam_singleton.call("leaveLobby", current_lobby_id)
		current_lobby_id = 0
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	for pid in peers.keys():
		if pid != my_id:
			peer_left_game.emit(pid)
	peers.clear()
	status_changed.emit("OFFLINE SOLO | Press [ESC] for Steam / LAN Multiplayer")


func update_local_car_preset(preset: String) -> void:
	local_car_preset = preset
	if is_online():
		var my_id := multiplayer.get_unique_id()
		peers[my_id] = {"name": local_player_name, "car_preset": local_car_preset}
		_rpc_register_peer.rpc(local_player_name, local_car_preset)


func _register_local_peer() -> void:
	var my_id := multiplayer.get_unique_id()
	peers[my_id] = {"name": local_player_name, "car_preset": local_car_preset}


func _on_peer_connected(peer_id: int) -> void:
	# Send our profile to the newly connected peer
	_rpc_register_peer.rpc_id(peer_id, local_player_name, local_car_preset)


func _on_peer_disconnected(peer_id: int) -> void:
	peers.erase(peer_id)
	peer_left_game.emit(peer_id)
	_emit_roster_status()


func _on_connected_to_server() -> void:
	_register_local_peer()
	_emit_roster_status()


func _on_connection_failed() -> void:
	disconnect_session()
	status_changed.emit("Connection failed. Back to Offline Solo.")


func _on_server_disconnected() -> void:
	disconnect_session()
	status_changed.emit("Host disconnected. Back to Offline Solo.")


func _emit_roster_status() -> void:
	if not is_online():
		return
	var role := "HOST" if multiplayer.is_server() else "CLIENT"
	var transport := "STEAM" if current_lobby_id != 0 else "ENet"
	status_changed.emit("ONLINE %s (%s) | Players: %d/%d" % [role, transport, peers.size(), MAX_PLAYERS])


@rpc("any_peer", "reliable")
func _rpc_register_peer(player_name: String, car_preset: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if sender <= 0 or sender == multiplayer.get_unique_id():
		return
	var safe_preset := car_preset if VehicleConfig.PRESET_PATHS.has(car_preset) else "civic"
	var info := {"name": player_name.substr(0, 32), "car_preset": safe_preset}
	peers[sender] = info
	peer_joined_game.emit(sender, info)
	_emit_roster_status()


func broadcast_vehicle_state(vehicle_id: int, state: Dictionary) -> void:
	if not is_online() or multiplayer.get_peers().is_empty():
		return
	_rpc_receive_vehicle_state.rpc(vehicle_id, state)


@rpc("any_peer", "unreliable_ordered")
func _rpc_receive_vehicle_state(vehicle_id: int, state: Dictionary) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if sender <= 0 or sender == multiplayer.get_unique_id():
		return
	if typeof(state) != TYPE_DICTIONARY or not state.has("p") or not state.has("q") or not state.has("lv"):
		return
	vehicle_state_received.emit(sender, vehicle_id, state)
