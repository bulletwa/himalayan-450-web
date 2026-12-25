extends SceneTree
# godot --path godot --script record_ride.gd -- <folder> [side]
# A scripted ride seen from the rider's eyes (or, with "side", from low on the left for the gear foot),
# saved as consecutive frames with a log of what the bike was doing in each, to set beside footage.

const DT := 1.0 / 60.0
const EVERY := 3  # frames of the ride to each one saved

# s, what happens
const ACTIONS := [[1.5, "n"], [3.5, "down"], [6.5, "up"], [8.5, "up"], [10.0, "up"], [11.5, "up"], [13.0, "up"],
		[15.0, "down"], [15.8, "down"], [16.6, "down"], [17.4, "down"], [18.4, "down"], [21.0, "n"]]

var scene: Node
var folder := ""
var side := false
var frame := 0
var next := 0
var log_file: FileAccess


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	folder = args[0]
	side = args.size() > 1 and args[1] == "side"
	DirAccess.make_dir_recursive_absolute(folder)
	log_file = FileAccess.open(folder.path_join("log.txt"), FileAccess.WRITE)
	root.size = Vector2i(1600, 900)
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)


func _process(_delta: float) -> bool:
	frame += 1
	if frame < 3:
		scene.set_process(false)
		scene.set_physics_process(false)
		scene.view.preset = scene.View.PRESETS.find("handlebar")
		scene.view.reset()
		return false
	var t := (frame - 3) * DT
	var gas := 0.0
	var brake := 0.0
	if t > 2.0 and t < 2.8:
		gas = 0.35  # blip in neutral
	elif t > 4.5 and t < 14.0:
		gas = 0.55
	if t > 14.0 and t < 20.0:
		brake = 0.35
	while next < ACTIONS.size() and t >= ACTIONS[next][0]:
		match ACTIONS[next][1]:
			"n": scene.sim.neutral()
			"up": scene.sim.shift(true)
			"down": scene.sim.shift(false)
		next += 1
	scene.sim.advance(DT, gas, brake, brake, 0.0, true, false, 0.0)
	scene._given = [gas, brake, brake]
	scene._place(DT, false)
	if side:
		var bike: Transform3D = scene.parts[0].global_transform * (scene.design[0] as Transform3D).affine_inverse()
		scene.camera.fov = 40.0
		scene.camera.position = bike * Vector3(-1.5, 0.6, -0.9)
		scene.camera.look_at(bike * Vector3(-0.2, 0.3, -0.6))
		scene.rider.own_eyes(false)
		scene.face.visible = false
	scene.tunnel.set_speed(scene.sim.telemetry().speed, not side, DT)
	scene.mirrors.update(scene.camera)  # _process is off, and this is where it would be done
	if frame % EVERY == 0 and frame > 6:
		var now: Dictionary = scene.sim.telemetry()
		var c: RefCounted = scene.controls
		log_file.store_line("%05.2f gear %d speed %.0f clutch %.2f front %.2f reach %.1f %.1f foot %.2f" %
				[t, now.gear, now.speed, c.clutch, c.front, c.reach_clutch, c.reach_front, c.shift])
		root.get_texture().get_image().save_png(folder.path_join("%05d.png" % int(round(t * 100.0))))
	if t > 22.5:
		quit()
	return false
