extends Control
# The phone's controls: two arrows under the left thumb, throttle and brake under the right. It follows each
# finger itself, as ordinary buttons take only the first, and a thumb may slide from one pad to the next.

signal act(key: int)

const PANEL := Color(0.04, 0.05, 0.07, 0.42)
const EDGE := Color(1.0, 1.0, 1.0, 0.7)
const ACCENT := Color(1.0, 0.72, 0.25)
const STOP := Color(0.95, 0.33, 0.27)

var steer := 0.0  # -1 to 1
var gas := 0.0
var brake := 0.0
var manual := false  # show the gear pads

var _fingers := {}  # finger: {side, at}


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		release()


func release() -> void:
	_fingers.clear()
	_read()


# Where each pad is: [middle, radius, side].
func pads() -> Dictionary:
	var r := clampf(size.y * 0.14, 46.0, 66.0)
	var out := {
		"left": [Vector2(r + 18.0, size.y - r - 20.0), r, "steer"],
		"right": [Vector2(r * 3.0 + 40.0, size.y - r - 20.0), r, "steer"],
		"gas": [Vector2(size.x - r * 1.1 - 16.0, size.y - r * 1.55 - 18.0), r * 1.1, "pedal"],
		"brake": [Vector2(size.x - r * 3.15 - 34.0, size.y - r - 14.0), r, "pedal"],
	}
	if manual:
		var top: float = out.gas[0].y - r * 1.1 - 42.0
		out["down"] = [Vector2(size.x - 190.0, top), 30.0, "gear"]
		out["neutral"] = [Vector2(size.x - 120.0, top), 30.0, "gear"]
		out["up"] = [Vector2(size.x - 50.0, top), 30.0, "gear"]
	return out


# The pad of one side that a finger is on: the nearest within a generous reach.
func _under(at: Vector2, side: String, all: Dictionary) -> String:
	var best := ""
	var nearest := 1.45
	for kind in all:
		if all[kind][2] == side:
			var off: float = at.distance_to(all[kind][0]) / all[kind][1]
			if off < nearest:
				nearest = off
				best = kind
	return best


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		var at: Vector2 = get_global_transform_with_canvas().affine_inverse() * event.position
		if event is InputEventScreenDrag:
			if _fingers.has(event.index):
				_fingers[event.index].at = at
		elif event.pressed:
			press(event.index, at)
		else:
			_fingers.erase(event.index)
		_read()


func press(finger: int, at: Vector2) -> void:
	var all := pads()
	var gear := _under(at, "gear", all)
	if gear != "":
		act.emit({"down": KEY_Q, "neutral": KEY_N, "up": KEY_E}[gear])
		return
	for side in ["steer", "pedal"]:
		if _under(at, side, all) != "":
			_fingers[finger] = {"side": side, "at": at}
			Input.vibrate_handheld(12)
	_read()


func _read() -> void:
	steer = 0.0
	gas = 0.0
	brake = 0.0
	var all := pads()
	for f in _fingers.values():
		match _under(f.at, f.side, all):
			"left": steer -= 1.0
			"right": steer += 1.0
			"gas": gas = 1.0
			"brake": brake = 1.0
	steer = clampf(steer, -1.0, 1.0)
	queue_redraw()


func _label(at: Vector2, text: String, height: int, colour := Color.WHITE) -> void:
	var font := ThemeDB.fallback_font
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, height).x
	draw_string(font, at + Vector2(-wide / 2.0, height * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, height, colour)


func _arrow(at: Vector2, r: float, way: float, colour: Color) -> void:
	var points := PackedVector2Array([at + Vector2(-way * r * 0.18, -r * 0.38), at + Vector2(way * r * 0.26, 0), at + Vector2(-way * r * 0.18, r * 0.38)])
	draw_polyline(points, colour, r * 0.16, true)


func _draw() -> void:
	var all := pads()
	for kind in all:
		var at: Vector2 = all[kind][0]
		var r: float = all[kind][1]
		var down: bool = (kind == "gas" and gas > 0.0) or (kind == "brake" and brake > 0.0) \
				or (kind == "left" and steer < 0.0) or (kind == "right" and steer > 0.0)
		var tint := STOP if kind == "brake" else ACCENT
		if down:
			draw_circle(at, r * 1.14, Color(tint, 0.22), true, -1.0, true)
		draw_circle(at, r, Color(tint, 0.85) if down else PANEL, true, -1.0, true)
		draw_circle(at, r, tint if down or kind == "gas" or kind == "brake" else EDGE, false, 2.5, true)
		var ink := Color(0.08, 0.06, 0.03) if down else Color.WHITE
		match kind:
			"left": _arrow(at, r, -1.0, ink)
			"right": _arrow(at, r, 1.0, ink)
			"gas": _label(at, "GAS", 20, ink)
			"brake": _label(at, "BRAKE", 17, ink)
			"down": _label(at, "-", 24, ink)
			"neutral": _label(at, "N", 20, ink)
			"up": _label(at, "+", 24, ink)
