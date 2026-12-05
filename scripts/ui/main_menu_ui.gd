class_name MainMenuUI
extends Control

signal host_pressed(nickname: String, skin: String)
signal join_pressed(nickname: String, skin: String, address: String)
signal join_cancelled
signal quit_pressed

const SKIN_OPTIONS: Array[String] = ["blue", "yellow", "green", "red"]
const SKIN_LABELS: Array[String] = ["Azul", "Amarelo", "Verde", "Vermelho"]
const SAFE_AREA_MARGIN := 24.0

@onready var skin_input: OptionButton = $Card/Margin/MainContainer/MainMenu/Option2/SkinInput
@onready var nick_input: LineEdit = $Card/Margin/MainContainer/MainMenu/Option1/NickInput
@onready var address_input: LineEdit = $Card/Margin/MainContainer/MainMenu/Option3/AddressInput
@onready var card: PanelContainer = $Card
@onready var host_button: Button = $Card/Margin/MainContainer/MainMenu/Buttons/Host
@onready var join_button: Button = $Card/Margin/MainContainer/MainMenu/Buttons/Join
@onready var cancel_join_button: Button = $Card/Margin/MainContainer/MainMenu/Buttons/CancelJoin
@onready var connection_status: Label = $Card/Margin/MainContainer/MainMenu/ConnectionStatus


func _ready() -> void:
	skin_input.clear()
	for skin_name in SKIN_LABELS:
		skin_input.add_item(skin_name)
	skin_input.select(0)
	resized.connect(_update_responsive_layout)
	call_deferred("_update_responsive_layout")


func _on_host_pressed() -> void:
	var nickname = nick_input.text.strip_edges()
	var skin = get_skin()
	host_pressed.emit(nickname, skin)


func _on_join_pressed() -> void:
	var nickname = nick_input.text.strip_edges()
	var skin = get_skin()
	var address = address_input.text.strip_edges()
	join_pressed.emit(nickname, skin, address)


func _on_quit_pressed():
	quit_pressed.emit()


func _on_cancel_join_pressed() -> void:
	join_cancelled.emit()


func show_connection_status(message: String, connecting := false) -> void:
	connection_status.text = message
	connection_status.visible = not message.is_empty()
	host_button.disabled = connecting
	join_button.disabled = connecting
	address_input.editable = not connecting
	cancel_join_button.visible = connecting
	call_deferred("_update_responsive_layout")


func show_menu():
	show()
	call_deferred("_update_responsive_layout")


func hide_menu():
	hide()


func is_menu_visible() -> bool:
	return visible


func _update_responsive_layout() -> void:
	if not card:
		return
	var available_size := Vector2(
		maxf(1.0, size.x - SAFE_AREA_MARGIN * 2.0), maxf(1.0, size.y - SAFE_AREA_MARGIN * 2.0)
	)
	var content_size := card.get_combined_minimum_size()
	if content_size.x <= 0.0 or content_size.y <= 0.0:
		return
	var scale_factor := minf(1.0, minf(available_size.x / content_size.x, available_size.y / content_size.y))
	card.size = content_size
	card.position = (size - card.size) * 0.5
	card.pivot_offset = card.size * 0.5
	card.scale = Vector2.ONE * scale_factor


func get_skin() -> String:
	return SKIN_OPTIONS[skin_input.selected]
