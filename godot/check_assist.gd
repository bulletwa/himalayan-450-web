extends SceneTree
# godot --headless --path godot -s check_assist.gd
# The steering help on the real physics: the bike gets to the line it is given and stays up, at any speed.

const Assist := preload("res://assist.gd")
const DT := 1.0 / 60.0

var sim: SimBike
var frames := 0
var failed := false


func _initialize() -> void:
	sim = SimBike.new()
	root.add_child(sim)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		failed = true
		print("FAIL: ", what)


func _ride(assist: RefCounted, lean: Array, seconds: float, speed: float, arrows: float) -> float:
	var widest := 0.0
	for i in int(seconds / DT):
		var pose: Transform3D = sim.transforms()[0]
		var now: float = sim.telemetry().speed
		var wanted: float = assist.lean(pose, now, arrows, DT)
		lean[0] = move_toward(lean[0], wanted, DT * 1.2)
		var gas := clampf(0.08 + (speed - now) * 0.04, 0.0, 1.0)
		sim.advance(DT, gas, 0.0, 0.0, lean[0], true, true, 0.0)
		widest = maxf(widest, absf(pose.origin.x))
	return widest


func _process(_delta: float) -> bool:
	frames += 1
	if frames < 3:
		return false
	for speed: float in [15.0, 40.0, 70.0, 110.0, 130.0, 155.0]:
		sim.reset(3)
		var assist := Assist.new()
		var lean := [0.0]
		_ride(assist, lean, 8.0, speed, 0.0)
		assist.line = 2.5
		var widest := _ride(assist, lean, 16.0, speed, 0.0)
		var sway := 0.0
		for i in 360:
			_ride(assist, lean, DT, speed, 0.0)
			sway = maxf(sway, absf(rad_to_deg(sim.transforms()[0].basis.get_euler().z)))
		_expect(sway < 0.5, "%d km/h rides straight, without weaving: %.2f degrees" % [speed, sway])
		var x: float = sim.transforms()[0].origin.x
		_expect(not sim.crashed() and absf(x - 2.5) < 0.4 and widest < 3.6, "%d km/h settles on its line: at %.2f, widest %.2f" % [speed, x, widest])
		var line := ""
		if speed >= 70.0:  # slower than this an arrow steers the bike itself: check_handling.gd covers that
			widest = _ride(assist, lean, 3.0, speed, -1.0)
			widest = maxf(widest, _ride(assist, lean, 8.0, speed, 0.0))
			var left: float = sim.transforms()[0].origin.x
			_expect(not sim.crashed() and left < x - 2.0 and widest < 3.9, "%d km/h left arrow moves it left: %.2f to %.2f, widest %.2f" % [speed, x, left, widest])
			widest = _ride(assist, lean, 12.0, speed, 1.0)
			var right: float = sim.transforms()[0].origin.x
			_expect(not sim.crashed() and right > 2.2 and widest < 4.0, "%d km/h right arrow held stays on the road: %.2f, widest %.2f" % [speed, right, widest])
			line = ", after left %.2f, held right %.2f" % [left, right]
		print("%3d km/h: settled %.2f%s" % [speed, x, line])
	print("assist checks ", "FAILED" if failed else "passed")
	quit(1 if failed else 0)
	return true
