extends SceneTree
# godot --headless --path godot -s check_touch.gd -- --touch
# The phone's controls: two thumbs at once reach the bike, and lifting them lets go.

var scene: Node
var frame := 0
var failed := false


func _initialize() -> void:
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		failed = true
		print("FAIL: ", what)


# A finger at a point of the flat layer.
func _finger(index: int, at: Vector2, down := true) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.pressed = down
	event.position = scene.touch.get_global_transform_with_canvas() * at
	root.push_input(event, true)


func _slide(index: int, at: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = scene.touch.get_global_transform_with_canvas() * at
	root.push_input(event, true)


func _process(_delta: float) -> bool:
	frame += 1
	var touch: Control = scene.touch
	match frame:
		3:
			root.size = Vector2i(812, 375)  # a phone on its side; headless starts tiny
		10:
			_expect(scene.on_phone and touch.visible, "the pads are up")
			_expect(scene.speedo.visible, "the dash is up")
			_expect(not scene.dash.telemetry, "no figures until asked for")
			_finger(0, touch.pads().left[0])
			_finger(1, touch.pads().gas[0])
			_expect(touch.steer == -1.0 and touch.gas == 1.0 and touch.brake == 0.0, "arrow and gas together")
			_slide(0, touch.pads().right[0])
			_expect(touch.steer == 1.0, "a thumb slides from one arrow to the other")
		120:
			_expect(scene.throttle > 0.9 and scene.assist.line > 0.5 and scene.lean > 0.01, "they reach the bike: %.2f %.2f %.2f" % [scene.throttle, scene.assist.line, scene.lean])
			_finger(1, touch.pads().gas[0], false)
			_expect(touch.gas == 0.0 and touch.steer == 1.0, "one thumb off leaves the other")
			_finger(0, Vector2.ZERO, false)
			_expect(touch.steer == 0.0, "both off")
			_finger(2, touch.pads().brake[0])
			_expect(touch.brake == 1.0, "brake")
			_slide(2, touch.pads().gas[0])
			_expect(touch.gas == 1.0 and touch.brake == 0.0, "a thumb slides from brake to gas")
			_finger(2, Vector2.ZERO, false)
			scene.menu.act.emit(KEY_J)
			_expect(not scene.assisting, "the menu turns the steering help off")
			scene.menu.act.emit(KEY_T)
			_expect(scene.dash.telemetry, "the menu turns the figures on")
			scene.menu.act.emit(KEY_C)
		125:
			_expect(not scene.auto_shift and touch.pads().has("up"), "gear pads with auto shift off")
			scene.menu.act.emit(KEY_V)
			scene.menu.act.emit(KEY_V)
			scene.menu.act.emit(KEY_V)
		130:
			_expect(not scene.speedo.visible, "no flat dash from the saddle")
			print("touch checks failed" if failed else "touch checks passed")
			quit(1 if failed else 0)
	return false
