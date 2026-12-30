class_name OnlineRelay
extends Node
## Online play through Devs Listened: who is in the room, who has which side, and who still has to catch up.
##
## The host shares the map, the lobby and the match. Everyone plays the same moves on their own board, and a computer
## player's moves come from the host. The server keeps no moves, so whoever dropped out or joins later asks someone else
## for the whole board, and everyone waits for them until they have it.


## Someone came, left, dropped out or came back, or is the host now.
signal room_changed
## The host picked a map, or changed the lobby.
signal lobby_changed
## For the host: a player wants something changed in the lobby.
signal lobby_request(request: Dictionary[String, Variant], sender: int)
## Someone has to catch up, or is ready.
signal waiting_changed
signal move_received(move: Dictionary[String, Variant], sender: int, is_from_host: bool)
## The host ended the match for everyone.
signal match_over


const OPTIONS: Dictionary = {"maxPlayers": 8, "runHidden": true}
## How long to wait for the board before asking again.
const ASK_AGAIN: float = 15.0


@onready var match_setup: MatchSetupData = $"/root/MatchSetup"
@onready var switcher: SceneManager = $"/root/SceneSwitcher"

## Everyone in the room by their number, in the order they joined, with an id, a name and whether they are away.
var players: Dictionary[int, Dictionary] = {}
var peer_id: int = 0
var in_room: bool = false
## Why the last room ended or couldn't be joined, as a key for tr(). The online menu shows it.
var problem: String = ""
## The host is picking another map.
var is_picking: bool = false

## Which match is on, or 0.
var match_id: int = 0
## Whether the first turn began.
var started: bool = false
## Who has each side: a player's number, 0 when they left and the computer took over, and -1 for a computer player.
var seats: Array[int] = []
var match_state: Dictionary[String, Variant] = {}

## Who isn't ready, and whether they still have a board.
var _waiting: Dictionary[int, bool] = {}
## Who asked for the board and didn't get it yet.
var _asked: Array[int] = []
## Who got ready while we were waiting for the board, as the board can be from before that.
var _got_ready: Array[int] = []
var _asking: int = 0
var _is_asking: bool = false
var _is_offline: bool = false
## The map for a room that isn't open yet.
var _first_map: String = ""


func _ready() -> void:
	DevsListened.opened.connect(_on_opened)
	DevsListened.ended.connect(_on_ended)
	DevsListened.player_joined.connect(_on_player_joined)
	DevsListened.player_left.connect(_on_player_left)
	DevsListened.player_away.connect(_on_player_away)
	DevsListened.player_back.connect(_on_player_back)
	DevsListened.went_offline.connect(_on_went_offline)
	DevsListened.back_online.connect(_on_back_online)
	DevsListened.host_changed.connect(_on_host_changed)
	DevsListened.share_changed.connect(_on_share_changed)
	DevsListened.message.connect(_on_message)
	DevsListened.with_friends(OPTIONS)


# The room


func is_server() -> bool:
	return in_room and DevsListened.is_host


func create_game(map_name: String) -> void:
	_first_map = map_name
	_join({})


func connect_game(code: String) -> void:
	_first_map = ""
	_join({"code": code.strip_edges()})


func _join(more: Dictionary) -> void:
	problem = ""
	var why: String = await DevsListened.join(OPTIONS.merged(more))
	if why != "":
		_fail(why)


func close_game() -> void:
	DevsListened.leave()


func kick(player: int) -> void:
	DevsListened.kick(_id_of(player))


func get_player_name(player: int) -> String:
	return players[player]["name"] if players.has(player) else ""


func get_host_name() -> String:
	for player: Dictionary in DevsListened.players:
		if player["isHost"]:
			return player["name"]
	return ""


## The game counts with whole numbers, and Devs Listened has ids that are text.
func _number_of(id: String) -> int:
	return id.hash() + 1


func _id_of(player: int) -> String:
	return players[player]["id"] if players.has(player) else ""


func _read_players() -> void:
	players.clear()
	for player: Dictionary in DevsListened.players:
		players[_number_of(player["id"])] = {
			"id": player["id"],
			"name": player["name"],
			"away": player["away"]
		}


func _on_opened() -> void:
	in_room = true
	problem = ""
	peer_id = _number_of(DevsListened.me["id"])
	_read_players()
	if is_server() and _first_map != "":
		choose_map(_first_map)
	_first_map = ""
	if DevsListened.shared.has("match"):
		match_id = int(DevsListened.shared["match"]["id"])
		request_state()
	_leave_for_room()


## Friends can invite each other at any moment, also during the intro or a match against the computer.
func _leave_for_room() -> void:
	switcher.intro_played = true
	var scene: Node = get_tree().current_scene
	if scene is MapEditor:
		# Going now would lose the map they are making. They get to the room when they go back to the menu.
		return
	if scene is GameBoard:
		var board: GameBoard = scene
		board.leave_for_room()
	switcher.main_menu()


func _on_ended(why: String) -> void:
	in_room = false
	is_picking = false
	players.clear()
	_forget_match()
	if why != "left":
		_fail(why)
	room_changed.emit()


func _fail(why: String) -> void:
	match why:
		"not-found", "refused":
			problem = "TR_ONLINE_NOT_FOUND"
		"full":
			problem = "TR_ONLINE_FULL"
		"removed":
			problem = "TR_ONLINE_REMOVED"
		"moved":
			problem = "TR_ONLINE_MOVED"
		"offline":
			problem = "TR_ONLINE_OFFLINE"
		_:
			problem = "TR_ONLINE_OVER"
	var scene: Node = get_tree().current_scene
	if not (scene is MainMenu or scene is OnlineBoard):
		problem = ""
	room_changed.emit()


func _on_player_joined(player: Dictionary) -> void:
	var number: int = _number_of(player["id"])
	# This also runs for everyone who was here before us.
	if match_id != 0 and not players.has(number):
		_waiting[number] = false
	_read_players()
	room_changed.emit()


func _on_player_left(player: Dictionary, _why: String) -> void:
	var number: int = _number_of(player["id"])
	_read_players()
	_waiting.erase(number)
	_asked.erase(number)
	for index: int in seats.size():
		if seats[index] == number:
			seats[index] = 0
	room_changed.emit()
	waiting_changed.emit()


func _on_player_away(player: Dictionary) -> void:
	_read_players()
	if match_id != 0:
		_waiting[_number_of(player["id"])] = false
	room_changed.emit()
	waiting_changed.emit()


func _on_player_back(_player: Dictionary) -> void:
	_read_players()
	room_changed.emit()
	waiting_changed.emit()


func _on_went_offline() -> void:
	_is_offline = true
	waiting_changed.emit()


## The SDK first says that we're back and then what changed meanwhile, so this looks at it a moment later.
func _on_back_online() -> void:
	_after_offline.call_deferred()


func _after_offline() -> void:
	_is_offline = false
	if not in_room:
		return
	_read_players()
	if DevsListened.shared.has("match"):
		match_id = int(DevsListened.shared["match"]["id"])
		request_state()
	room_changed.emit()
	waiting_changed.emit()


func _on_host_changed() -> void:
	_read_players()
	is_picking = false
	room_changed.emit()
	waiting_changed.emit()
	_end_lost_match()


# The lobby


func get_map() -> String:
	return str(DevsListened.shared.get("map", ""))


func choose_map(map_name: String) -> void:
	is_picking = false
	DevsListened.share({"map": map_name, "lobby": null})
	lobby_changed.emit()


func pick_other_map() -> void:
	is_picking = true
	lobby_changed.emit()


func get_lobby() -> Dictionary:
	return DevsListened.shared.get("lobby", {})


func share_lobby(lobby: Dictionary) -> void:
	DevsListened.share({"lobby": lobby})


func ask_in_lobby(request: Dictionary[String, Variant]) -> void:
	DevsListened.send("lobby", request, "host")


func _on_share_changed(values: Dictionary) -> void:
	if values.has("map") or values.has("lobby"):
		lobby_changed.emit()
	if values.has("match") and not _is_offline:
		if values["match"] == null:
			_forget_match()
			match_over.emit()
		else:
			_enter_match(values["match"])


# The match


func start_match(map_name: String, sides: Array[Dictionary], turn_limit: int, time_limit: int) -> void:
	DevsListened.share({"match": {
		"id": randi_range(1, 1000000000),
		"map": map_name,
		"sides": sides,
		"turn_limit": turn_limit,
		"time_limit": time_limit
	}})


## Everyone gets here by themselves when the match is over, so only the host tells whoever joins later.
func end_match() -> void:
	_forget_match()
	if is_server():
		DevsListened.share({"match": null})


func _enter_match(data: Dictionary) -> void:
	_forget_match()
	match_id = int(data["id"])
	for player: int in players:
		_waiting[player] = not players[player]["away"]

	match_setup.reset()
	match_setup.map_name = data["map"]
	match_setup.is_multiplayer = true
	match_setup.turn_limit = int(data["turn_limit"])
	match_setup.time_limit = int(data["time_limit"])
	for side: Dictionary in data["sides"]:
		var seat: int = int(side["peer_id"])
		# They can have left just before the match started.
		seats.append(seat if seat == -1 or players.has(seat) else 0)
		match_setup.add_player(side["side"], int(side["ap"]), side["type"], true, int(side["team"]), seat)
	switcher.board_online()


func _forget_match() -> void:
	match_id = 0
	started = false
	_is_asking = false
	seats.clear()
	match_state.clear()
	_waiting.clear()
	_asked.clear()


func send_move(move: Dictionary[String, Variant]) -> void:
	DevsListened.send("move", move)


## Not a move, so that it can glide, and doesn't queue up when the connection is slow.
func share_camera(state: Array[float]) -> void:
	DevsListened.set_mine({"camera": state if not state.is_empty() else null})


func get_camera(player: int) -> Array[float]:
	var camera: Variant = DevsListened.smooth(_id_of(player)).get("camera")
	var state: Array[float] = []
	if camera is Array:
		state.assign(camera)
	return state


## Whose moves are the computer's.
func get_host() -> int:
	for player: Dictionary in DevsListened.players:
		if player["isHost"]:
			return _number_of(player["id"])
	return 0


# Waiting for each other


## Whether everyone has to wait for someone. Not for someone who only watches and dropped out.
func is_frozen() -> bool:
	if _is_offline or _is_asking:
		return true
	for player: int in _waiting:
		if seats.has(player) or not players[player]["away"]:
			return true
	return false


## Whether we are waiting for the board from someone else.
func is_asking() -> bool:
	return _is_asking


func is_offline() -> bool:
	return _is_offline


func is_away(player: int) -> bool:
	return players.has(player) and players[player]["away"]


## Someone with a side who has no connection now, or "".
func get_away_name() -> String:
	for player: int in _waiting:
		if seats.has(player) and players[player]["away"]:
			return get_player_name(player)
	return ""


## Our board is there and the same as everyone's.
func set_ready() -> void:
	_mark_ready(peer_id)
	DevsListened.send("ready")


func _mark_ready(player: int) -> void:
	_waiting.erase(player)
	_asked.erase(player)
	waiting_changed.emit()


func _has_board() -> bool:
	var board: OnlineBoard = get_tree().current_scene as OnlineBoard
	return board != null and board.match_id == match_id


## Gets the whole board from someone else.
func request_state() -> void:
	_asking += 1
	var this_time: int = _asking
	_is_asking = true
	_got_ready.clear()
	while _is_asking and _asking == this_time:
		if not _is_offline:
			_add_request(peer_id, _has_board())
			DevsListened.send("need_state", _has_board())
		await get_tree().create_timer(ASK_AGAIN).timeout


func _add_request(player: int, has_board: bool) -> void:
	_waiting[player] = has_board
	if not _asked.has(player):
		_asked.append(player)
	# Someone new takes over from the computer where a player left. Everyone hears this in the same order.
	if not seats.has(player) and seats.has(0):
		seats[seats.find(0)] = player
	waiting_changed.emit()
	_end_lost_match()


## When nobody has the board any more, such as after the only player loads the page again.
func _end_lost_match() -> void:
	if not is_server() or not _is_asking or _has_board():
		return
	for player: int in players:
		if not players[player]["away"] and _waiting.get(player, true):
			return
	DevsListened.share({"match": null})


func who_needs_state() -> Array[int]:
	var needing: Array[int] = []
	for player: int in _asked:
		if player != peer_id and players.has(player) and not players[player]["away"]:
			needing.append(player)
	return needing


## Whether our board is the one that counts: the first player's who didn't miss anything, or else the first one's who has a board.
func is_keeper() -> bool:
	for player: int in players:
		if not players[player]["away"] and not _waiting.has(player):
			return player == peer_id
	for player: int in players:
		if not players[player]["away"] and _waiting.get(player, false):
			return player == peer_id
	return false


## Nobody else has a better board than we do.
func keep_own_state() -> void:
	_is_asking = false
	set_ready()


func send_state(player: int, save_data: Dictionary[String, Variant]) -> void:
	_asked.erase(player)
	var state: Dictionary = {
		"id": match_id,
		"save": save_data,
		"seats": seats,
		"started": started,
		"waiting": _waiting
	}
	DevsListened.send("state", var_to_bytes(state).compress(FileAccess.COMPRESSION_GZIP), _id_of(player))


func _on_state(state: Dictionary) -> void:
	if not _is_asking or int(state["id"]) != match_id:
		return
	_is_asking = false
	_asked.clear()
	started = state["started"]
	seats.clear()
	for seat: int in state["seats"]:
		seats.append(seat if seat == -1 or players.has(seat) else 0)
	_waiting.clear()
	for player: int in state["waiting"]:
		if players.has(player) and not _got_ready.has(player):
			_waiting[player] = state["waiting"][player]
	_waiting[peer_id] = true

	match_state = Dict.map_variant(state["save"])
	match_setup.reset()
	match_setup.map_name = match_state["map_name"]
	match_setup.restore_save_id = "multiplayer"
	match_setup.is_multiplayer = true
	for player: Dictionary in match_state["players"]:
		match_setup.add_player(player["side"], player["ap"], player["type"], player["alive"], player["team"], -1)
	switcher.board_online()


func _on_message(kind: String, data: Variant, from: Dictionary) -> void:
	var sender: int = _number_of(from["id"])
	if not players.has(sender):
		return
	match kind:
		"lobby":
			if is_server():
				lobby_request.emit(Dict.map_variant(data), sender)
		"move":
			move_received.emit(Dict.map_variant(data), sender, sender == get_host())
		"ready":
			_got_ready.append(sender)
			_mark_ready(sender)
		"need_state":
			if match_id != 0:
				_add_request(sender, data)
		"state":
			_on_state(bytes_to_var((data as PackedByteArray).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)))
