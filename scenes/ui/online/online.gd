class_name OnlineMenu
extends BaseMenuPanel


@onready var relay: OnlineRelay = $"/root/Relay"

@onready var back_button: TextureButton = $"widgets/back_button"

@onready var main_panel: Control = $"widgets/online/maps/main"
@onready var create_button: TextureButton = $"widgets/online/maps/main/create_button"
@onready var join_code_input: LineEdit = $"widgets/online/maps/main/join_code"
@onready var problem_label: Label = $"widgets/online/maps/main/problem"

@onready var busy_panel: Control = $"widgets/online/maps/busy"
@onready var busy_message: Label = $"widgets/online/maps/busy/message"

var connecting: bool = false


func _ready() -> void:
	super._ready()
	problem_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	busy_message.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	relay.room_changed.connect(_on_room_changed)
	join_code_input.text_submitted.connect(_on_join_code_submitted)


func _on_back_button_pressed() -> void:
	audio.play("menu_back")
	if connecting or relay.in_room:
		connecting = false
		relay.problem = ""
		relay.close_game()
		_select_panel()
	else:
		relay.problem = ""
		main_menu.close_online()


func show_panel() -> void:
	super.show_panel()
	_select_panel()


func _select_panel() -> void:
	var busy: bool = connecting or relay.in_room
	main_panel.visible = not busy
	busy_panel.visible = busy

	if connecting or not relay.in_room:
		busy_message.set_text(tr("TR_CONNECTING"))
	elif relay.match_id != 0:
		busy_message.set_text(tr("TR_ONLINE_WAIT_MATCH"))
	else:
		busy_message.set_text(tr("TR_ONLINE_WAIT_MAP") % relay.get_host_name())
	problem_label.set_text(tr(relay.problem) if relay.problem != "" else "")

	await get_tree().create_timer(0.1).timeout
	if busy:
		back_button.grab_focus()
	elif not join_code_input.has_focus():
		create_button.grab_focus()


func _on_create_button_pressed() -> void:
	audio.play("menu_click")
	relay.problem = ""
	main_menu.open_online_match_map_picker()


func _on_join_code_submitted(_code: String) -> void:
	_on_join_button_pressed()


func _on_join_button_pressed() -> void:
	audio.play("menu_click")

	if join_code_input.get_text().strip_edges() == "":
		join_code_input.grab_focus()
		return

	connecting = true
	relay.connect_game(join_code_input.get_text())
	_select_panel()


func init_match(map_name: String) -> void:
	connecting = true
	relay.create_game(map_name)
	_select_panel()


func _on_room_changed() -> void:
	if relay.in_room or relay.problem != "":
		connecting = false
	# A scene that was just left still hears signals for a moment.
	if is_visible_in_tree():
		_select_panel()
