extends Control
# Instruments and rolling graphs.

const SPAN := 480  # samples kept, 8 s at 60 Hz
const GRAPHS := [
	["speed km/h", ["speed"], 0.0, 160.0],
	["engine rpm", ["rpm"], 0.0, 9500.0],
	["lean deg", ["roll"], -50.0, 50.0],
	["suspension mm (front, rear)", ["fork", "rear"], 0.0, 200.0],
	["tyre load N (front, rear)", ["load_front", "load_rear"], 0.0, 4000.0],
]
const COLOURS := [Color(0.35, 0.75, 1.0), Color(1.0, 0.62, 0.25)]

var history: Array[Dictionary] = []
var garage := false
var stress := {}
var part := {}
var price := ""
var count := 0  # copies of the chosen part that are lit
var group := ""


func push(data: Dictionary) -> void:
	history.append(data)
	if history.size() > SPAN:
		history.pop_front()
	queue_redraw()


func _text(at: Vector2, text: String, size := 16, colour := Color.WHITE) -> void:
	draw_string_outline(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 4, Color(0, 0, 0, 0.8))
	draw_string(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, colour)


func _draw_garage() -> void:
	_text(Vector2(30, 44), "Garage", 30)
	_text(Vector2(30, 70), "showing: %s" % (group if group != "" else "everything"), 16)
	_text(Vector2(30, size.y - 24), "L parts list   drag look   right-drag slide   scroll zoom   click part   double-click centre   Z reset   X explode   K cutaway   T turn engine   N loose parts   F stress   [ ] systems   G ride", 15)
	if not stress.is_empty():
		draw_rect(Rect2(20, 90, 640, 70 + 22 * stress.lines.size()), Color(0, 0, 0, 0.6))
		_text(Vector2(34, 118), "stress: %s (estimated geometry, not the real part)" % stress.name, 17, Color(1.0, 0.8, 0.3))
		for n in stress.lines.size():
			_text(Vector2(34, 144 + 22 * n), stress.lines[n])
		var y: float = 150 + 22 * stress.lines.size()
		for n in 40:
			draw_rect(Rect2(34 + 8 * n, y - 4, 8, 10), Color.from_hsv(0.66 * (1.0 - n / 39.0), 0.9, 0.95))
		_text(Vector2(364, y + 6), "no stress to yield", 13)
		return
	if part.is_empty():
		return
	draw_rect(Rect2(20, 90, 470, 178), Color(0, 0, 0, 0.6))
	_text(Vector2(34, 118), part.name.left(52), 17, Color(1.0, 0.8, 0.3))
	_text(Vector2(34, 144), ("part number %s" % part.sku if part.sku != "" else "no part number") + ("      %d copies lit" % count if count > 1 else ""))
	_text(Vector2(34, 260), "price %s each  (seller's price, not MRP)" % price if price != "" else "no price found", 16,
			Color(0.6, 1.0, 0.6) if price != "" else Color(0.7, 0.7, 0.7))
	if part.mass > 0:
		_text(Vector2(34, 166), "%s,  %.0f g (estimated)" % [String(part.material).replace("_", " "), part.mass])
	_text(Vector2(34, 188), "system: %s" % part.group)
	var trust: String = {"standard": "standard size from its name", "estimated": "shape and position estimated", "nominal": "placeholder shape and position"}.get(part.confidence, "")
	if part.has("node"):
		trust = "shape from the maker's model" if part.listed else "shape from the maker's model, no part number match"
	_text(Vector2(34, 210), trust)
	if part.loose:
		_text(Vector2(34, 232), "position on the bike is a stand-in")


func _draw() -> void:
	if garage:
		_draw_garage()
		return
	if history.is_empty():
		return
	var d: Dictionary = history.back()
	# panels keep the figures readable against a bright sky
	draw_rect(Rect2(18, 14, 668, 214), Color(0, 0, 0, 0.38))
	draw_rect(Rect2(18, size.y - 66, size.x - 36, 52), Color(0, 0, 0, 0.38))
	_text(Vector2(30, 70), "%3.0f" % maxf(d.speed, 0.0), 58)
	_text(Vector2(150, 70), "km/h", 18)
	_text(Vector2(220, 70), "%d" % d.gear if d.gear > 0 else "N", 58, Color(1.0, 0.8, 0.3))
	_text(Vector2(30, 102), "%4.0f rpm    %4.1f Nm" % [d.rpm, d.torque], 20)
	_text(Vector2(30, 128), "lean %5.1f°   steer %5.1f°   bars %5.1f Nm" % [d.roll, d.steer, -d.steer_torque])
	_text(Vector2(30, 150), "fork %3.0f mm   rear %3.0f mm   chain %4.0f N" % [d.fork, d.rear, d.chain])
	_text(Vector2(30, 172), "rear ABS %s   auto shift %s   preload %d" % ["on" if d.abs else "off", "on" if d.auto else "off", d.preload])
	_text(Vector2(30, 194), "mode %s   coolant %3.0f °C%s   oil %3.0f °C  %.1f bar   %4.1f V" % ["ECO" if d.eco else "PERFORMANCE", d.coolant, " (fan)" if d.fan else "", d.oil, d.oil_bar, d.volts])
	_text(Vector2(30, 216), "manifold %3.0f kPa   spark %2.0f° BTDC   cylinder peak %3.0f bar   shake %.1f g   fuel %.3f L" % [d.map_kpa, d.spark, d.peak_bar, d.vibration, d.fuel])
	var at := Vector2(size.x - 330, 20)
	# from the saddle the right mirror needs the lower part of that side
	for graph in GRAPHS.slice(0, 2 if d.get("first_person", false) else GRAPHS.size()):
		var box := Rect2(at, Vector2(310, 96))
		draw_rect(box, Color(0, 0, 0, 0.55))
		var lo: float = graph[2]
		var hi: float = graph[3]
		for series in graph[1].size():
			var points := PackedVector2Array()
			for i in history.size():
				var v := clampf(history[i][graph[1][series]], lo, hi)
				points.append(Vector2(box.position.x + box.size.x * i / (SPAN - 1.0), box.end.y - box.size.y * (v - lo) / (hi - lo)))
			if points.size() > 1:
				draw_polyline(points, COLOURS[series], 1.5)
		_text(at + Vector2(6, 16), graph[0], 13)
		at.y += 106
	_text(Vector2(30, size.y - 46), "W throttle   Space front brake   S rear brake   A / D steer   Q / E gears   N neutral   F clutch   C auto shift   B rear ABS", 15)
	_text(Vector2(30, size.y - 24), "1-6 preload   R restart   V camera view   drag look   scroll zoom   Z reset view   H rider   M ride mode   G garage", 15)
	if d.crashed:
		_text(Vector2(size.x / 2 - 120, size.y / 2), "Crashed. Press R.", 34, Color(1.0, 0.4, 0.3))
