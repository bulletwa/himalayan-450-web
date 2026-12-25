extends Control
# What is written over the picture: rider's figures and graphs when asked for, and the garage's notes.
# Coordinates are screen points; main.gd scales the layer to suit.

const SPAN := 480  # samples kept, 8 s at 60 Hz
const GRAPHS := [
	["speed km/h", ["speed"], 0.0, 160.0],
	["engine rpm", ["rpm"], 0.0, 9500.0],
	["lean deg", ["roll"], -50.0, 50.0],
	["suspension mm (front, rear)", ["fork", "rear"], 0.0, 200.0],
	["tyre load N (front, rear)", ["load_front", "load_rear"], 0.0, 4000.0],
]
const COLOURS := [Color(0.35, 0.75, 1.0), Color(1.0, 0.62, 0.25)]
const PANEL := Color(0.05, 0.06, 0.08, 0.72)
const ACCENT := Color(1.0, 0.72, 0.25)

var history: Array[Dictionary] = []
var telemetry := false  # figures and graphs while riding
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


func _text(at: Vector2, text: String, height := 14, colour := Color.WHITE) -> void:
	draw_string(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, height, colour)


func _panel(rect: Rect2) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = PANEL
	box.set_corner_radius_all(10)
	draw_style_box(box, rect)


func _draw_garage() -> void:
	var fit := minf(1.0, minf(size.x / 700.0, size.y / 520.0))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * fit)
	_panel(Rect2(16, 14, 250, 62))
	_text(Vector2(30, 42), "Garage", 24)
	_text(Vector2(30, 64), "showing: %s" % (group if group != "" else "everything"), 13)
	if not stress.is_empty():
		_panel(Rect2(16, 86, 640, 70 + 22 * stress.lines.size()))
		_text(Vector2(30, 112), "stress: %s (estimated geometry, not the real part)" % stress.name, 15, ACCENT)
		for n in stress.lines.size():
			_text(Vector2(30, 138 + 22 * n), stress.lines[n])
		var y: float = 144 + 22 * stress.lines.size()
		for n in 40:
			draw_rect(Rect2(30 + 8 * n, y - 4, 8, 10), Color.from_hsv(0.66 * (1.0 - n / 39.0), 0.9, 0.95))
		_text(Vector2(360, y + 6), "no stress to yield", 12)
		return
	if part.is_empty():
		return
	_panel(Rect2(16, 86, 440, 178))
	_text(Vector2(30, 112), part.name.left(52), 16, ACCENT)
	_text(Vector2(30, 138), ("part number %s" % part.sku if part.sku != "" else "no part number") + ("      %d copies lit" % count if count > 1 else ""))
	if part.mass > 0:
		_text(Vector2(30, 160), "%s,  %.0f g (estimated)" % [String(part.material).replace("_", " "), part.mass])
	_text(Vector2(30, 182), "system: %s" % part.group)
	var trust: String = {"standard": "standard size from its name", "estimated": "shape and position estimated", "nominal": "placeholder shape and position"}.get(part.confidence, "")
	if part.has("node"):
		trust = "shape from the maker's model" if part.listed else "shape from the maker's model, no part number match"
	_text(Vector2(30, 204), trust)
	if part.loose:
		_text(Vector2(30, 226), "position on the bike is a stand-in")
	_text(Vector2(30, 250), "price %s each  (seller's price, not MRP)" % price if price != "" else "no price found", 14,
			Color(0.6, 1.0, 0.6) if price != "" else Color(0.7, 0.7, 0.7))


func _draw() -> void:
	if garage:
		_draw_garage()
		return
	if not telemetry or history.is_empty():
		return
	var d: Dictionary = history.back()
	var fit := minf(1.0, minf(size.x / 1200.0, size.y / 640.0))
	fit = maxf(fit, 0.55)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * fit)
	_panel(Rect2(16, 14, 500, 160))
	_text(Vector2(30, 40), "%4.0f rpm    %4.1f Nm    gear %s" % [d.rpm, d.torque, str(d.gear) if d.gear > 0 else "N"], 18, ACCENT)
	_text(Vector2(30, 66), "lean %5.1f°   steer %5.1f°   bars %5.1f Nm" % [d.roll, d.steer, -d.steer_torque])
	_text(Vector2(30, 88), "fork %3.0f mm   rear %3.0f mm   chain %4.0f N" % [d.fork, d.rear, d.chain])
	_text(Vector2(30, 110), "rear ABS %s   auto shift %s   preload %d" % ["on" if d.abs else "off", "on" if d.auto else "off", d.preload])
	_text(Vector2(30, 132), "%s   coolant %3.0f °C%s   oil %3.0f °C  %.1f bar   %4.1f V" % ["ECO" if d.eco else "PERFORMANCE", d.coolant, " (fan)" if d.fan else "", d.oil, d.oil_bar, d.volts])
	_text(Vector2(30, 154), "manifold %3.0f kPa   spark %2.0f° BTDC   peak %3.0f bar   shake %.1f g   fuel %.3f L" % [d.map_kpa, d.spark, d.peak_bar, d.vibration, d.fuel], 12)
	var at := Vector2(size.x / fit - 256, 68)
	# from the saddle the right mirror needs the lower part of that side
	for graph in GRAPHS.slice(0, 2 if d.get("first_person", false) else GRAPHS.size()):
		var box := Rect2(at, Vector2(240, 72))
		_panel(box)
		var lo: float = graph[2]
		var hi: float = graph[3]
		for series in graph[1].size():
			var points := PackedVector2Array()
			for i in history.size():
				var v := clampf(history[i][graph[1][series]], lo, hi)
				points.append(Vector2(box.position.x + box.size.x * i / (SPAN - 1.0), box.end.y - box.size.y * (v - lo) / (hi - lo)))
			if points.size() > 1:
				draw_polyline(points, COLOURS[series], 1.5)
		_text(at + Vector2(8, 16), graph[0], 12)
		at.y += 80
