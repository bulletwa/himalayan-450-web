extends Control
# The phone's controls: slide a thumb on the left to lean, hold the pads on the right. It follows each
# finger itself, as ordinary buttons take only the first.

signal act(key: int)

const PANEL := Color(0.05, 0.06, 0.08, 0.55)
const EDGE := Color(1.0, 1.0, 1.0, 0.55)
const ACCENT := Color(1.0, 0.72, 0.25)
const FULL_LEAN := 70.0  # points of thumb travel

var steer := 0.0  # -1 to 1
var gas := 0.0
var brake := 0.0
var manual := false  # show the gear pads

var _fingers := {}  # finger: {kind, from, at}


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		release()


func release() -> void:
	_fingers.clear()
	_read()


# Where each pad is: [middle, radius, label].
func pads() -> Dictionary:
	var out := {
		"gas": [Vector2(size.x - 84, size.y - 92), 62.0, "GAS"],
		"brake": [Vector2(size.x - 208, size.y - 70), 50.0, "BRAKE"],
	}
	if manual:
		out["down"] = [Vector2(size.x - 196, size.y - 180), 30.0, "-"]
		out["neutral"] = [Vector2(size.x - 126, size.y - 198), 30.0, "N"]
		out["up"] = [Vector2(size.x - 56, size.y - 198), 30.0, "+"]
	return out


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
	for kind in all:
		if at.distance_to(all[kind][0]) <= all[kind][1] * 1.15:
			if kind == "gas" or kind == "brake":
				_fingers[finger] = {"kind": kind, "from": at, "at": at}
			else:
				act.emit({"down": KEY_Q, "neutral": KEY_N, "up": KEY_E}[kind])
			return
	if at.x < size.x * 0.45 and at.y > 80.0:
		_fingers[finger] = {"kind": "steer", "from": at, "at": at}
	_read()


func _read() -> void:
	steer = 0.0
	gas = 0.0
	brake = 0.0
	for f in _fingers.values():
		match f.kind:
			"steer": steer = clampf((f.at.x - f.from.x) / FULL_LEAN, -1.0, 1.0)
			"gas": gas = 1.0
			"brake": brake = 1.0
	queue_redraw()


func _label(at: Vector2, text: String, height: int, colour := Color.WHITE) -> void:
	var font := ThemeDB.fallback_font
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, height).x
	draw_string(font, at + Vector2(-wide / 2.0, height * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, height, colour)


func _draw() -> void:
	var all := pads()
	for kind in all:
		var at: Vector2 = all[kind][0]
		var radius: float = all[kind][1]
		var down: bool = (kind == "gas" and gas > 0.0) or (kind == "brake" and brake > 0.0)
		draw_circle(at, radius, Color(ACCENT, 0.75) if down else PANEL)
		draw_arc(at, radius, 0.0, TAU, 48, EDGE, 2.0, true)
		_label(at, all[kind][2], 16 if radius > 40.0 else 22, Color.BLACK if down else Color.WHITE)
	var centre := Vector2(100, size.y - 80)
	for f in _fingers.values():
		if f.kind == "steer":
			centre = f.from
	var track := Rect2(centre + Vector2(-FULL_LEAN, -5), Vector2(FULL_LEAN * 2.0, 10))
	draw_rect(track, PANEL)
	var knob := centre + Vector2(steer * FULL_LEAN, 0)
	draw_circle(knob, 30.0, Color(ACCENT, 0.75) if steer != 0.0 else PANEL)
	draw_arc(knob, 30.0, 0.0, TAU, 48, EDGE, 2.0, true)
	_label(centre + Vector2(0, -48), "<  LEAN  >", 14)
