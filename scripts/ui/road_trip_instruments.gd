extends Control

const FuelHUD := preload("res://scripts/vehicles/fuel_yard_hud.gd")
const MAX_DIAL_SPEED := 50.0
const DIAL_CENTER := Vector2(67, 58)
const DIAL_START := PI * 0.78
const DIAL_SWEEP := PI * 1.44
const CREAM := Color("#f5eedb")
const MUTED := Color("#b1bcb2")
const AMBER := Color("#ffbe69")
const EDGE := Color("#56625d")

var speed_kmh := 0
var fuel_liters := 0.0
var capacity_liters := 0.0
var wheel_missing := false


func update_readings(speed_mps: float, liters: float, capacity: float, missing_wheel: bool) -> void:
	var kmh := roundi(speed_mps * 3.6) if is_finite(speed_mps) else 0
	if kmh == speed_kmh and liters == fuel_liters and capacity == capacity_liters and missing_wheel == wheel_missing:
		return
	speed_kmh = kmh
	fuel_liters = liters
	capacity_liters = capacity
	wheel_missing = missing_wheel
	queue_redraw()


func _draw() -> void:
	draw_style_box(get_theme_stylebox("panel", "PanelContainer"), Rect2(Vector2.ZERO, size))
	var font := get_theme_default_font()
	_draw_speedometer(font)
	_draw_fuel(font)
	if wheel_missing:
		draw_circle(Vector2(139, 105), 4.0, AMBER, true, -1.0, true)
		draw_string(font, Vector2(151, 110), "Sem roda dianteira", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, AMBER)


func _draw_speedometer(font: Font) -> void:
	draw_circle(DIAL_CENTER, 50.0, Color("#111816"), true, -1.0, true)
	draw_arc(DIAL_CENTER, 50.0, 0.0, TAU, 64, EDGE, 1.0, true)
	for mark in 11:
		var angle := DIAL_START + DIAL_SWEEP * mark / 10.0
		var direction := Vector2.from_angle(angle)
		var major := mark % 2 == 0
		draw_line(DIAL_CENTER + direction * (41.0 if major else 44.0), DIAL_CENTER + direction * 46.0, CREAM, 1.5, true)
		if major:
			var number := str(mark * 5)
			var number_width := font.get_string_size(number, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
			var position := DIAL_CENTER + direction * 32.0 + Vector2(-number_width * 0.5, 4.0)
			draw_string(font, position, number, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)
	var ratio := clampf(speed_kmh / MAX_DIAL_SPEED, 0.0, 1.0)
	var needle := Vector2.from_angle(DIAL_START + DIAL_SWEEP * ratio)
	draw_line(DIAL_CENTER - needle * 5.0, DIAL_CENTER + needle * 39.0, AMBER, 2.5, true)
	draw_circle(DIAL_CENTER, 4.0, AMBER, true, -1.0, true)
	draw_string(font, Vector2(15, 121), "%d km/h" % speed_kmh, HORIZONTAL_ALIGNMENT_CENTER, 104, 16, CREAM)


func _draw_fuel(font: Font) -> void:
	var ratio := clampf(fuel_liters / capacity_liters, 0.0, 1.0) if capacity_liters > 0.0 else 0.0
	draw_string(font, Vector2(134, 28), "COMBUSTÍVEL", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, CREAM)
	for segment in 8:
		var cell := Rect2(134.0 + 19.0 * segment, 40.0, 16.0, 11.0)
		draw_rect(cell, EDGE, false, 1.0)
		var fill := clampf(ratio * 8.0 - segment, 0.0, 1.0)
		if fill > 0.0:
			draw_rect(Rect2(cell.position, Vector2(cell.size.x * fill, cell.size.y)), AMBER)
	draw_string(font, Vector2(134, 68), "Vazio", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)
	draw_string(font, Vector2(134, 68), "Cheio", HORIZONTAL_ALIGNMENT_RIGHT, 149, 11, MUTED)
	var level := "%s L" % FuelHUD.format_liters(fuel_liters) if fuel_liters > 0.0 else "Tanque vazio"
	draw_string(font, Vector2(134, 87), level, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, CREAM if fuel_liters > 0.0 else AMBER)
