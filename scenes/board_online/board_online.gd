class_name OnlineBoard
extends GameBoard
## The board of an online match. Everyone plays every move on their own board, in the order they come in.


## How long nothing has to happen before the board can go to someone else, in milliseconds.
const SETTLED: int = 1500
const MATCH_OVER_DELAY: float = 10.0


@onready var relay: OnlineRelay = $"/root/Relay"

@onready var ui_multiplayer: MultiplayerUi = $"ui_multiplayer"

var all_players_loaded: bool = false
var lock_multicall: int = 0
var match_ended: bool = false
var match_id: int = 0

var _last_camera_state: Array[float] = []
var _incoming: Array[Dictionary] = []
var _last_move_at: int = 0
var _is_starting_turn: bool = false
var _is_answering: bool = false


func _ready() -> void:
	match_id = relay.match_id
	super._ready()
	relay.room_changed.connect(_on_room_changed)
	relay.waiting_changed.connect(_on_waiting_changed)
	relay.move_received.connect(_on_move_received)
	relay.match_over.connect(_on_match_over)

	relay.set_ready()


func _ready_start() -> void:
	if match_setup.restore_save_id != "":
		restore_saved_state()
	_take_seats()


func _exit_tree() -> void:
	ai.abort()


# Who plays, and waiting for each other


func _on_room_changed() -> void:
	if match_ended or not is_inside_tree():
		return
	if not relay.in_room:
		_leave()
	else:
		_on_waiting_changed()


func _on_waiting_changed() -> void:
	if match_ended or not is_inside_tree() or not relay.in_room or match_id != relay.match_id:
		return

	if relay.is_frozen():
		_freeze()
	else:
		_go_on()
	_answer()


func _freeze() -> void:
	ai._ai_paused = true
	if all_players_loaded:
		_let_go()
		all_players_loaded = false
	if relay.is_away(int(state.get_current_param("peer_id"))):
		# What they had selected is gone for them too.
		unselect_tile()
	_manage_cinematic_bars()
	_show_who_we_wait_for()


func _show_who_we_wait_for() -> void:
	if relay.is_offline():
		ui_multiplayer.set_announcement(tr("TR_ONLINE_RECONNECTING"))
	elif relay.get_away_name() != "":
		ui_multiplayer.set_announcement(tr("TR_WAITING_FOR_PLAYER_RECONNECTED") + ": " + relay.get_away_name())
	else:
		ui_multiplayer.set_announcement(tr("TR_ONLINE_WAIT_PLAYERS"))


func _go_on() -> void:
	_take_seats()
	ai._ai_paused = false
	all_players_loaded = true
	if not relay.started:
		relay.started = true
		start_turn()
	elif not _is_starting_turn:
		_manage_cinematic_bars()
		_manage_ai_start()


## The computer plays for whoever left, until someone takes their place.
func _take_seats() -> void:
	for index: int in state.players.size():
		var seat: int = relay.seats[index]
		state.players[index]["peer_id"] = seat
		state.players[index]["type"] = "human" if seat > 0 else "ai"
	if ai.is_running and not state.is_current_player_ai():
		ai.abort()
		ai = AIManager.new(self)


## Whoever gets our board doesn't know what we were about to do.
func _let_go() -> void:
	if not state.is_current_player_active_peer(relay.peer_id):
		return
	abort_ending_turn()
	if ui.end_turn_confirm.is_visible():
		close_end_turn_confirm_panel()
	if ui.radial.is_visible():
		toggle_radial_menu()
	unselect_tile()
	set_last_unit_move({})


## Gives the board to whoever missed something, once nothing moves any more.
func _answer() -> void:
	if _is_answering:
		return
	_is_answering = true
	while not match_ended and relay.is_keeper() and not relay.who_needs_state().is_empty():
		if relay.is_asking():
			relay.keep_own_state()
		await get_tree().create_timer(0.2).timeout
		if _is_settled():
			for player: int in relay.who_needs_state():
				relay.send_state(player, saves_manager.compile_save_data(self)["save_data"])
	_is_answering = false


func _is_settled() -> bool:
	return (
		_incoming.is_empty()
		and not _is_starting_turn
		and not _is_camera_busy()
		and (not ai.is_running or ai.is_holding)
		and Time.get_ticks_msec() - _last_move_at > SETTLED
	)


func _is_camera_busy() -> bool:
	return map.camera.camera_in_transit or map.camera.script_operated


## Our own board shows who won a moment later. If it doesn't, it isn't the same as the others'.
func _on_match_over() -> void:
	if not is_inside_tree():
		return
	await get_tree().create_timer(MATCH_OVER_DELAY).timeout
	if not match_ended:
		_leave()


func _leave() -> void:
	match_ended = true
	super.main_menu()


# Moves


func _on_move_received(move: Dictionary[String, Variant], sender: int, is_from_host: bool) -> void:
	if not match_ended:
		_incoming.append({"move": move, "sender": sender, "is_from_host": is_from_host})


## One for each frame, and not while the camera is on its way, as the board takes no moves then.
func _play_next_move() -> void:
	if _incoming.is_empty() or _is_starting_turn or _is_camera_busy():
		return
	var next: Dictionary = _incoming.pop_front()
	var is_theirs: bool = next["is_from_host"] if state.is_current_player_ai() else state.is_current_player_active_peer(next["sender"])
	if is_theirs:
		_last_move_at = Time.get_ticks_msec()
		_play_move(next["move"])


func _play_move(move: Dictionary[String, Variant]) -> void:
	match move["type"]:
		"tile_select":
			_update_tile_select(Vector2i(int(move["x"]), int(move["y"])))
		"activate_production_ability":
			_notify_activate_production_ability(Vector2i(int(move["x"]), int(move["y"])), int(move["index"]))
		"activate_ability":
			_notify_activate_ability(Vector2i(int(move["x"]), int(move["y"])), int(move["index"]))
		"cancel_ability":
			cancel_ability()
		"unselect_tile":
			unselect_tile()
		"collateral_damage":
			_notify_collateral_damage(Dict.map_variant(move["damage"]))
		"end_turn":
			_notify_end_turn(move["board"])
		"undo_unit_move":
			super._undo_unit_move()


func _send_move(move: Dictionary[String, Variant]) -> void:
	_last_move_at = Time.get_ticks_msec()
	relay.send_move(move)


## The same text on every board that is the same. Not what a save has, as that leaves out tiles that didn't change.
func _get_board_hash() -> String:
	var tiles: Dictionary[String, Dictionary] = {}
	for tile_key: String in map.model.tiles:
		tiles[tile_key] = map.model.tiles[tile_key].get_dict()
	tiles.sort()
	return var_to_str([
		tiles,
		state.players.map(func(player: Dictionary) -> int: return player["ap"])
	]).md5_text()


# function overrides
# disable save/load for multiplayer
func perform_autosave() -> void:
	return
func cheat_capture() -> void:
	return
func cheat_kill() -> void:
	return
func leave_for_room() -> void:
	match_ended = true


func _should_perform_hq_cam() -> bool:
	return false


func restore_saved_state() -> void:
	_restore_saved_state(relay.match_state)
	_manage_turn_timer()


func start_turn() -> void:
	_is_starting_turn = true
	await super.start_turn()
	_is_starting_turn = false


func _manage_cinematic_bars() -> void:
	if _can_current_player_perform_actions():
		if ui.cinematic_bars.is_extended:
			ui.hide_cinematic_bars()
		ui_multiplayer.clear_announcement()
	else:
		if not ui.cinematic_bars.is_extended:
			ui.show_cinematic_bars()
			await get_tree().create_timer(0.25).timeout
			if _can_current_player_perform_actions():
				# It became our turn meanwhile.
				_manage_cinematic_bars()
				return
		if match_ended:
			return
		if all_players_loaded:
			if state.is_current_player_ai():
				ui_multiplayer.set_announcement(tr("TR_AI"))
			else:
				ui_multiplayer.set_announcement(relay.get_player_name(state.get_current_param("peer_id")))


func _manage_ai_start() -> void:
	if _can_current_player_perform_actions():
		map.camera.ai_operated = false
		map.show_tile_box()
	else:
		map.camera.ai_operated = true
		map.hide_tile_box()

		if relay.is_server() and all_players_loaded and state.is_current_player_ai() and not ai.is_running:
			ai.run()


func _can_current_player_perform_actions() -> bool:
	return all_players_loaded and not match_ended and state.is_current_player_active_peer(relay.peer_id)


## Whether the moves of this turn are ours to make. The host makes those of a computer player.
func _can_broadcast_moves() -> bool:
	if match_ended:
		return false
	if state.is_current_player_ai():
		return relay.is_server()
	return state.is_current_player_active_peer(relay.peer_id)


## Someone's menu doesn't hold up the others.
func toggle_radial_menu(context_object: Object = null) -> void:
	super.toggle_radial_menu(context_object)
	ai._ai_paused = not all_players_loaded


func setup_radial_menu(context_object: Object = null) -> void:
	if context_object != null and not _can_current_player_perform_actions():
		return

	super.setup_radial_menu(context_object)

	if context_object == null:
		ui.radial.set_field_disabled(0, "X")
		ui.radial.set_field_disabled(2, "X")


func _show_contextual_select_radial(open_unit_abilities: bool) -> void:
	if _can_current_player_perform_actions():
		super._show_contextual_select_radial(open_unit_abilities)


func _add_player_to_state(data: Dictionary[String, Variant]) -> void:
	state.add_player(data["type"], data["side"], data["alive"], data["team"], data["peer_id"])


func main_menu() -> void:
	match_ended = true
	relay.close_game()
	super.main_menu()


func _physics_process(_delta: float) -> void:
	if match_ended:
		return

	super._physics_process(_delta)
	_play_next_move()

	if _is_camera_busy() or not all_players_loaded:
		return
	if _can_broadcast_moves():
		var new_camera_state: Array[float] = map.camera.get_position_state()
		if _last_camera_state != new_camera_state:
			relay.share_camera(new_camera_state)
			_last_camera_state = new_camera_state
	else:
		var player: int = relay.get_host() if state.is_current_player_ai() else int(state.get_current_param("peer_id"))
		var camera_state: Array[float] = relay.get_camera(player)
		if not camera_state.is_empty():
			map.camera.restore_from_state(camera_state)


func select_tile(tile_position: Vector2i) -> void:
	# The move that wins ends the match, and the others still have to hear about it.
	var is_ours: bool = _can_broadcast_moves()
	lock_multicall += 1
	super.select_tile(tile_position)
	lock_multicall -= 1

	if is_ours and lock_multicall == 0:
		_send_move({
			"type": "tile_select",
			"x": tile_position.x,
			"y": tile_position.y,
		})


func _reselect_tile(tile_position: Vector2i) -> void:
	lock_multicall += 1
	super.select_tile(tile_position)
	lock_multicall -= 1


func _update_tile_select(tile_position: Vector2i) -> void:
	# The buttons that our own mouse is over have nothing to do with their move.
	ui.hover_menu.hover_stack = 0
	select_tile(tile_position)


func _activate_production_ability(ability: ProductionAbility) -> void:
	super._activate_production_ability(ability)
	if _can_broadcast_moves():
		_send_move({
			"type": "activate_production_ability",
			"x": selected_tile.position.x,
			"y": selected_tile.position.y,
			"index": ability.index
		})


func _notify_activate_production_ability(tile_position: Vector2i, ability_index: int) -> void:
	var building_tile: AbstractMapTile = map.model.get_tile(tile_position)
	for ability: ProductionAbility in building_tile.building.tile.abilities:
		if ability.index == ability_index:
			# A computer player uses abilities without selecting the tile first.
			selected_tile = building_tile
			ability.active_source_tile = building_tile
			_activate_production_ability(ability)
			return


func _activate_ability(ability: UnitAbility) -> void:
	super._activate_ability(ability)
	if _can_broadcast_moves():
		_send_move({
			"type": "activate_ability",
			"x": selected_tile.position.x,
			"y": selected_tile.position.y,
			"index": ability.index
		})


func _notify_activate_ability(tile_position: Vector2i, ability_index: int) -> void:
	var unit_tile: AbstractMapTile = map.model.get_tile(tile_position)
	for ability: UnitAbility in unit_tile.unit.tile.active_abilities:
		if ability.index == ability_index:
			selected_tile = unit_tile
			ability.active_source_tile = unit_tile
			_activate_ability(ability)
			return


func cancel_ability() -> void:
	lock_multicall += 1
	super.cancel_ability()
	lock_multicall -= 1
	if _can_broadcast_moves() and lock_multicall == 0:
		_send_move({
			"type": "cancel_ability"
		})


func unselect_tile() -> void:
	lock_multicall += 1
	super.unselect_tile()
	lock_multicall -= 1
	if _can_broadcast_moves() and lock_multicall == 0:
		_send_move({
			"type": "unselect_tile"
		})


func _generate_collateral_damage(tile: AbstractMapTile) -> Dictionary[String, Variant]:
	if _can_broadcast_moves():
		var damage: Dictionary[String, Variant] = super._generate_collateral_damage(tile)
		var fixed_damage: Dictionary[String, Variant] = {
			"collateral": [],
			"damage": null
		}

		for damaged_tile: Vector2i in damage["collateral"]:
			fixed_damage["collateral"].append([damaged_tile.x, damaged_tile.y])
		if damage["damage"] != null:
			fixed_damage["damage"] = [
				[damage["damage"][0].x, damage["damage"][0].y],
				damage["damage"][1],
				damage["damage"][2]
			]

		_send_move({
			"type": "collateral_damage",
			"damage": fixed_damage
		})

		return damage
	return {}


func _notify_collateral_damage(damage: Dictionary[String, Variant]) -> void:
	if damage["damage"] != null:
		collateral.apply_tile_damage(Vector2(int(damage["damage"][0][0]), int(damage["damage"][0][1])), damage["damage"][1], damage["damage"][2])
	for neighbour: Array in damage["collateral"]:
		collateral.damage_terrain(map.model.get_tile(Vector2(int(neighbour[0]), int(neighbour[1]))))


func end_turn() -> void:
	if not state.is_current_player_ai() and not _can_current_player_perform_actions():
		return
	if ui.radial.is_visible():
		toggle_radial_menu()
	_end_turn()


func _end_turn() -> void:
	if _can_broadcast_moves():
		_send_move({
			"type": "end_turn",
			"board": _get_board_hash()
		})
		# The next time, others shouldn't start from where our camera is now.
		relay.share_camera([])
		_last_camera_state = []
	super._end_turn()


func _notify_end_turn(their_board: String) -> void:
	var is_same: bool = their_board == _get_board_hash()
	_end_turn()
	if not is_same:
		print("The board isn't the same as theirs")
		relay.request_state()


func end_game(winner: String) -> void:
	super.end_game(winner)
	ui.summary.show_as_online()
	ui_multiplayer.clear_announcement()
	match_ended = true
	relay.end_match()


func _timer_end_turn() -> void:
	while not all_players_loaded and not match_ended:
		await get_tree().create_timer(0.5).timeout
	if _can_current_player_perform_actions():
		_end_turn()


func _undo_unit_move() -> void:
	if _can_broadcast_moves():
		super._undo_unit_move()
		_send_move({
			"type": "undo_unit_move"
		})
