extends Node3D
# Scene, controls and camera. All physics is in the SimBike node (Rust).

const MAX_LEAN := deg_to_rad(42.0)

var sim: SimBike
var parts: Array[Node3D] = []
var camera := Camera3D.new()
var dash: Control
const PartList := preload("res://partlist.gd")
var list: PartList
var throttle := 0.0
var lean := 0.0
var clutch_hold := 0.0  # the rider's own pull on the clutch lever, 0 to 1
var abs_rear := true
var auto_shift := true
var preload_notch := 3
var demo := ""
var eco := false
const Helmet := preload("res://helmet.gd")
const Tunnel := preload("res://tunnel.gd")
var sound := Helmet.new()
var tunnel := Tunnel.new()
const Mirrors := preload("res://mirrors.gd")
var mirrors := Mirrors.new()

const Parts := preload("res://parts.gd")
const Stress := preload("res://stress.gd")
var stress: Stress
var model: Parts
var design: Array
var garage := false
var turning := false
var crank := 0.0
var explode_target := 0.0
const Scenery := preload("res://scenery.gd")
const View := preload("res://camera.gd")
var view := View.new()
var picked := {}
var tour := ""
var tour_time := 0.0
const Rider := preload("res://rider.gd")
const Controls := preload("res://controls.gd")
var controls := Controls.new()
const Cluster := preload("res://cluster.gd")
var cluster := Cluster.new()  # the screen on the bike itself
var face := Polygon2D.new()  # that screen again at full resolution, in the rider's view
var _given := [0.0, 0.0, 0.0]  # throttle and both brakes, as last given to the simulation
var rider: Rider
var show_rider := true
var world_env: WorldEnvironment
var outdoor_env: Environment
var studio_env: Environment
var outdoors: Node3D
var studio: Node3D
var outdoor_lights: Array = []
var studio_lights: Array = []


# The browser rides a light copy of the bike and brings out the full one for the garage (web/bake.gd makes both).
var baked := OS.has_feature("web") or OS.get_cmdline_user_args().has("--baked")
var ride_bike: Parts
var garage_bike: Parts
var _full_path := "res://assets/full.scn"  # a browser build leaves it beside the page instead
var _notice: Label
var hud := Control.new()  # everything flat, laid out in screen points
var menu := preload("res://hud_menu.gd").new()
var touch := preload("res://touch.gd").new()
var assist := preload("res://assist.gd").new()
var assisting := true  # the phone's steering help
var perf: Label  # frame figures, asked for with ?perf=1
var speedo := TextureRect.new()  # the round dash again, in the corner
var on_phone := false
var _points := 1.0  # screen pixels to a point


# The full bike is 61 MB that only the garage needs: fetched the first time somebody goes there. The browser
# does the downloading, as Godot's own downloader takes only one small piece of it each frame.
func _fetch_full() -> void:
	if _notice != null:
		if JavaScriptBridge.eval("window.fullBike.error") == null:
			return  # still on its way
		_notice.get_parent().queue_free()
	var layer := CanvasLayer.new()
	add_child(layer)
	_notice = Label.new()
	_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_notice.position.y = 120
	_notice.add_theme_font_size_override("font_size", 36)
	_notice.add_theme_color_override("font_outline_color", Color.BLACK)
	_notice.add_theme_constant_override("outline_size", 8)
	layer.add_child(_notice)
	JavaScriptBridge.eval("""
		window.fullBike = {got: 0, data: null, error: null};
		(async () => {
			const reply = await fetch('full.scn');
			if (!reply.ok) throw new Error(reply.status);
			const reader = reply.body.getReader(), parts = [];
			for (let r = await reader.read(); !r.done; r = await reader.read()) {
				parts.push(r.value);
				window.fullBike.got += r.value.length;
			}
			window.fullBike.data = await new Blob(parts).arrayBuffer();
		})().catch(e => window.fullBike.error = String(e));
	""", true)


func _process_fetch() -> void:
	if _notice == null:
		return
	if JavaScriptBridge.eval("window.fullBike.error") != null:
		_notice.text = "The garage did not arrive. Press G to try again."
	elif JavaScriptBridge.eval("window.fullBike.data !== null"):
		var file := FileAccess.open("user://full.scn", FileAccess.WRITE)
		file.store_buffer(JavaScriptBridge.eval("window.fullBike.data"))
		file.close()
		JavaScriptBridge.eval("window.fullBike.data = null")
		_full_path = "user://full.scn"
		_notice.get_parent().queue_free()
		_notice = null
		_set_garage(true)
	else:
		_notice.text = "Fetching the garage… %d MB" % (int(JavaScriptBridge.eval("window.fullBike.got")) / 1000000)


func _other_bike(indoors: bool) -> void:
	if indoors and garage_bike == null:
		garage_bike = Parts.new()
		garage_bike.load_baked(parts, design, _full_path)
		list.load_parts(garage_bike.items, garage_bike.price)
	model.put_away()
	model = garage_bike if indoors else ride_bike
	cluster.move_to(model.items)


func _ready() -> void:
	sim = SimBike.new()
	add_child(sim)
	_build_world()
	_build_bike()
	design = sim.transforms()
	if baked:
		model = Parts.new()
		model.load_baked(parts, design, "res://assets/light.scn")
		ride_bike = model
	elif Parts.available():
		model = Parts.new()
		model.build(parts, design)
	if Stress.available():
		stress = Stress.new()
		add_child(stress)
	camera.fov = 60.0
	add_child(camera)
	camera.cull_mask &= ~Rider.OWN_BODY  # what the rider cannot see of themself; the mirrors can
	add_child(mirrors)
	if model != null:
		mirrors.build(model.items, outdoor_env)
		controls.build(model.items)
		cluster.picture(self)  # the viewport is main's own, whichever bike is out
		if cluster.build(model.items):
			cluster.sharpen(face)
	view.reset()  # the camera starts with the garage's angle otherwise
	var blur := CanvasLayer.new()  # under the dashboard, which stays sharp
	add_child(blur)
	blur.add_child(tunnel)
	blur.add_child(face)  # over the blur, which would soften it
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(hud)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	speedo.texture = cluster.picture(self)
	speedo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	speedo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(speedo)
	dash = preload("res://dash.gd").new()
	dash.set_anchors_preset(Control.PRESET_FULL_RECT)
	dash.mouse_filter = Control.MOUSE_FILTER_IGNORE  # or the overlay eats clicks and drags meant for the garage
	hud.add_child(dash)
	list = PartList.new()
	list.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	list.offset_right = -12
	list.offset_top = 12
	list.visible = false
	hud.add_child(touch)
	touch.set_anchors_preset(Control.PRESET_FULL_RECT)
	touch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	touch.act.connect(_act)
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu.has_garage = model != null
	hud.add_child(menu)
	menu.act.connect(_act)
	hud.add_child(list)
	if model != null:
		if not baked:
			list.load_parts(model.items, model.price)
		list.chosen.connect(_from_list)
	# "--demo <folder>" rides a short script and saves screenshots, for checking without hands.
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2 and args[0] == "--demo":
		demo = args[1]
	if args.size() >= 2 and args[0] == "--tour" and model != null:
		tour = args[1]
		_set_garage(true)
	add_child(sound)
	_place(0.0, true)
	get_window().size_changed.connect(_draw_size)
	_draw_size()
	# the browser answers yes and no as 1 and 0
	if args.has("--touch") or (OS.has_feature("web") and bool(JavaScriptBridge.eval("window.matchMedia('(pointer: coarse)').matches"))):
		_use_touch()
	if args.has("--perf") or (OS.has_feature("web") and bool(JavaScriptBridge.eval("location.search.includes('perf=1')"))):
		perf = Label.new()
		perf.position = Vector2(14, 10)
		perf.add_theme_color_override("font_outline_color", Color.BLACK)
		perf.add_theme_constant_override("outline_size", 6)
		hud.add_child(perf)
	# the keys, the first time only; not when a script is driving
	if not on_phone and args.is_empty() and not _driven() and not FileAccess.file_exists("user://help_seen"):
		menu.help.call_deferred()
		FileAccess.open("user://help_seen", FileAccess.WRITE)


# The 3D picture is drawn at no more than 1080 lines and scaled up to the window; the instruments and
# lettering laid over it stay at the window's own size. Scaling up builds on the frames before: from one
# frame alone the lettering on the switches breaks up. It smooths edges itself and does not take MSAA.
func _draw_size() -> void:
	_lay_hud()
	var share := minf(1.0, 1080.0 / get_window().size.y)
	var view_port := get_viewport()
	# a browser has only the Compatibility renderer: no MetalFX, so plain scaling and MSAA
	var metal := RenderingServer.get_current_rendering_method() != "gl_compatibility"
	view_port.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL if share < 1.0 and metal else Viewport.SCALING_3D_MODE_BILINEAR
	view_port.msaa_3d = Viewport.MSAA_DISABLED if share < 1.0 and metal else Viewport.MSAA_2X
	view_port.scaling_3d_scale = share
	view_port.texture_mipmap_bias = log(share) / log(2.0)  # or pictures and lettering go soft when scaled up
	if model != null:
		model.small_shadows(garage)


# The flat layer is drawn in screen points, so that buttons and words are the same size on any screen.
func _lay_hud() -> void:
	var window := Vector2(get_window().size)
	var logical := get_viewport().get_visible_rect().size
	_points = maxf(DisplayServer.screen_get_scale(), 1.0)  # in a browser, its device pixel ratio
	var points := window / _points
	hud.scale = logical / points
	hud.size = points
	if list != null:
		list.offset_left = -minf(420.0, points.x * 0.55)
		list.offset_bottom = -12.0


# Run by a test or recording script, or without a screen.
func _driven() -> bool:
	return DisplayServer.get_name() == "headless" or OS.get_cmdline_args().has("-s") or OS.get_cmdline_args().has("--script")


func _use_touch() -> void:
	on_phone = true
	menu.touch = true


func _upright() -> bool:
	return on_phone and get_window().size.y > get_window().size.x


# Which flat pieces are up, and where the dash sits.
func _show_hud() -> void:
	var points := hud.size
	var upright := _upright()
	touch.visible = on_phone and not garage and not upright and not menu.is_open() and not sim.crashed()
	touch.manual = not auto_shift
	touch.queue_redraw()
	speedo.visible = not garage and not _in_helmet() and not upright
	var side := clampf(points.y * 0.34, 115.0, 150.0) if on_phone else clampf(points.y * 0.3, 150.0, 280.0)
	speedo.size = Vector2(side, side)
	speedo.position = Vector2((points.x - side) / 2.0, points.y - side - 8.0) if on_phone else points - Vector2(side + 20.0, side + 20.0)
	if perf != null and Engine.get_process_frames() % 15 == 0:
		var fps := Engine.get_frames_per_second()
		perf.text = "%d fps  %.1f ms\n%d draws  %dk triangles\n%d x %d at %.2f" % [fps, 1000.0 / maxf(fps, 1.0),
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
				Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0,
				get_window().size.x, get_window().size.y, _points]
	if perf != null and OS.has_feature("web"):  # where the bike is, for tools/e2e.js to read
		var pose: Transform3D = sim.transforms()[0]
		JavaScriptBridge.eval("window.bike = {x: %f, z: %f, heading: %f, speed: %f, crashed: %s}" % [pose.origin.x, pose.origin.z,
				rad_to_deg(atan2(-pose.basis.z.x, pose.basis.z.z)), sim.telemetry().speed, "true" if sim.crashed() else "false"])
	menu.show_state({"abs": abs_rear, "auto": auto_shift, "eco": eco, "preload": preload_notch, "telemetry": dash.telemetry, "assist": assisting,
			"garage": garage, "crashed": sim.crashed(), "upright": upright, "beside": list.size.x + 12.0 if list.visible else 0.0})


func _physics_process(delta: float) -> void:
	_process_fetch()
	_show_hud()
	if garage or _upright():
		return
	var gas := Input.get_action_strength("ui_up")
	var front := 0.0
	var rear := 0.0
	var steer := 0.0
	if Input.is_physical_key_pressed(KEY_W):
		gas = 1.0
	if Input.is_physical_key_pressed(KEY_SPACE):
		front = 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		rear = 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		steer -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		steer += 1.0
	for pad in Input.get_connected_joypads():
		var stick := Input.get_joy_axis(pad, JOY_AXIS_LEFT_X)
		if absf(stick) > 0.08:
			steer = stick
		gas = maxf(gas, Input.get_joy_axis(pad, JOY_AXIS_TRIGGER_RIGHT))
		front = maxf(front, Input.get_joy_axis(pad, JOY_AXIS_TRIGGER_LEFT))
		if Input.is_joy_button_pressed(pad, JOY_BUTTON_A):
			rear = 1.0
	if touch.visible:
		gas = maxf(gas, touch.gas)
		front = maxf(front, touch.brake * 0.8)
		rear = maxf(rear, touch.brake)
	if gas > 0.5 and menu.helping():
		menu.close()
	if demo != "":
		var t: float = sim.telemetry().time
		gas = 0.6 if t < 14.0 else 0.0
		steer = 0.6 if t > 7.0 and t < 11.0 else 0.0
		front = 0.6 if t > 14.0 else 0.0
	# Keys are on or off; a hand is not.
	throttle = move_toward(throttle, gas, delta * (3.0 if gas > throttle else 8.0))
	# Under thumbs the bike holds the road by itself; keys and sticks lean it directly, as always.
	var pose: Transform3D = sim.transforms()[0]
	var wanted := steer * MAX_LEAN
	if touch.visible and assisting and steer == 0.0 and demo == "":
		wanted = assist.lean(pose, sim.telemetry().speed, touch.steer, delta)
	else:
		assist.line = clampf(pose.origin.x, -assist.REACH, assist.REACH)
		if touch.visible and steer == 0.0:
			wanted = touch.steer * MAX_LEAN * 0.6  # an arrow is all or nothing
	lean = move_toward(lean, wanted, delta * 1.2)
	var hold := Input.is_physical_key_pressed(KEY_F)
	for pad in Input.get_connected_joypads():
		hold = hold or Input.is_joy_button_pressed(pad, JOY_BUTTON_B)
	clutch_hold = move_toward(clutch_hold, float(hold), delta * (8.0 if hold else 2.5))  # in fast, out gently
	sim.advance(delta, throttle, front, rear, lean, abs_rear, auto_shift, clutch_hold)
	_given = [throttle, front, rear]
	var speed: float = sim.telemetry().speed
	# the simulation stops at a crash and leaves the last speed standing, so the wind must not follow it
	sound.push(sim.audio(), 0.0 if sim.crashed() else speed, _in_helmet(), delta)
	tunnel.set_speed(speed, _in_helmet(), delta)
	_place(delta, false)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed and not on_phone:
		_use_touch()
	var clicked := view.input(event, camera)
	if garage and clicked != "":
		list.search.release_focus()
		var hit := model.pick(camera.project_ray_origin(event.position), camera.project_ray_normal(event.position))
		_choose(hit)
		list.reveal(hit)
		if clicked == "focus":
			_focus(hit)
	var key := 0
	if event is InputEventKey and event.pressed and not event.echo:
		key = event.physical_keycode
		if event.unicode == 63:  # "?" wherever the layout puts it
			key = KEY_SLASH
	elif event is InputEventJoypadButton and event.pressed:
		key = {JOY_BUTTON_RIGHT_SHOULDER: KEY_E, JOY_BUTTON_LEFT_SHOULDER: KEY_Q, JOY_BUTTON_START: KEY_R, JOY_BUTTON_X: KEY_N}.get(event.button_index, 0)
	if key != 0:
		_act(key)


# What a key, a pad button or a button on the screen does.
func _act(key: int) -> void:
	match key:
		KEY_ESCAPE:
			menu.close()
			return
		KEY_SLASH, KEY_F1:
			menu.help()
			return
		KEY_G:
			if model != null:
				_set_garage(not garage)
			return
		KEY_Z:
			view.reset()
			return
		KEY_H:
			show_rider = not show_rider
			_show_rider()
			return
	if garage:
		_garage_key(key)
		return
	match key:
		KEY_E: sim.shift(true)
		KEY_Q: sim.shift(false)
		KEY_N: sim.neutral()
		KEY_B: abs_rear = not abs_rear
		KEY_J: assisting = not assisting
		KEY_C: auto_shift = not auto_shift
		KEY_R:
			_restart()
		KEY_T: dash.telemetry = not dash.telemetry
		KEY_M:
			eco = not eco
			sim.set_eco(eco)
		KEY_V: view.next_preset()
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			preload_notch = key - KEY_0
			_restart()


func _restart() -> void:
	sim.reset(preload_notch)
	sim.set_eco(eco)
	rider.settle()
	controls.reset()
	assist.reset()


# Outermost points of the bike, per body, in design axes: what touches the road first when it goes over.
const OUTLINE := {
	0: [Vector3(0.27, 0.95, -1.05), Vector3(-0.27, 0.95, -1.05), Vector3(0.29, 0.32, -0.59), Vector3(-0.29, 0.32, -0.59),
		Vector3(0.2, 0.4, -0.8), Vector3(-0.2, 0.4, -0.8), Vector3(0.25, 0.45, -0.15), Vector3(-0.2, 0.93, 0.25), Vector3(0.2, 0.93, 0.25), Vector3(0.0, 0.17, -0.75)],
	2: [Vector3(0.43, 1.15, -0.98), Vector3(-0.43, 1.15, -0.98), Vector3(0.34, 1.38, -1.0), Vector3(-0.34, 1.38, -1.0), Vector3(0.0, 1.3, -1.3)],
}


# How far the bike drawn where the simulation left it would be under the ground.
func _sunk(poses: Array) -> float:
	var lowest := 0.0
	for body in OUTLINE:
		for point in OUTLINE[body]:
			var at: Vector3 = poses[body] * ((design[body] as Transform3D).affine_inverse() * point)
			lowest = minf(lowest, at.y - sim.ground(at.x, at.z))
	for wheel in [4, 6]:
		var c: Vector3 = poses[wheel].origin
		var side: Vector3 = poses[wheel].basis.x
		var down := (Vector3.DOWN - side * Vector3.DOWN.dot(side)).normalized()
		var at := c + down * 0.33
		lowest = minf(lowest, at.y - sim.ground(at.x, at.z))
	return -lowest


func _place(delta: float, snap: bool) -> void:
	var poses := sim.transforms()
	if sim.crashed():
		var lift := Vector3.UP * _sunk(poses)
		for i in poses.size():
			poses[i].origin += lift
	for i in parts.size():
		parts[i].global_transform = poses[i]
	if model != null:
		var state := sim.telemetry()
		model.fork_move = _fork_move()
		model.update(state.crank, state.swing, state.rear_angle * 47.0 / 15.0, poses[0], design[0])
	var moved := func(i: int) -> Transform3D: return poses[i] * (design[i] as Transform3D).affine_inverse()
	var now := sim.telemetry()
	if delta > 0.0 and not sim.crashed():
		controls.step(delta, _given[0], _given[1], _given[2], now.speed, now.clutch, now.shift_time, now.shift_stroke, rider.stand > 0.1)
	if model != null:
		controls.apply()
	var ride := {"speed": now.speed, "controls": controls, "turn": lean / MAX_LEAN}
	rider.pose(moved.call(0), moved.call(1), moved.call(2), delta, ride, sim.crashed(), sim.ground)
	rider.own_eyes(_in_helmet())
	view.place_ride(camera, poses[0], delta, snap, sim.ground, sim.crashed(), rider.eye_offset, rider.look, rider.stand)
	camera.fov = 68.0 if _in_helmet() else 60.0  # wide enough from the saddle to take in both hands
	var data := sim.telemetry()
	data.merge({"crashed": sim.crashed(), "abs": abs_rear, "auto": auto_shift, "preload": preload_notch, "eco": eco, "first_person": _in_helmet()})
	dash.push(data)
	cluster.push(data)
	cluster.lay(face, camera, _in_helmet() and not garage)


# Seeing and hearing as the rider does: the handlebar view, until the rider comes off.
func _in_helmet() -> bool:
	return View.PRESETS[view.preset] == "handlebar" and not sim.crashed()


# The sliders' place in the upper fork now, against the design, in design axes.
func _fork_move() -> Vector3:
	var now: Vector3 = parts[2].global_transform.affine_inverse() * parts[3].global_transform.origin
	var drawn: Vector3 = (design[2] as Transform3D).affine_inverse() * (design[3] as Transform3D).origin
	return (design[2] as Transform3D).basis * (now - drawn)


func _process(delta: float) -> void:
	if garage:
		_garage_frame(delta)
	else:
		mirrors.update(camera)
	if demo == "":
		return
	var t: float = sim.telemetry().time
	for shot in [1.0, 6.0, 9.5, 15.0]:
		var path := "%s/shot_%02d.png" % [demo, int(shot)]
		if t >= shot and not FileAccess.file_exists(path):
			get_viewport().get_texture().get_image().save_png(path)
	if t > 16.0:
		get_tree().quit()


# --- Garage -------------------------------------------------------------------

func _set_garage(on: bool) -> void:
	if baked and on != garage:
		if on and garage_bike == null and not ResourceLoader.exists(_full_path):
			_fetch_full()
			return
		_other_bike(on)
	garage = on
	tunnel.clear()
	if on:
		controls.rest()
	if on:
		mirrors.set_live(false)
	sim.reset(preload_notch)
	sim.set_eco(eco)
	_choose({})
	model.explode = 0.0
	model.cut = false
	model.only = ""
	explode_target = 0.0
	turning = false
	while stress != null and stress.current >= 0:
		_show_stress()
	_show_rider()
	view.enter(on)
	_set_scene(on)
	face.visible = false
	if model != null:
		model.small_shadows(on)
	camera.fov = 34.0 if on else 60.0
	dash.garage = on
	list.visible = on and list.visible
	view.centre_shift = 0.0
	dash.history.clear()
	if not on:
		_place(0.0, true)
	dash.queue_redraw()


# Centre on parts and come close to them; on nothing, take the whole bike back.
func _focus(item: Dictionary) -> void:
	_frame_on([] if item.is_empty() else [item])


func _frame_on(items: Array) -> void:
	if items.is_empty():
		view.reset()
		return
	var box := AABB()
	for i in items.size():
		var node: MeshInstance3D = items[i].node
		var one: AABB = node.global_transform * node.mesh.get_aabb()
		box = one if i == 0 else box.merge(one)
	view.pan = box.get_center() - model.CENTRE - Vector3.UP * 0.75 * model.explode
	view.reach = clampf(box.get_longest_axis_size() * 3.0, 0.6, 4.0) / (1.0 + 0.9 * model.explode)


# A row of the list: light those parts and bring the camera to them.
func _from_list(items: Array) -> void:
	picked = {} if items.is_empty() else items[0]
	model.only = ""
	model.highlight(items)
	dash.part = {} if items.is_empty() else items[0].info
	dash.price = "" if items.is_empty() else model.price(items[0].info.sku)
	dash.count = items.size()
	model.update(crank, 0.0, crank * 0.2, sim.transforms()[0], design[0])  # where they are, before looking
	_frame_on(items)
	dash.queue_redraw()


# The rider gets off in the garage.
func _show_rider() -> void:
	rider.visible = show_rider and not garage


func _garage_key(key: int) -> void:
	match key:
		KEY_X: explode_target = 0.0 if explode_target > 0.0 else 1.0
		KEY_K: model.cut = not model.cut
		KEY_T: turning = not turning
		KEY_N: model.placeholders = not model.placeholders
		KEY_L:
			list.visible = not list.visible
			view.centre_shift = 0.16 if list.visible else 0.0  # keep the bike clear of the list
			if not list.visible:
				_choose({})
		KEY_F:
			if stress != null:
				_show_stress()
		KEY_BRACKETLEFT, KEY_BRACKETRIGHT:
			var choices: Array = [""] + model.groups
			var step := 1 if key == KEY_BRACKETRIGHT else -1
			model.only = choices[posmod(choices.find(model.only) + step, choices.size())]
			_choose({})


# The stress view replaces the parts with one analysed structure at a time.
func _show_stress() -> void:
	_choose({})
	dash.stress = stress.next()
	for i in parts.size():
		parts[i].visible = dash.stress.is_empty()


func _choose(item: Dictionary) -> void:
	picked = item
	model.select(item)
	dash.part = {} if item.is_empty() else item.info
	dash.price = "" if item.is_empty() else model.price(item.info.sku)
	dash.count = model.copies(item).size()
	dash.queue_redraw()


func _garage_frame(delta: float) -> void:
	model.explode = move_toward(model.explode, explode_target, delta * 1.4)
	if turning:
		crank = fposmod(crank + delta * 2.5, 4.0 * PI)
	var poses := sim.transforms()
	for i in parts.size():
		parts[i].global_transform = poses[i]
	model.fork_move = _fork_move()
	model.update(crank, 0.0, crank * 0.2, poses[0], design[0])
	var centre: Vector3 = model.CENTRE
	centre += Vector3.UP * 0.75 * model.explode
	view.place_garage(camera, centre, 1.0 + 0.9 * model.explode)
	dash.group = model.only + ("  (some of these parts have no known place on the bike)" if model.only in model.unplaced else "")
	dash.queue_redraw()
	if tour != "":
		_tour(delta)


# "--tour <folder>": screenshots of the garage views, for checking without hands.
func _tour(delta: float) -> void:
	tour_time += delta
	var steps := [
		[1.5, "assembled"], [3.5, "exploded"], [6.0, "cutaway"], [7.5, "frame"], [9.0, "picked"],
		[10.0, "stress_frame"], [11.0, "stress_swingarm"], [12.0, "stress_fork"], [13.0, "stress_rod"], [14.0, "stress_crank"], [15.0, "stress_rocker"],
	]
	for step in steps:
		var path := "%s/%s.png" % [tour, step[1]]
		if tour_time >= step[0] and not FileAccess.file_exists(path):
			get_viewport().get_texture().get_image().save_png(path)
			match step[1]:
				"assembled": explode_target = 1.0
				"exploded":
					explode_target = 0.0
					model.cut = true
					turning = true
					view.orbit = Vector2(1.57, 0.05)
					view.reach = 2.6
				"cutaway":
					model.cut = false
					turning = false
					view.reach = 4.0
					view.orbit = Vector2(0.9, 0.3)
					model.only = "frame"
				"frame":
					model.only = ""
					view.orbit = Vector2(1.45, 0.1)
					var at := get_viewport().get_visible_rect().size * Vector2(0.56, 0.45)
					_choose(model.pick(camera.project_ray_origin(at), camera.project_ray_normal(at)))
				"picked", "stress_frame", "stress_swingarm", "stress_fork", "stress_rod", "stress_crank":
					if stress != null:
						view.orbit = Vector2(1.2, 0.2)
						_show_stress()
	if tour_time > 16.0:
		get_tree().quit()


# --- Drawing -----------------------------------------------------------------

func _material(colour: Color, metal := 0.0, rough := 0.6) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.metallic = metal
	m.roughness = rough
	return m


func _mesh(parent: Node3D, mesh: Mesh, material: Material, at := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = at
	parent.add_child(node)
	return node


func _tube(parent: Node3D, from: Vector3, to: Vector3, radius: float, material: Material) -> void:
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = from.distance_to(to)
	var node := _mesh(parent, cyl, material, (from + to) / 2.0)
	var up := (to - from).normalized()
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	node.basis = Basis(side, up, side.cross(up))


func _box(parent: Node3D, size: Vector3, at: Vector3, material: Material, tilt := 0.0) -> void:
	var box := BoxMesh.new()
	box.size = size
	_mesh(parent, box, material, at).rotation.x = tilt


func _wheel(parent: Node3D, radius: float, width: float) -> void:
	var rubber := _material(Color(0.05, 0.05, 0.05), 0.0, 0.9)
	var alloy := _material(Color(0.55, 0.56, 0.58), 0.9, 0.35)
	var tyre := TorusMesh.new()
	tyre.outer_radius = radius
	tyre.inner_radius = radius - width
	tyre.rings = 48
	_mesh(parent, tyre, rubber).rotation.z = PI / 2.0
	var rim := TorusMesh.new()
	rim.outer_radius = radius - width
	rim.inner_radius = radius - width - 0.025
	_mesh(parent, rim, alloy).rotation.z = PI / 2.0
	for i in 12:
		var a := TAU * i / 12.0
		_tube(parent, Vector3.ZERO, Vector3(0, sin(a), cos(a)) * (radius - width - 0.02), 0.006, alloy)
	_tube(parent, Vector3(-0.07, 0, 0), Vector3(0.07, 0, 0), 0.04, alloy)


func _build_bike() -> void:
	# With the detailed model present only the rider is drawn from simple shapes.
	var simple := not Parts.available()
	var g := sim.layout()
	for i in 7:
		var node := Node3D.new()
		add_child(node)
		parts.append(node)
	var steel := _material(Color(0.08, 0.08, 0.09), 0.6, 0.4)
	var paint := _material(Color(0.12, 0.14, 0.17), 0.3, 0.3)
	var engine := _material(Color(0.16, 0.16, 0.17), 0.7, 0.45)
	var chrome := _material(Color(0.75, 0.76, 0.78), 1.0, 0.2)
	var seat := _material(Color(0.04, 0.04, 0.04), 0.0, 0.8)
	var head: Vector3 = g.head
	var pivot: Vector3 = g.pivot
	# Points below are in Godot axes: x right, y up, z back (forward is negative).
	var frame := parts[0]
	if simple:
		for s in [-0.11, 0.11]:
			var side := Vector3(s, 0, 0)
			_tube(frame, head + side * 0.4, Vector3(s, 0.82, -0.55), 0.028, steel)
			_tube(frame, Vector3(s, 0.82, -0.55), pivot + side, 0.028, steel)
			_tube(frame, head + side * 0.4 + Vector3(0, -0.12, 0), Vector3(s, 0.42, -0.95), 0.022, steel)
			_tube(frame, Vector3(s, 0.42, -0.95), pivot + side, 0.022, steel)
			_tube(frame, Vector3(s, 0.82, -0.55), Vector3(s, 0.86, 0.12), 0.016, steel)
		_box(frame, Vector3(0.24, 0.26, 0.42), Vector3(0, 0.46, -0.76), engine)
		_box(frame, Vector3(0.18, 0.30, 0.17), Vector3(0, 0.70, -0.88), engine, -0.35)
		_tube(frame, Vector3(-0.15, 0.43, -0.70), Vector3(0.15, 0.43, -0.70), 0.12, engine)
		_tube(frame, Vector3(0.04, 0.65, -1.02), Vector3(0.10, 0.30, -0.95), 0.022, chrome)
		_tube(frame, Vector3(0.10, 0.30, -0.95), Vector3(0.14, 0.30, -0.35), 0.022, chrome)
		_tube(frame, Vector3(0.15, 0.42, -0.25), Vector3(0.17, 0.68, 0.18), 0.06, steel)
		_box(frame, Vector3(0.34, 0.22, 0.50), Vector3(0, 0.95, -0.80), paint, 0.12)
		_box(frame, Vector3(0.24, 0.07, 0.62), Vector3(0, 0.85, -0.28), seat, 0.05)
		_box(frame, Vector3(0.20, 0.10, 0.34), Vector3(0, 0.90, 0.12), paint, 0.15)
	rider = Rider.new()
	add_child(rider)

	if simple:
		var front_axle: Vector3 = g.front_axle  # relative to the steering head
		var up := Vector3(0, front_axle.y, front_axle.z)
		var axis := Vector3(0, cos(deg_to_rad(26.5)), sin(deg_to_rad(26.5)))
		var fork := parts[2]
		for s in [-0.095, 0.095]:
			var side := Vector3(s, 0, 0)
			var bottom := up - axis * up.dot(axis) + axis * -0.30 + side
			_tube(fork, side + axis * 0.10, bottom, 0.030, engine)
		_tube(fork, Vector3(-0.38, 0.14, 0.07), Vector3(0.38, 0.14, 0.07), 0.013, steel)
		_box(fork, Vector3(0.16, 0.20, 0.05), Vector3(0, 0.16, -0.10), paint, -0.4)
		_box(fork, Vector3(0.20, 0.03, 0.30), up + Vector3(0, 0.38, 0.0), paint, 0.1)

		var lower := parts[3]
		for s in [-0.095, 0.095]:
			var side := Vector3(s, 0, 0)
			_tube(lower, front_axle + side, front_axle + side + axis * 0.55, 0.022, chrome)
		_tube(lower, front_axle + Vector3(-0.10, 0, 0), front_axle + Vector3(0.10, 0, 0), 0.012, chrome)

		_wheel(parts[4], g.front_radius, 0.085)
		var rear_axle: Vector3 = g.rear_axle
		for s in [-0.12, 0.12]:
			var side := Vector3(s, 0, 0)
			_tube(parts[5], side, rear_axle + side, 0.035, engine)
		_wheel(parts[6], g.rear_radius, 0.125)


# A photographer's sweep: dark floor, bright horizon and two soft boxes for the paint and chrome to mirror.
const STUDIO_SKY := """
shader_type sky;
float box(vec3 d, vec3 to, vec2 size) {
	vec3 f = normalize(to);
	vec3 r = normalize(cross(vec3(0.0, 1.0, 0.001), f));
	vec3 u = cross(f, r);
	if (dot(d, f) <= 0.0) {
		return 0.0;
	}
	vec2 p = vec2(dot(d, r), dot(d, u)) / dot(d, f);
	vec2 q = smoothstep(size, size * 0.7, abs(p));
	return q.x * q.y;
}
void sky() {
	float y = EYEDIR.y;
	float c = y < 0.0 ? mix(0.55, 0.16, smoothstep(0.02, 0.6, -y)) : mix(0.92, 0.30, smoothstep(0.05, 0.75, y));
	c += 2.2 * box(EYEDIR, vec3(1.0, 0.75, 0.5), vec2(0.55, 0.32));
	c += 1.4 * box(EYEDIR, vec3(-1.0, 0.45, -0.3), vec2(0.7, 0.22));
	c += 1.8 * box(EYEDIR, vec3(0.1, 1.0, 0.0), vec2(0.5, 0.9));
	vec3 tint = vec3(c, c, c * 1.015);
	// behind the bike the sweep stays dark, so the panel text reads; the bright boxes only show in reflections
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	COLOR = AT_CUBEMAP_PASS ? tint : vec3(0.515, 0.515, 0.52);  // no fog to hide the floor's edge: match it
#else
	COLOR = AT_CUBEMAP_PASS ? tint : vec3(mix(0.23, 0.13, smoothstep(0.0, 0.55, abs(y))));
#endif
}
"""


func _environment(sky_material: Material) -> Environment:
	var out := Environment.new()
	out.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_512
	out.sky = sky
	out.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	out.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	out.tonemap_mode = Environment.TONE_MAPPER_AGX
	out.ssao_enabled = true
	out.ssao_radius = 0.12
	out.ssao_intensity = 3.0
	return out


func _sun(pitch: float, yaw: float, energy: float, shadows: bool) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.rotation = Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0)
	light.light_energy = energy
	light.shadow_enabled = shadows
	light.directional_shadow_max_distance = 30.0
	light.shadow_blur = 1.5
	light.shadow_normal_bias = 2.5
	light.shadow_bias = 0.06
	add_child(light)
	return light


func _build_world() -> void:
	world_env = WorldEnvironment.new()
	outdoor_env = _environment(Scenery.sky_material())
	Scenery.dress_environment(outdoor_env)
	var shader := Shader.new()
	shader.code = STUDIO_SKY
	var studio_sky := ShaderMaterial.new()
	studio_sky.shader = shader
	studio_env = _environment(studio_sky)
	studio_env.tonemap_exposure = 1.1
	studio_env.ssil_enabled = true
	studio_env.ssil_radius = 0.6
	studio_env.ssr_enabled = true
	studio_env.fog_enabled = true  # fades the floor into the backdrop instead of ending in a line
	studio_env.fog_mode = Environment.FOG_MODE_DEPTH
	studio_env.fog_light_color = Color(0.515, 0.515, 0.52)
	studio_env.fog_depth_begin = 5.0
	studio_env.fog_depth_end = 18.0
	studio_env.fog_sky_affect = 0.0
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		for env: Environment in [outdoor_env, studio_env]:
			env.ssao_enabled = false  # draws stripes across flat ground there
		studio_env.ssil_enabled = false
		studio_env.ssr_enabled = false
	world_env.environment = outdoor_env
	add_child(world_env)
	outdoor_lights = [_sun(-50, 35, 1.5, true), _sun(-22, -140, 0.55, false), _sun(-30, 160, 0.3, false)]
	outdoor_lights[0].light_color = Color(1.0, 0.94, 0.84)
	# two shadow passes to 60 m: four to 90 m redrew the bike four times and cost most of the frame
	outdoor_lights[0].directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	outdoor_lights[0].directional_shadow_max_distance = 60.0
	studio_lights = [_sun(-48, 62, 1.2, true), _sun(-25, -110, 0.45, false), _sun(-30, 165, 0.6, false)]
	studio_lights[0].directional_shadow_max_distance = 12.0
	studio_lights[0].light_angular_distance = 2.5

	studio = Node3D.new()
	add_child(studio)
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(60, 60)
	_mesh(studio, floor_mesh, _material(Color(0.14, 0.14, 0.15), 0.0, 0.75), Vector3(0, -0.001, -0.7))

	outdoors = Scenery.new()
	add_child(outdoors)
	outdoors.build(sim.ground)
	_set_scene(false)


func _set_scene(indoors: bool) -> void:
	world_env.environment = studio_env if indoors else outdoor_env
	studio.visible = indoors
	outdoors.visible = not indoors
	for light in studio_lights:
		light.visible = indoors
	for light in outdoor_lights:
		light.visible = not indoors
