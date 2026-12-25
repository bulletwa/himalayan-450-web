extends SceneTree
# godot --path godot --script bench.gd -- <folder> [window]
# Frame times and stills from the same spot every time: full screen, or with "window" at the size given by
# --resolution. Rides a fixed script to a fixed point, freezes it and times each view; then rides on with
# the clock running and reports the average and the worst hundredth of frames.

const DT := 1.0 / 60.0
const RIDE := 540  # steps of the fixed ride: 9 s
const SETTLE := 60
const COUNT := 180
const MOVING := 8.0  # s

var scene: Node
var folder := ""
var frame := 0
var preset := 0
var state := "load"
var started := 0
var last := 0
var times: PackedFloat32Array = []
var order := [3, 0, 1, 2]  # handlebar first, then chase, side, front


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	folder = args[0]
	DirAccess.make_dir_recursive_absolute(folder)
	if not args.has("window"):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)


func _show(which: int) -> void:
	scene.view.preset = which
	scene.view.reset()
	scene._place(0.0, true)
	scene.tunnel.set_speed(scene.sim.telemetry().speed, scene._in_helmet(), 10.0)


func _ride() -> void:
	scene.view.preset = 3
	scene.view.reset()
	for i in RIDE:
		scene.sim.advance(DT, 1.0, 0.0, 0.0, 0.0, true, true, 0.0)
		scene._given = [1.0, 0.0, 0.0]
		scene._place(DT, i == 0)


func _count(kind: int) -> int:
	return RenderingServer.get_rendering_info(kind)


func _process(_delta: float) -> bool:
	frame += 1
	var now := Time.get_ticks_usec()
	match state:
		"load":
			scene.set_physics_process(false)
			if frame > 5 and now > 3000000:  # going full screen takes macOS a moment
				_ride()
				_show(order[0])
				print("window %s, ridden to %.0f km/h" % [root.size, scene.sim.telemetry().speed])
				state = "still"
				frame = 0
		"still":
			if frame == SETTLE:
				started = now
			elif frame == SETTLE + COUNT:
				var ms := (now - started) / 1000.0 / COUNT
				var name: String = scene.View.PRESETS[order[preset]]
				print("still %-10s %6.2f ms %5.1f fps  draws %d  triangles %d" % [name, ms, 1000.0 / ms,
						_count(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
						_count(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
				root.get_texture().get_image().save_png(folder.path_join(name + ".png"))
				preset += 1
				frame = 0
				if preset < order.size():
					_show(order[preset])
				else:
					_show(order[0])
					scene.set_physics_process(true)
					Input.action_press("ui_up")
					state = "moving"
		"moving":
			if frame == SETTLE:
				started = now
			elif frame > SETTLE:
				times.append((now - last) / 1000.0)
				if now - started > MOVING * 1e6:
					var sum := 0.0
					for t in times:
						sum += t
					times.sort()
					var worst := times.slice(int(times.size() * 0.99))
					var tail := 0.0
					for t in worst:
						tail += t
					var ms := sum / times.size()
					print("moving     %6.2f ms %5.1f fps  worst 1%% %6.2f ms  (%d frames, to %.0f km/h)" %
							[ms, 1000.0 / ms, tail / worst.size(), times.size(), scene.sim.telemetry().speed])
					quit()
	last = now
	return false
