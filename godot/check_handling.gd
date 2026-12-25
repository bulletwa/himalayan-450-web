extends SceneTree
# godot --headless --fixed-fps 60 --path godot -s check_handling.gd -- --touch
# The whole game, driven as a player drives it: real key and touch events, at walking pace and up. For each
# speed it holds a turn for two seconds and measures what the bike did. On the phone it then lets go: within
# twenty seconds the bike has to be back on the road, pointing along it and upright.

const HOLD := 120  # frames a turn is held
const SPEEDS := [8.0, 15.0, 25.0, 32.0, 40.0, 55.0, 70.0, 110.0]
# By speed: the least a held turn must move the bike across in two seconds (m), and turn it (degrees).
const NEEDS := {8.0: [0.5, 25.0], 15.0: [1.0, 25.0], 25.0: [1.2, 15.0], 32.0: [1.2, 12.0], 40.0: [1.0, 8.0], 55.0: [0.8, 3.0], 70.0: [0.8, 2.0], 110.0: [0.6, 1.0]}

var scene: Node
var cases := []
var at := -1
var step := 0
var frames := 0
var from := Vector2.ZERO  # x, heading in degrees
var turned := 0.0
var moved := 0.0
var sway := 0.0
var gassing := false
var fell := false  # while the turn was held
var against := false  # leaning the other way while the arrow was still held
var failed := false


func _initialize() -> void:
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)
	for how in ["arrows", "keys"]:
		for speed: float in SPEEDS:
			for way: int in [-1, 1]:
				cases.append([how, speed, way])


func _finger(index: int, pad: String, down: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.pressed = down
	event.position = scene.touch.get_global_transform_with_canvas() * scene.touch.pads()[pad][0]
	root.push_input(event, true)


func _key(code: int, down: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = down
	Input.parse_input_event(event)


func _gas(how: String, down: bool) -> void:
	if how == "arrows":
		gassing = scene.touch.gas > 0.0  # the pads let go by themselves at a crash or a menu
	if down != gassing:
		gassing = down
		if how == "arrows":
			_finger(1, "gas", down)
		else:
			_key(KEY_W, down)


func _steer(how: String, way: int, down: bool) -> void:
	if how == "arrows":
		_finger(0, "left" if way < 0 else "right", down)
	else:
		_key(KEY_A if way < 0 else KEY_D, down)


func _where() -> Vector2:
	var pose: Transform3D = scene.sim.transforms()[0]
	var forward := -pose.basis.z
	return Vector2(pose.origin.x, rad_to_deg(atan2(forward.x, -forward.z)))


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 3:
		root.size = Vector2i(812, 375)
	if frames < 10:
		return false
	if at < 0 or step > HOLD + 900 + 1200:
		if at >= 0:
			_report()
		at += 1
		if at == cases.size():
			print("handling checks ", "FAILED" if failed else "passed")
			quit(1 if failed else 0)
			return true
		_gas(cases[maxi(at - 1, 0)][0], false)
		scene.menu.close()
		scene._act(KEY_R)
		step = 0
		sway = 0.0
	var how: String = cases[at][0]
	var speed: float = cases[at][1]
	var way: int = cases[at][2]
	step += 1
	if step == 1:  # arrows are the phone's, keys the computer's, where nothing steers for you
		scene.on_phone = how == "arrows"
	var now: float = scene.sim.telemetry().speed
	_gas(how, now < speed and scene.throttle < clampf(0.1 + (speed - now) * 0.04, 0.0, 1.0))
	if step == 900:  # fifteen seconds to reach the speed
		from = _where()
		_steer(how, way, true)
	elif step == 900 + HOLD:
		var here := _where()
		moved = (here.x - from.x) * way
		turned = wrapf(here.y - from.y, -180.0, 180.0) * way
		_steer(how, way, false)
		fell = scene.sim.crashed()
		against = how == "arrows" and speed <= 45.0 and scene.lean * way < 0.0
	elif step > HOLD + 900 + 1020:  # the last few seconds
		var pose: Transform3D = scene.sim.transforms()[0]
		sway = maxf(sway, absf(rad_to_deg(pose.basis.get_euler().z)))
	return false


func _report() -> void:
	var how: String = cases[at][0]
	var speed: float = cases[at][1]
	var side := "left " if cases[at][2] < 0 else "right"
	var need: Array = NEEDS[speed]
	var wrong := ""
	if fell or (how == "arrows" and scene.sim.crashed()):
		wrong = "crashed"
	elif against:
		wrong = "leans against the arrow"
	elif moved < need[0] or turned < need[1]:
		wrong = "barely turns"
	elif how == "arrows" and sway > 1.5:
		wrong = "does not settle"
	elif how == "arrows" and (absf(_where().x) > 3.5 or absf(_where().y) > 5.0):
		wrong = "does not come back: x %.1f, heading %.0f" % [_where().x, _where().y]
	failed = failed or wrong != ""
	print("%-6s %3d km/h %s: across %6.2f m, turned %6.1f deg, sway after %4.1f  %s" % [how, speed, side, moved, turned, sway, "FAIL " + wrong if wrong != "" else "ok"])
