class_name OnlineLobbyMenu
extends BaseMenuPanel

@onready var relay: OnlineRelay = $"/root/Relay"
@onready var map_list_service: GlobalMapManager = $"/root/MapManager"
@onready var start_button: TextureButton = $"widgets/start_button"
@onready var back_button: TextureButton = $"widgets/back_button"
@onready var change_button: TextureButton = $"widgets/change_button"
@onready var minimap: Minimap = $"widgets/minimap"
@onready var join_code_label: Label = $"widgets/join_code/label"

@onready var turn_config: TurnConfigView = $"widgets/TurnConfig"

@onready var player_panels: Array[OnlineLobbyPlayer] = [
	$"widgets/lobby_player_0",
	$"widgets/lobby_player_1",
	$"widgets/lobby_player_2",
	$"widgets/lobby_player_3",
]
@onready var player_labels: Array[ConnectedPlayerPanel] = [
	$"widgets/player_labels/labels_grid/player_0",
	$"widgets/player_labels/labels_grid/player_1",
	$"widgets/player_labels/labels_grid/player_2",
	$"widgets/player_labels/labels_grid/player_3",
	$"widgets/player_labels/labels_grid/player_4",
	$"widgets/player_labels/labels_grid/player_5",
	$"widgets/player_labels/labels_grid/player_6",
	$"widgets/player_labels/labels_grid/player_7",
]
var hq_templates: Array[String] = [
	"modern_hq",
	"steampunk_hq",
	"futuristic_hq",
	"feudal_hq",
]


func _ready() -> void:
	super._ready()
	relay.room_changed.connect(_on_room_changed)
	relay.lobby_changed.connect(_on_lobby_changed)
	relay.lobby_request.connect(_on_lobby_request)
	turn_config.configuration_changed.connect(_share_lobby)

	for panel: OnlineLobbyPlayer in player_panels:
		panel.player_joined.connect(_on_player_joined_side)
		panel.player_left.connect(_on_player_left_side)
		panel.state_changed.connect(_on_panel_changed)
		panel.swap_happened.connect(_on_panel_changed)
	for label: ConnectedPlayerPanel in player_labels:
		label.kick_requested.connect(_on_player_kick_requested)


func show_panel() -> void:
	super.show_panel()
	_fill_lobby()
	await get_tree().create_timer(0.1).timeout
	_manage_start_button(true)


## Draws everything again from what the host shared. The host shares the first version.
func _fill_lobby() -> void:
	var lobby: Dictionary = relay.get_lobby()
	_fill_map_data(relay.get_map())
	join_code_label.set_text(tr("TR_JOIN_CODE") + " " + DevsListened.code)
	_fill_player_labels()
	if not lobby.is_empty():
		_apply_lobby(lobby)
	_lock_sides()

	change_button.visible = relay.is_server()
	if relay.is_server():
		turn_config.unlock_buttons()
		if lobby.is_empty():
			_share_lobby()
	else:
		turn_config.lock_buttons()
	_manage_start_button(false)


func _apply_lobby(lobby: Dictionary) -> void:
	turn_config.set_turn_limit(int(lobby["turn_limit"]))
	turn_config.set_time_limit(int(lobby["time_limit"]))

	var index: int = 0
	for side: Dictionary in lobby["sides"]:
		var player: int = int(side["peer_id"])
		player_panels[index].fill_panel(side["side"])
		player_panels[index]._set_ap(int(side["ap"]))
		player_panels[index]._set_team(int(side["team"]))
		player_panels[index]._set_peer_id(player if relay.players.has(player) else -1)
		player_panels[index]._set_type(side["type"])
		index += 1


## Everyone plays one side. With a side of their own, the host sets which others are for the computer.
func _lock_sides() -> void:
	var has_side: bool = false
	for panel: OnlineLobbyPlayer in player_panels:
		if panel.player_peer_id == relay.peer_id:
			has_side = true
	for panel: OnlineLobbyPlayer in player_panels:
		if not has_side or panel.player_peer_id == relay.peer_id:
			panel.unlock_side()
		elif relay.is_server():
			panel.switch_to_ai()
		else:
			panel.lock_side()


func _get_sides() -> Array[Dictionary]:
	var sides: Array[Dictionary] = []
	for panel: OnlineLobbyPlayer in player_panels:
		if panel.is_visible():
			sides.append({
				"side": panel.side,
				"ap": panel.ap,
				"team": panel.team,
				"type": panel.type,
				"peer_id": panel.player_peer_id
			})
	return sides


func _share_lobby() -> void:
	if relay.is_server():
		relay.share_lobby({
			"turn_limit": turn_config.turn_limit,
			"time_limit": turn_config.time_limit,
			"sides": _get_sides()
		})


func _manage_start_button(grab: bool) -> void:
	if relay.is_server() and _is_ready_to_start():
		start_button.show()
		if grab:
			start_button.grab_focus()
	else:
		start_button.hide()
		if grab:
			back_button.grab_focus()


func _is_ready_to_start() -> bool:
	var player_spots: int = 0
	#var human_players = relay.players.size()
	var players_assigned: int = 0
	var ai_assigned: int = 0

	for panel: OnlineLobbyPlayer in player_panels:
		if panel.is_visible():
			player_spots += 1
			if panel.type == "human":
				if panel.player_peer_id != -1:
					players_assigned += 1
			else:
				ai_assigned += 1

	#if human_players > players_assigned:
	#	return false

	return players_assigned + ai_assigned == player_spots


func _fill_map_data(fill_name: String) -> void:
	minimap.fill_minimap(fill_name)
	$"widgets/minimap/map_name/label".set_text(fill_name)
	_fill_player_panels(fill_name)


func _fill_player_labels() -> void:
	for label: ConnectedPlayerPanel in player_labels:
		label.hide()

	var index: int = 0
	for player_peer_id: int in relay.players:
		if index >= player_labels.size():
			break
		player_labels[index].show()
		player_labels[index].bind_player(player_peer_id, Dict.map_variant(relay.players[player_peer_id]))
		index += 1


func _hide_player_panels() -> void:
	for panel: OnlineLobbyPlayer in player_panels:
		panel.hide()
		panel._reset_labels()


func _fill_player_panels(fill_name: String) -> void:
	_hide_player_panels()

	var sides: Dictionary[String, String] = _gather_player_sides(map_list_service.get_map_data(fill_name))

	var index: int = 0

	for side: String in sides:
		if index >= player_panels.size():
			continue
		player_panels[index].fill_panel(side)
		player_panels[index].show()
		index += 1


func _gather_player_sides(map_data: Dictionary[String, Variant]) -> Dictionary[String, String]:
	var sides: Dictionary[String, String] = {}
	var side: String
	var key: String

	for y: int in range(map_list_service.MAX_MAP_SIZE):
		for x: int in range(map_list_service.MAX_MAP_SIZE):
			key = str(x) + "_" + str(y)
			if map_data["tiles"].has(key):
				side = _lookup_side(Dict.map_variant(map_data["tiles"][key]))

				if side != null and side != "":
					sides[side] = side

	return sides


func _lookup_side(data: Dictionary[String, Variant]) -> String:
	if data["building"]["tile"] != null:
		if data["building"]["tile"] in hq_templates:
			return data["building"]["side"]

	return ""


func _on_back_button_pressed() -> void:
	super._on_back_button_pressed()
	relay.close_game()


func _on_room_changed() -> void:
	if not is_visible_in_tree() or not relay.in_room:
		return
	_fill_lobby()
	# Without the side of someone who left.
	_share_lobby()


func _on_lobby_changed() -> void:
	# The host's own screen is where the changes come from.
	if is_visible_in_tree() and not relay.is_server() and relay.get_map() != "":
		_fill_lobby()


## For the host: another player takes a side, or gives it up.
func _on_lobby_request(request: Dictionary[String, Variant], sender: int) -> void:
	var index: int = int(request["index"])
	if not is_visible_in_tree() or index < 0 or index >= player_panels.size() or not player_panels[index].is_visible():
		return
	var panel: OnlineLobbyPlayer = player_panels[index]
	if request["take"]:
		for other: OnlineLobbyPlayer in player_panels:
			if other.player_peer_id == sender:
				return
		if panel.player_peer_id == -1 and panel.type == "human":
			panel._set_peer_id(sender)
	elif panel.player_peer_id == sender:
		panel._set_peer_id(-1)
	_share_lobby()
	_manage_start_button(false)


func _on_start_button_pressed() -> void:
	audio.play("menu_click")
	relay.start_match(relay.get_map(), _get_sides(), turn_config.turn_limit, turn_config.time_limit)


func _on_player_joined_side(index: int) -> void:
	_change_side(index, true)


func _on_player_left_side(index: int) -> void:
	_change_side(index, false)


func _change_side(index: int, take: bool) -> void:
	_lock_sides()
	if relay.is_server():
		_share_lobby()
	else:
		relay.ask_in_lobby({"index": index, "take": take})
	_manage_start_button(false)


func _on_panel_changed(_index: int) -> void:
	_share_lobby()
	_manage_start_button(false)


func _on_player_kick_requested(player_peer_id: int) -> void:
	relay.kick(player_peer_id)
	back_button.grab_focus()


func _on_change_button_pressed() -> void:
	audio.play("menu_click")
	relay.pick_other_map()


## The site has a sheet with the link, the code and friends to invite.
func _on_invite_button_pressed() -> void:
	SimpleAudioLibrary.play("menu_click")
	if not DevsListened.invite():
		DisplayServer.clipboard_set(DevsListened.code)
