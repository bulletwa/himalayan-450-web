extends SceneTree
# godot --headless --path godot --script check_ride.gd
# The controls move and come back, the rider keeps hold of the bike, and stands where the ground is rough.

var scene: Node
var frames := 0
var failed := false


func _initialize() -> void:
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		failed = true
		print("FAILED: ", what)


func _process(_delta: float) -> bool:
	frames += 1
	if frames < 5:
		return false
	scene.set_process(false)
	scene.set_physics_process(false)
	_controls()
	_rider()
	_ground()
	print("ride checks ", "FAILED" if failed else "passed")
	quit(1 if failed else 0)
	return true


func _turn(c: RefCounted, seconds: float, gas: float, front: float, rear: float, speed := 40.0) -> void:
	for i in int(seconds * 60.0):
		c.step(1.0 / 60.0, gas, front, rear, speed, 1.0)


func _controls() -> void:
	var c: RefCounted = scene.controls
	var kinds: Array = c.found()
	for kind in ["grip", "front", "clutch", "rear", "gear"]:
		_expect(kind in kinds, "the model has the %s" % kind)
	c.reset()
	c.apply()
	var home: Array = c._pieces.map(func(p: Dictionary) -> Transform3D: return p.item.node.transform)
	_turn(c, 0.5, 1.0, 1.0, 1.0)
	c.apply()
	for i in c._pieces.size():
		var p: Dictionary = c._pieces[i]
		if p.kind in ["grip", "front", "rear"]:
			_expect(not p.item.node.transform.is_equal_approx(home[i]), "%s moves" % p.kind)
	_turn(c, 0.5, 0.0, 0.0, 0.0)
	for stroke: float in [1.0, -1.0, 0.5]:
		var most := 0.0
		var pulled := 0.0
		for i in 27:
			var t := i / 60.0
			c.step(1.0 / 60.0, 0.5, 0.0, 0.0, 40.0, 0.0 if t > 0.1 and t < 0.28 else 1.0, t, stroke)
			most = c.shift if absf(c.shift) > absf(most) else most
			pulled = maxf(pulled, c.clutch)
		_expect(absf(most - stroke) < 0.1, "the gear pedal goes %s for a stroke of %s" % [most, stroke])
		_expect(pulled > 0.9 and c.reach_clutch > 0.9, "two fingers pull the clutch to change gear")
	_turn(c, 1.0, 0.0, 0.0, 0.0)
	c.apply()
	for i in c._pieces.size():
		_expect(c._pieces[i].item.node.transform.is_equal_approx(home[i]), "%s comes back" % c._pieces[i].kind)
	_turn(c, 0.5, 0.0, 0.0, 0.0, 0.0)
	_expect(c.rear > 0.9, "the rear brake is held at a stop")
	_expect(c.reach_front > 0.9 and c.reach_clutch > 0.9, "the levers are covered at a stop")
	_turn(c, 0.5, 0.3, 0.0, 0.0, 60.0)
	_expect(c.reach_front < 0.1 and c.reach_clutch < 0.1, "all fingers are round the grips cruising")
	# the lever's end comes back towards the rider
	for side: float in [-1.0, 1.0]:
		c.reset()
		var free: PackedVector3Array = c.blade(side)
		c.front = 1.0
		c.clutch = 1.0
		var tip := free.size() - 1
		_expect(c.blade(side)[tip].z - free[tip].z > 0.03, "a pulled lever comes towards the rider")
	c.reset()


func _rider() -> void:
	var rider: Node3D = scene.rider
	var c: RefCounted = scene.controls
	var at := Transform3D.IDENTITY
	for case in [["seated", 0.0, 0.0, 0.0, 0.0], ["braking", 0.0, -8.0, 0.0, 1.0], ["flat out", 0.0, 3.0, 1.0, 0.0],
			["standing", 1.0, 0.0, 0.5, 0.0], ["standing, braking", 1.0, -8.0, 0.0, 1.0]]:
		c.twist = case[3] * c.TWIST
		c.front = case[4]
		c.rear = case[4]
		rider.settle()
		rider.stand = case[1]
		rider.foot = 0.0  # both feet up, as when moving
		rider._accel = case[2]
		var j: Dictionary = rider._seated(at, at, at, {"speed": 60.0, "controls": c}, scene.sim.ground)
		for side in ["l", "r"]:
			var turn := 1.0 if side == "r" else -1.0
			var palm: Vector3 = j["hand_" + side] * Vector3(-scene.rider.Hands.BAR.x * turn, scene.rider.Hands.BAR.y, scene.rider.Hands.BAR.z)
			_expect(palm.distance_to(j["grip_" + side]) < 0.01, "%s: %s hand on its grip" % [case[0], side])
			var arm: float = j["shoulder_" + side].distance_to(j["wrist_" + side])
			_expect(arm < 0.58, "%s: %s arm reaches (%.2f m)" % [case[0], side, arm])
			var leg: float = j["hip_" + side].distance_to(j["ankle_" + side])
			_expect(leg < 0.87, "%s: %s leg reaches (%.2f m)" % [case[0], side, leg])
		print("%-18s head moved %s" % [case[0], rider.eye_offset.snapped(Vector3.ONE * 0.01)])
	c.reset()
	rider.settle()


func _ground() -> void:
	# name, x, from z, to z: in the scene the bike heads towards -z
	for case in [["flat road", 0.0, -5.0, -20.0, false], ["speed bumps", 0.0, -52.0, -80.0, true],
			["rough track", -10.0, -30.0, -120.0, true], ["ramp", 10.0, -40.0, -45.0, true]]:
		for speed in [3.0, 15.0]:
			var most := 0.0
			var z: float = case[2]
			while z > case[3]:
				var frame := Transform3D(Basis.IDENTITY, Vector3(case[1], 0.6, z))
				most = maxf(most, scene.rider.roughness(frame, speed, scene.sim.ground))
				z -= 0.5
			print("%-12s at %2d m/s: rises and falls %.2f m" % [case[0], speed, most])
			_expect((most > scene.rider.ROUGH) == case[4], "%s: stands only on rough ground" % case[0])
	_bumps()


# Riding at the three bumps: up before the front wheel (1.5 m ahead of the bike's origin) reaches the first,
# seated again well past the last.
func _bumps() -> void:
	var rider: Node3D = scene.rider
	for speed: float in [3.0, 15.0, 35.0]:
		rider.settle()
		var z := -10.0
		var there := -1.0  # how far up as the front wheel arrives
		var lowest := 1.0  # between there and the last bump
		while z > -130.0:
			rider._move(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.6, z)), 1.0 / 60.0, {"speed": speed * 3.6}, scene.sim.ground)
			if z <= -58.2:
				if there < 0.0:
					there = rider.stand
				if z > -76.3:
					lowest = minf(lowest, rider.stand)
			z -= speed / 60.0
		print("bumps at %2d m/s: %.2f up on arrival, %.2f at the lowest among them, %.2f after" % [speed, there, lowest, rider.stand])
		_expect(there > 0.99, "%d m/s: standing before the first bump" % speed)
		_expect(speed < 15.0 or lowest > 0.99, "%d m/s: stays up over all three" % speed)
		_expect(rider.stand == 0.0, "%d m/s: sits down again" % speed)
	rider.settle()
	for x: float in [-20.0, 0.0, 20.0]:  # flat ground beside the road, the road, and the other side
		rider.settle()
		for i in 60:
			rider._move(Transform3D(Basis.IDENTITY, Vector3(x, 0.6, -10.0)), 1.0 / 60.0, {"speed": 40.0}, scene.sim.ground)
		_expect(rider.stand == (0.0 if x == 0.0 else 1.0), "%d m from the middle of the road: stands only off it" % x)
	rider.settle()
	_turns()


# Slow turns as the game poses them: the physics turns the bars and leans the bike, and the rider holds on. Neither
# arm may be crushed or stretched, pass into the body, or pass into any part of the bike.
const ARM := [0.045, 0.036]  # m radius of the upper arm and forearm, a little inside the jacket


func _turns() -> void:
	var rider: Node3D = scene.rider
	for demand: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
		scene.sim.reset(3)
		scene.controls.reset()
		for i in 240:  # walking pace, the keys held
			var speed: float = scene.sim.telemetry().speed
			scene.sim.advance(1.0 / 60.0, clampf(0.04 + 0.15 * (10.0 - speed) / 3.6, 0.0, 0.5), 0.0, 0.0,
					demand * 0.733 * minf(i / 60.0, 1.0), true, true, 0.0)
		# The bars can be anywhere while the rider is anywhere: stopped with a foot down and the bars at full lock,
		# just rolling, half way up off the seat. So every mix is tried, not only the ones a steady turn gives.
		var shortest := INF
		var longest := 0.0
		for foot: float in [0.0, 0.5, 1.0]:
			for stand: float in [0.0, 0.5, 1.0]:
				for into: float in [0.0, 0.5, 1.0]:  # how far the body has followed into the turn
					rider.settle()
					rider.stand = stand
					rider.turn = demand * into
					rider.foot = foot
					scene._place(0.0, true)
					var name := "%+.1f foot %.1f stand %.1f into %.1f" % [demand, foot, stand, into]
					var j: Dictionary = rider.joints
					for side in ["l", "r"]:
						var length: float = j["shoulder_" + side].distance_to(j["wrist_" + side])
						shortest = minf(shortest, length)
						longest = maxf(longest, length)
						_expect(length > 0.395 and length < 0.565, "%s: %s arm neither crushed nor stretched (%.2f m)" % [name, side, length])
					if into != 0.5 and foot != 0.5 and stand != 0.5:
						_clear(name)
		print("bars at %+.1f: arms from %.2f to %.2f m" % [demand, shortest, longest])
	rider.settle()


func _clear(name: String) -> void:
	var rider: Node3D = scene.rider
	var j: Dictionary = rider.joints
	var spine: Vector3 = (j.neck - j.pelvis).normalized()
	var across: Vector3 = j.get("chest", j.right)
	across = (across - spine * across.dot(spine)).normalized()
	var front := across.cross(spine)
	var body := 0.0
	var parts := {}
	for side: String in ["l", "r"]:
		var shoulder: Vector3 = j["shoulder_" + side]
		var elbow: Vector3 = j["elbow_" + side]
		var wrist: Vector3 = j["wrist_" + side]
		var palm: Vector3 = j["hand_" + side] * Vector3(-rider.Hands.BAR.x * (1.0 if side == "r" else -1.0), rider.Hands.BAR.y, rider.Hands.BAR.z)
		_expect(palm.distance_to(j["grip_" + side]) < 0.01, "%s: %s hand on its grip" % [name, side])
		_expect(j["hip_" + side].distance_to(j["ankle_" + side]) < 0.87, "%s: %s leg reaches" % [name, side])
		# the arm below the shoulder joint and short of the glove, against the body as an oval and every bike part
		var segments := [[shoulder.lerp(elbow, 0.45), elbow, ARM[0]], [elbow, elbow.lerp(wrist, 0.7), ARM[1]]]
		for segment in segments:
			for i in 11:
				var p: Vector3 = (segment[0] as Vector3).lerp(segment[1], i / 10.0)
				var along := clampf((p - j.pelvis).dot(spine), 0.0, j.pelvis.distance_to(j.neck))
				var off: Vector3 = p - (j.pelvis + spine * along)
				var oval := Vector2(off.dot(across) / (0.16 + segment[2]), off.dot(front) / (0.105 + segment[2])).length()
				body = maxf(body, 1.0 - oval)
			_into(segment[0], segment[1], segment[2], parts)
	_expect(body < 0.05, "%s: arms clear of the body" % name)
	_expect(parts.is_empty(), "%s: arms clear of the bike" % name)


# Which parts have points inside the arm's segment, and how deep, in cm.
func _into(a: Vector3, b: Vector3, radius: float, out: Dictionary) -> void:
	var around := AABB(a, Vector3.ZERO).expand(b).grow(radius)
	for item in scene.model.items:
		var node: MeshInstance3D = item.node
		if not node.is_visible_in_tree() or not (node.global_transform * node.mesh.get_aabb()).intersects(around):
			continue
		for surface in node.mesh.get_surface_count():
			for v: Vector3 in node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				var p := node.global_transform * v
				if not around.has_point(p):
					continue
				var near := Geometry3D.get_closest_point_to_segment(p, a, b)
				var deep := radius - p.distance_to(near)
				if deep > 0.01:
					var label: String = "%s %s" % [item.info.get("node", ""), str(item.info.name).left(24)]
					out[label] = maxi(out.get(label, 0), roundi(deep * 100.0))

