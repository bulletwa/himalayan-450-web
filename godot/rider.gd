extends Node3D
# The rider, for looks only: the physics carries the rider's weight by itself. Each limb is a smooth
# shape laid between two joints every frame, so the figure stays in one piece however the bike moves.
# The posture is an adventure rider's: upright, braced with arms and knees, standing on the pegs over
# rough ground, never tucked in or hanging off.

# Contact points in design axes (right, up, back), metres; x is for the right side.
const PELVIS := Vector3(0.0, 0.945, -0.33)
const HIP_HALF := 0.095
const SPINE := Vector3(0.0, 0.47, -0.25)  # pelvis to the base of the neck
const SHOULDER_HALF := 0.19
const GRIP := Vector3(0.330, 1.151, -1.02)  # the palm on the model's grips, thumb against the switchgear
const STANDING := Vector3(0.0, 1.17, -0.50)  # pelvis, up on the pegs
const Scenery := preload("res://scenery.gd")
# km/h: the keys turn the bars below the first and ask for lean above the second (sim/src/bike.rs)
const BARS_BELOW := 14.0
const LEAN_ABOVE := 25.0
const ROUGH := 0.06  # m of rise and fall ahead that is worth standing up for
const TIP := 0.38  # rad the fingers point below level on the grips
const PEG := Vector3(0.255, 0.375, -0.6)
const UPPER_ARM := 0.29
const FOREARM := 0.29
const ROOM := 0.405  # m from shoulder to wrist: any less and the arm folds into itself and the body
const REACH := 0.55  # m: any more and the arm is pulled straight
const SEATED_REACH := 0.56  # m from shoulder to grip
const HIPS_BACK := 0.18  # m the hips can move back over the pegs to make that room
const STRAIGHTEN := 0.2  # rad the back comes up with them
const TWIST := 0.9  # of the angle the bars are at that the shoulders take up
const THIGH := 0.43
const SHIN := 0.44

const Skin3D := preload("res://rider_skin.gd")
const Hands := preload("res://hands.gd")

const OWN_BODY := 2  # render layer

var skinned: Node3D  # the downloaded figure, when there is one
var hands: Node3D  # the downloaded gloves, likewise
var joints := {}
var head: Node3D
var pieces := {}
var foot := 0.0  # how far the left foot has gone down, 0 to 1
var fallen := 0.0  # how far the rider has gone from the seat to the ground, 0 to 1
var stand := 0.0  # how far up off the seat, 0 to 1
var turn := 0.0  # how far into a slow turn on the bars, -1 (full left) to 1
var eye_offset := Vector3.ZERO  # how far the head has moved from where it sits at rest, in the world
var look := 0.0  # rad the head is turned, positive to the right
var _accel := 0.0  # m/s2 along the bike
var _bob := 0.0  # m the body hangs behind the bike's up and down
var _bob_rate := 0.0
var _last := {}  # the bike's speed, height and rate of climb a frame ago
var _hold := 0.0  # s still to stay up after the ground turns smooth again


func _init() -> void:
	var jacket := _material(Color(0.19, 0.22, 0.18), 0.88)
	var panel := _material(Color(0.62, 0.30, 0.09), 0.7)
	var trousers := _material(Color(0.07, 0.075, 0.085), 0.9)
	var leather := _material(Color(0.035, 0.033, 0.03), 0.45)
	var shell := _material(Color(0.78, 0.79, 0.77), 0.22)
	var visor := _material(Color(0.03, 0.035, 0.05), 0.05)

	# name: length, [fraction along, half width, half depth], material
	_piece("torso", SPINE.length(), [[0.0, 0.155, 0.12], [0.25, 0.148, 0.112], [0.62, 0.18, 0.13], [0.86, 0.198, 0.118], [1.0, 0.115, 0.085]], jacket)
	_piece("pelvis", 0.13, [[0.0, 0.12, 0.085], [0.5, 0.155, 0.11], [1.0, 0.14, 0.1]], trousers)
	_piece("shoulders", SHOULDER_HALF * 2.0, [[0.0, 0.072, 0.072], [0.5, 0.082, 0.078], [1.0, 0.072, 0.072]], jacket)
	_piece("neck", 0.1, [[0.0, 0.068, 0.068], [1.0, 0.06, 0.06]], leather)
	for side in ["l", "r"]:
		_piece("upper_arm_" + side, UPPER_ARM, [[0.0, 0.074, 0.074], [0.45, 0.064, 0.064], [1.0, 0.053, 0.053]], jacket)
		_piece("forearm_" + side, FOREARM, [[0.0, 0.054, 0.054], [0.3, 0.057, 0.057], [1.0, 0.038, 0.038]], jacket)
		_piece("glove_" + side, 0.085, [[0.0, 0.034, 0.028], [0.45, 0.045, 0.032], [1.0, 0.036, 0.03]], leather)
		_piece("thigh_" + side, THIGH, [[0.0, 0.085, 0.085], [0.4, 0.074, 0.074], [1.0, 0.052, 0.055]], trousers)
		_piece("shin_" + side, SHIN, [[0.0, 0.054, 0.058], [0.35, 0.058, 0.062], [0.62, 0.05, 0.053], [1.0, 0.058, 0.062]], trousers)
		_piece("cuff_" + side, SHIN * 0.5, [[0.0, 0.064, 0.07], [0.5, 0.061, 0.066], [1.0, 0.064, 0.072]], leather)
		_piece("boot_" + side, 0.19, [[0.0, 0.056, 0.058], [0.45, 0.05, 0.045], [1.0, 0.046, 0.03]], leather)

	var armour := _material(Color(0.055, 0.058, 0.062), 0.55)
	var reflective := _material(Color(0.72, 0.74, 0.76), 0.3)
	reflective.metallic = 0.5
	var rubber := _material(Color(0.015, 0.015, 0.015), 0.95)

	# Details hang on their piece: y runs along it, x across, z is its back (torso), front (shin)
	# or top (thigh, arm, boot).
	# jacket: collar, hem, back protector, chest and sleeve flashes, shoulder and elbow armour
	_band("neck", 0.0, 0.045, Vector2(0.082, 0.082), jacket)
	_band("torso", 0.04, 0.085, Vector2(0.158, 0.123), armour)
	_band("torso", 0.35, 0.362, Vector2(0.1885, 0.1335), reflective)
	_band("torso", 0.362, 0.405, Vector2(0.192, 0.1325), panel)
	_box_on("torso", Vector3(0.012, 0.36, 0.012), Vector3(0.0, 0.22, -0.124), rubber)  # zip
	for side in ["l", "r"]:
		_blob("upper_arm_" + side, Vector3(0.0, 0.04, 0.008), Vector3(0.076, 0.1, 0.074), jacket)
		_blob("forearm_" + side, Vector3(0.0, 0.05, -0.012), Vector3(0.05, 0.08, 0.05), armour)
		_band("upper_arm_" + side, 0.17, 0.195, Vector2(0.063, 0.063), reflective)
		_band("forearm_" + side, FOREARM - 0.055, FOREARM + 0.005, Vector2(0.047, 0.047), leather)  # gauntlet
		_blob("glove_" + side, Vector3(0.0, 0.048, 0.024), Vector3(0.04, 0.026, 0.017), armour)
		# knees, and tall boots with buckles and a thick sole
		_blob("shin_" + side, Vector3(0.0, 0.05, 0.028), Vector3(0.048, 0.085, 0.034), armour)
		_band("cuff_" + side, -0.005, 0.035, Vector2(0.071, 0.077), armour)
		for at: float in [0.075, 0.135]:
			_band("cuff_" + side, at, at + 0.018, Vector2(0.069, 0.075), rubber)
			_box_on("cuff_" + side, Vector3(0.03, 0.022, 0.012), Vector3(0.0, at + 0.009, 0.078), reflective)
		_blob("cuff_" + side, Vector3(0.0, 0.1, 0.05), Vector3(0.04, 0.095, 0.03), armour)  # shin plate
		_box_on("boot_" + side, Vector3(0.108, 0.235, 0.028), Vector3(0.0, 0.095, -0.05), rubber)
		_blob("boot_" + side, Vector3(0.0, 0.185, -0.012), Vector3(0.056, 0.048, 0.04), armour)  # toe cap

	_build_helmet(shell, panel, visor, armour)
	_load_hands()
	_load_skin()


# Use the downloaded figure in place of the shapes above, if it is there.
func _load_hands() -> void:
	if not Hands.available():
		return
	var gloves := Hands.new()
	if not gloves.build():
		gloves.free()
		return
	hands = gloves
	add_child(hands)
	for name in pieces:  # the drawn figure's forearms and gloves give way to them
		if name.begins_with("forearm_") or name.begins_with("glove_"):
			pieces[name].node.visible = false


func _load_skin() -> void:
	if not Skin3D.available():
		return
	var figure := Skin3D.new()
	if not figure.build(hands == null):
		figure.free()
		return
	for child in get_children():
		child.visible = child == hands
	skinned = figure
	add_child(skinned)


# An adventure helmet: shell, chin bar, goggle-like visor and a sun peak. It faces -z.
func _build_helmet(shell: Material, flash: Material, visor: Material, trim: Material) -> void:
	head = Node3D.new()
	add_child(head)
	var size := Vector3(0.132, 0.136, 0.148)
	_shell(size, -180.0, 180.0, -48.0, 90.0, shell)
	_shell(size * 1.012, -9.0, 9.0, 34.0, 148.0, flash)  # stripe over the crown
	_shell(size * 1.018, -66.0, 66.0, -13.0, 25.0, trim)  # visor seal
	_shell(size * 1.032, -59.0, 59.0, -8.0, 20.0, visor)
	_shell(Vector3(0.136, 0.145, 0.182), -68.0, 68.0, -50.0, -17.0, shell)  # chin bar
	_shell(Vector3(0.138, 0.147, 0.185), -24.0, 24.0, -40.0, -27.0, trim)  # chin vent
	_shell(size * 1.015, -180.0, 180.0, -50.0, -42.0, trim)  # edge of the neck opening
	for side: float in [-1.0, 1.0]:
		var pivot := CylinderMesh.new()
		pivot.top_radius = 0.026
		pivot.bottom_radius = 0.032
		pivot.height = 0.016
		_add(head, pivot, trim, Vector3(0.132 * side, 0.008, -0.022))
		head.get_child(-1).rotation.z = -PI / 2.0 * side
		_shell(size * 1.014, 95.0 * side - 14.0, 95.0 * side + 14.0, -20.0, -4.0, flash)
	_peak(shell, flash)


# Part of an ellipsoid; azimuth 0 is straight ahead, angles in degrees.
func _shell(radii: Vector3, az0: float, az1: float, el0: float, el1: float, material: Material) -> void:
	var at := func(u: float, v: float) -> Vector3:
		var az := deg_to_rad(lerpf(az0, az1, u))
		var el := deg_to_rad(lerpf(el0, el1, v))
		return Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el)) * radii
	_surface(head, at, 40, 16, material)


# The peak sweeps forward from the brow and lifts at the tip, narrowing as it goes.
func _peak(shell: Material, flash: Material) -> void:
	for part in [[-1.0, 1.0, shell, 0.0], [-0.22, 0.22, flash, 0.0015]]:
		var at := func(u: float, v: float) -> Vector3:
			var across := lerpf(part[0], part[1], u)
			var az := across * deg_to_rad(52.0 - 20.0 * v)
			var root := Vector3(sin(az) * 0.119, 0.072, -cos(az) * 0.134)
			return root + Vector3(sin(az) * 0.012, 0.036 * v - 0.012 * across * across + part[3], -0.085 * v * (1.0 - 0.3 * across * across))
		_surface(head, at, 24, 8, part[2])


# A smooth two-sided surface from at(u, v), u and v from 0 to 1.
func _surface(parent: Node3D, at: Callable, nu: int, nv: int, material: StandardMaterial3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	for j in nv + 1:
		for i in nu + 1:
			st.add_vertex(at.call(float(i) / nu, float(j) / nv))
	for j in nv:
		for i in nu:
			var a := j * (nu + 1) + i
			for k in [a, a + nu + 1, a + 1, a + 1, a + nu + 1, a + nu + 2]:
				st.add_index(k)
	st.generate_normals()
	var two_sided := material.duplicate() as StandardMaterial3D
	two_sided.cull_mode = BaseMaterial3D.CULL_DISABLED
	_add(parent, st.commit(), two_sided, Vector3.ZERO)


# A rounded pad on a limb, given its centre and half sizes.
func _blob(piece: String, at: Vector3, half: Vector3, material: Material) -> void:
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	_add(pieces[piece].node, ball, material, at, half)


func _box_on(piece: String, size: Vector3, at: Vector3, material: Material) -> void:
	var box := BoxMesh.new()
	box.size = size
	_add(pieces[piece].node, box, material, at)


# A strap or stripe round a limb from y0 to y1, `half` being its width and depth.
func _band(piece: String, y0: float, y1: float, half: Vector2, material: Material) -> void:
	var tube := CylinderMesh.new()
	tube.top_radius = 1.0
	tube.bottom_radius = 1.0
	tube.height = 1.0
	tube.radial_segments = 32
	tube.cap_top = false
	tube.cap_bottom = false
	_add(pieces[piece].node, tube, material, Vector3(0.0, (y0 + y1) / 2.0, 0.0), Vector3(half.x, y1 - y0, half.y))


func _material(colour: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.roughness = rough
	return m


func _add(parent: Node3D, mesh: Mesh, material: Material, at: Vector3, stretch := Vector3.ONE) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = at
	node.scale = stretch
	parent.add_child(node)


# A rounded loft along +Y from 0 to `length`, with elliptical rings.
func _piece(name: String, length: float, profile: Array, material: Material) -> void:
	var rings: Array = []  # [y, half width, half depth]
	var first: Array = profile[0]
	var last: Array = profile[profile.size() - 1]
	for i in range(6, 0, -1):
		var a := PI / 2.0 * i / 6.0
		rings.append([-sin(a) * minf(first[1], first[2]) * 0.8, first[1] * cos(a), first[2] * cos(a)])
	for p in profile:
		rings.append([p[0] * length, p[1], p[2]])
	for i in range(1, 7):
		var a := PI / 2.0 * i / 6.0
		rings.append([length + sin(a) * minf(last[1], last[2]) * 0.8, last[1] * cos(a), last[2] * cos(a)])
	const AROUND := 24
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in rings:
		for i in AROUND:
			var a := TAU * i / AROUND
			st.set_smooth_group(0)
			st.add_vertex(Vector3(cos(a) * maxf(ring[1], 0.001), ring[0], sin(a) * maxf(ring[2], 0.001)))
	for r in rings.size() - 1:
		for i in AROUND:
			var a: int = r * AROUND + i
			var b: int = r * AROUND + (i + 1) % AROUND
			for k in [a, b, a + AROUND, b, b + AROUND, a + AROUND]:
				st.add_index(k)
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	node.material_override = material
	add_child(node)
	pieces[name] = {"node": node, "length": length}


# Lay a piece from a towards b, its width along `across`; it stretches if b is further than it is long.
func _lay(name: String, a: Vector3, b: Vector3, across: Vector3) -> void:
	var piece: Dictionary = pieces[name]
	var up := (b - a).normalized()
	var right := (across - up * across.dot(up)).normalized()
	var stretch := maxf((b - a).length() / piece.length, 0.8)
	piece.node.transform = Transform3D(Basis(right, up * stretch, right.cross(up)), a)


# The joint between two limbs of lengths l1 and l2 that reaches from a to b, bent towards `pole`.
func _elbow(a: Vector3, b: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var along := b - a
	var d := clampf(along.length(), absf(l1 - l2) + 0.001, l1 + l2 - 0.001)
	var dir := along.normalized()
	var x := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var out := (pole - dir * pole.dot(dir)).normalized()
	return a + dir * x + out * sqrt(maxf(l1 * l1 - x * x, 0.0))


# The shorter and longer distance from the shoulders to the two hands, for a back running from `pelvis` along `spine`.
func _arms(pelvis: Vector3, spine: Vector3, side_way: Vector3, chest: Vector3, wrists: Dictionary) -> Vector2:
	var neck := pelvis + spine + side_way * 0.5
	var along := (neck - pelvis).normalized()
	var out := Vector2(INF, 0.0)
	for side: float in wrists:
		var length := (neck - along * 0.05 + chest * SHOULDER_HALF * side).distance_to(wrists[side])
		out = Vector2(minf(out.x, length), maxf(out.y, length))
	return out


# The least x from `from` to `to` at which `gap` stops being negative, or `to`. It moves smoothly with its input, so
# the body does too.
static func _solve(gap: Callable, from: float, to: float) -> float:
	if gap.call(from) >= 0.0:
		return from
	if gap.call(to) < 0.0:
		return to
	for i in 12:
		var mid := (from + to) * 0.5
		if gap.call(mid) >= 0.0:
			to = mid
		else:
			from = mid
	return to


# Seen from the rider's own eyes only the arms below the elbow and the legs are left; the rest would
# pass in front of the lens.
func own_eyes(on: bool) -> void:
	if hands != null:
		hands.own_eyes(on)
	if skinned != null:
		skinned.own_eyes(on)
		return
	_on_own_layer(head, on)
	for name in ["torso", "shoulders", "neck", "upper_arm_l", "upper_arm_r"]:
		_on_own_layer(pieces[name].node, on)


# Moved to the layer the eye's camera leaves out, rather than hidden, so that mirrors still show it.
func _on_own_layer(node: Node, on: bool) -> void:
	if node is VisualInstance3D:
		node.layers = OWN_BODY if on else 1
	for child in node.get_children():
		_on_own_layer(child, on)


# Start afresh, as after the bike is put back at the start.
func settle() -> void:
	stand = 0.0
	turn = 0.0
	look = 0.0
	eye_offset = Vector3.ZERO
	_accel = 0.0
	_bob = 0.0
	_bob_rate = 0.0
	_last = {}
	_hold = 0.0


# `frame`, `torso` and `bars` carry a design point to where that body is now. `ride` has the speed in
# km/h and `controls`, what the hands and feet are doing (controls.gd). At a stop
# the left foot goes down; in a crash the rider leaves the seat and ends up on their back beside the bike.
func pose(frame: Transform3D, torso: Transform3D, bars: Transform3D, delta: float, ride: Dictionary, crashed: bool, ground: Callable) -> void:
	var speed: float = ride.speed
	var shifting: bool = ride.controls.aim != 0.0  # at a stop the left foot comes up to the pedal
	var down_wanted := absf(speed) < 3.0 and not shifting
	foot = move_toward(foot, float(down_wanted), delta * (8.0 if shifting else 2.5)) if delta > 0.0 else float(down_wanted)
	fallen = move_toward(fallen, 1.0, delta * 1.8) if crashed else 0.0
	if not crashed:
		if delta > 0.0:
			_move(frame, delta, ride, ground)
		joints = _seated(frame, torso, bars, ride, ground)
		_draw(joints)
		return
	if joints.is_empty():
		joints = _seated(frame, torso, bars, ride, ground)
	var down := _lying(frame, ground)
	var k := smoothstep(0.0, 1.0, fallen)
	var now := {}
	for name in down:
		var from: Variant = joints[name]
		now[name] = (from as Vector3).lerp(down[name], k) + Vector3.UP * sin(PI * k) * 0.25
	for name in ["right", "up", "face"]:
		now[name] = (joints[name] as Vector3).slerp(down[name], k)
	_draw(now)


# How the body lags and leans: everything eased, so that nothing jerks.
func _move(frame: Transform3D, delta: float, ride: Dictionary, ground: Callable) -> void:
	var step := minf(delta, 1.0 / 30.0)
	var speed: float = ride.speed / 3.6
	var height: float = frame.origin.y
	if not _last.is_empty():
		var accel: float = (speed - _last.speed) / delta
		if absf(accel) < 30.0:  # more than that is the bike being put somewhere else
			_accel += (accel - _accel) * (1.0 - exp(-step / 0.15))
		var rate: float = (height - _last.height) / delta
		var jolt := clampf((rate - _last.rate) / delta, -20.0, 20.0)
		_bob_rate += (-jolt - 120.0 * _bob - 16.0 * _bob_rate) * step
		_bob = clampf(_bob + _bob_rate * step, -0.05, 0.05)
		_last = {"speed": speed, "height": height, "rate": rate}
	else:
		_last = {"speed": speed, "height": height, "rate": 0.0}
	var off_road := absf(frame.origin.x) > Scenery.ROAD_HALF
	_hold = 0.8 if off_road or roughness(frame, speed, ground) > ROUGH else maxf(_hold - delta, 0.0)
	var wanted := 1.0 if _hold > 0.0 else 0.0
	if absf(ride.speed) < 3.0:
		wanted = 0.0
	stand = move_toward(stand, wanted, delta * 2.0)
	# Slow, the head goes well round into the turn, ahead of the body; fast, it follows the lean.
	var on_bars := 1.0 - smoothstep(BARS_BELOW, LEAN_ABOVE, absf(ride.speed))
	var steering: float = ride.get("turn", 0.0) * on_bars * (1.0 - foot)
	turn = move_toward(turn, steering, delta * 1.6)
	var gaze := clampf(_bank(frame) * 0.8, -0.5, 0.5) * (1.0 - on_bars) + steering * 1.25
	look = lerpf(look, gaze, 1.0 - exp(-step / 0.2))


# How much the ground rises and falls, in metres, under the bike and over about a second of road ahead: far
# enough that the rider, who takes half a second to stand, is up before the front wheel gets there.
func roughness(frame: Transform3D, speed: float, ground: Callable) -> float:
	var ahead := Vector3(-frame.basis.z.x, 0.0, -frame.basis.z.z).normalized()
	var start := frame.origin - ahead * 0.8
	var length := maxf(4.0, absf(speed)) + 0.8
	var total := 0.0
	var last := 0.0
	for i in int(length * 5.0) + 1:  # every 0.2 m: a bump is 0.6 m across
		var at := start + ahead * (i * 0.2)
		var here: float = ground.call(at.x, at.z)
		if i > 0:
			total += absf(here - last)
		last = here
	return total


# The bike's lean, positive to the right.
func _bank(frame: Transform3D) -> float:
	return asin(clampf(-frame.basis.x.normalized().y, -1.0, 1.0))


func _seated(frame: Transform3D, torso: Transform3D, bars: Transform3D, ride: Dictionary, ground: Callable) -> Dictionary:
	var controls: RefCounted = ride.controls
	var right := torso.basis.x.normalized()
	var up := frame.basis.y.normalized()
	var forward := -frame.basis.z.normalized()
	var out := {"right": right, "up": up}
	var braking := clampf(-_accel / 6.0, 0.0, 1.0)
	var driving := clampf(_accel / 4.0, 0.0, 1.0)
	var wind := smoothstep(80.0, 130.0, absf(ride.speed))
	var high := smoothstep(0.0, 1.0, stand)
	# Up on the pegs the hips are over them, and go back and down under braking.
	var seat := Vector3(0.0, 0.0, -0.02 * braking)
	var feet := STANDING - PELVIS + Vector3(0.0, -0.07, 0.1) * braking
	# Upright the bike leans under the rider; on the road at speed the body stays in line with it.
	var counter := lerpf(-0.05, 0.45, maxf(high, 1.0 - smoothstep(10.0, 35.0, absf(ride.speed))))
	var turning := absf(turn)
	var side_way := -right * sin(_bank(frame)) * lerpf(counter, 0.7, turning)
	var shift := (-right * 0.05 - up * 0.02) * foot  # weight goes over to the foot on the road
	out.pelvis = torso * PELVIS + frame.basis * seat.lerp(feet, high) + up * _bob * (1.0 + 0.6 * high) \
			+ side_way * 0.15 + shift - right * turn * lerpf(0.10, 0.13, high)  # seated, half off the seat
	# The hands go to the grips first, and the body then has to leave both arms room.
	var pitch := 0.1 * braking + 0.14 * driving + 0.1 * wind + 0.15 * high
	var spine := (torso.basis * SPINE).rotated(right, -pitch).rotated(forward, -_bank(frame) * turning - turn * 0.05)
	var grips := {}
	var holds := {}
	var wrists := {}
	for side: float in [-1.0, 1.0]:
		var grip: Vector3 = bars * (controls.grip_point(side, GRIP.x) as Vector3)
		var roll: float = controls.twist if side > 0.0 else 0.0  # the right hand rolls back with the throttle
		var outward := (bars.basis * Vector3(side, 0.0, 0.0)).normalized()
		var axis: Vector3 = (bars.basis * (controls.grip_line(side) as Vector3)).normalized()
		grips[side] = grip
		holds[side] = Hands.hold(side, grip, outward.slerp(axis, 0.5), axis, up, TIP, roll)
		wrists[side] = holds[side] * Hands.WRIST
	# The shoulders turn with the bars, however fast the bike is going: the outside one goes forward with its grip.
	var across: Vector3 = grips[1.0] - grips[-1.0]
	var chest := right.rotated(up, right.signed_angle_to(across - up * across.dot(up), up) * TWIST)
	out.chest = chest
	# Where the bars bring a grip in under its shoulder, as at full lock standing, the hips go back over the
	# pegs and the back straightens, just far enough that the arm is not folded up.
	var pelvis: Vector3 = out.pelvis
	var arms := {"neck": Vector3.ZERO, "back": 0.0}
	var fit := func(back: float) -> Vector2:  # the shorter and longer arm with the hips this far back, 0 to 1
		var from := pelvis - forward * HIPS_BACK * back
		var line := spine.rotated(right, STRAIGHTEN * back)
		# the back bends further if need be to keep hold of the far grip
		# (seated it goes by the grips, which has the rider lean in more than the arms strictly need)
		var bent := _solve(func(bend: float) -> float:
			var tried := line.rotated(right, -bend)
			return lerpf(SEATED_REACH - _arms(from, tried, side_way, chest, grips).y,
					REACH - _arms(from, tried, side_way, chest, wrists).y, high), 0.0, 0.5)
		line = line.rotated(right, -bent)
		arms.neck = from + line + side_way * 0.5
		arms.back = back
		return _arms(from, line, side_way, chest, wrists)
	var back := _solve(func(k: float) -> float: return (fit.call(k) as Vector2).x - ROOM, 0.0, 1.0)
	# but never so far that the other arm cannot reach
	back = minf(back, _solve(func(k: float) -> float: return (fit.call(k) as Vector2).y - REACH, 0.0, 1.0))
	fit.call(back)
	spine = arms.neck - side_way * 0.5 - (pelvis - forward * HIPS_BACK * back)
	out.pelvis = pelvis - forward * HIPS_BACK * back
	out.neck = out.pelvis + spine + side_way * 0.5
	var along_spine: Vector3 = (out.neck - out.pelvis).normalized()
	out.head = out.neck + along_spine * 0.1 + up * 0.1 + forward * 0.015
	out.face = forward.rotated(up, -look)
	out.head_up = up.slerp(Vector3.UP, 0.5)
	var rest_neck := torso * (PELVIS + SPINE)
	var rest_head := rest_neck + (torso.basis * SPINE).normalized() * 0.1 + up * 0.1 + forward * 0.015
	eye_offset = out.head - rest_head
	for side: float in [-1.0, 1.0]:
		var name := "l" if side < 0.0 else "r"
		var shoulder: Vector3 = out.neck - along_spine * 0.05 + chest * SHOULDER_HALF * side
		var grip: Vector3 = grips[side]
		var axis: Vector3 = (bars.basis * (controls.grip_line(side) as Vector3)).normalized()
		var hand: Transform3D = holds[side]
		var blade := PackedVector3Array()
		for p: Vector3 in controls.blade(side):
			blade.append(bars * p)
		out["axis_" + name] = axis
		out["blade_" + name] = blade
		var wrist: Vector3 = wrists[side]
		out["hand_" + name] = hand
		out["shoulder_" + name] = shoulder
		out["grip_" + name] = grip
		out["wrist_" + name] = wrist
		out["along_" + name] = -hand.basis.z
		out["palm_" + name] = hand.basis.x * side
		var outside := maxf(-side * turn, 0.0)
		var inside := maxf(side * turn, 0.0)
		var room := smoothstep(ROOM, 0.5, shoulder.distance_to(wrist))  # a folded arm is not flared any further
		var pole := right * side * (lerpf(0.8, 1.15, high) + 0.5 * outside * room) - up * lerpf(1.0, 0.55, high)  # elbows out
		out["elbow_" + name] = _elbow(shoulder, wrist, UPPER_ARM, FOREARM, pole)
		out["reach_" + name] = controls.reach_front if side > 0.0 else controls.reach_clutch

		var hip: Vector3 = out.pelvis + right * HIP_HALF * side
		var peg := frame * Vector3(PEG.x * side, PEG.y, PEG.z)
		var ankle := peg + up * 0.075 + frame.basis.z * 0.03
		var toe := peg + forward * 0.11 + up * 0.01
		toe -= right * 0.035 * side  # in over the pedal
		if side > 0.0:  # over the brake pedal, and down on it
			toe += up * (0.015 - 0.045 * controls.rear)
		else:  # under the gear pedal and up with it, or above it and down
			var kick := absf(controls.shift)
			var there := absf(controls.aim)
			# the lever's end is at 0.32 m: the middle of the boot's toe goes 4 cm under or over it
			var rise: float = there * (-0.105 + 0.03 * kick if controls.aim > 0.0 else 0.005 - 0.025 * kick)
			toe += up * rise + forward * 0.02 * there
			ankle += up * rise * 0.35
		if side < 0.0 and foot > 0.0:
			var road := frame * Vector3(-0.40, 0.0, -0.47)
			road.y = ground.call(road.x, road.z) + 0.085
			var k := smoothstep(0.0, 1.0, foot)
			var clear := -right * sin(PI * k) * 0.12  # round the peg and engine, not through them
			ankle = ankle.lerp(road, k) + clear
			toe = toe.lerp(road + forward * 0.15 - Vector3.UP * 0.05, k) + clear
		out["hip_" + name] = hip
		out["ankle_" + name] = ankle
		out["toe_" + name] = toe
		var knees := lerpf(0.55, 0.3, braking)  # gripping the tank
		out["knee_" + name] = _elbow(hip, ankle, THIGH, SHIN, forward + right * side * (knees - 0.4 * outside + 0.6 * inside) + up * 0.3)
	return out


# Flat on the back beside the wheels, on the side away from where the bike's top went.
func _lying(frame: Transform3D, ground: Callable) -> Dictionary:
	var along := Vector3(-frame.basis.z.x, 0.0, -frame.basis.z.z).normalized()
	var across := along.cross(Vector3.UP)
	var away := -across if frame.basis.y.dot(across) >= 0.0 else across
	var middle := frame.origin + away * 0.95 + along * 0.3
	var right := along.cross(Vector3.UP)  # head towards the way the bike was going
	# name: along from the pelvis, across to the rider's right, height off the ground
	var spots := {"pelvis": [0.0, 0.0, 0.11], "neck": [0.53, 0.0, 0.11], "head": [0.73, 0.02, 0.135]}
	for side: float in [-1.0, 1.0]:
		var name := "l" if side < 0.0 else "r"
		spots["shoulder_" + name] = [0.48, 0.19 * side, 0.09]
		spots["elbow_" + name] = [0.27, 0.39 * side, 0.06]
		spots["wrist_" + name] = [0.2 if side < 0.0 else 0.44, 0.65 * side, 0.045]
		spots["grip_" + name] = [0.18 if side < 0.0 else 0.47, 0.73 * side, 0.04]
		spots["hip_" + name] = [0.0, 0.095 * side, 0.09]
		spots["knee_" + name] = [-0.41, (0.2 if side < 0.0 else 0.17) * side, 0.08 if side < 0.0 else 0.2]
		spots["ankle_" + name] = [-0.85, 0.28 * side, 0.075]
		spots["toe_" + name] = [-0.92, 0.34 * side, 0.17]
	var out := {"right": right, "up": along, "face": Vector3.UP}
	for name in spots:
		var spot: Array = spots[name]
		var at: Vector3 = middle + along * float(spot[0]) + right * float(spot[1])
		at.y = ground.call(at.x, at.z) + float(spot[2])
		out[name] = at
	return out


func _draw(j: Dictionary) -> void:
	if hands != null:
		hands.draw(j)
	if skinned != null:
		skinned.draw(j)
		return
	var right: Vector3 = j.right
	var spine: Vector3 = (j.neck - j.pelvis).normalized()
	_lay("pelvis", j.pelvis - spine * 0.05, j.pelvis + spine * 0.08, right)
	_lay("torso", j.pelvis, j.neck, right)
	var chest: Vector3 = j.get("chest", right)
	_lay("shoulders", j.neck - spine * 0.05 - chest * SHOULDER_HALF, j.neck - spine * 0.05 + chest * SHOULDER_HALF, spine)
	_lay("neck", j.neck, j.neck + spine * 0.1, right)
	var up: Vector3 = j.get("head_up", j.up)
	var back: Vector3 = -j.face
	back = (back - up * back.dot(up)).normalized()
	head.transform = Transform3D(Basis(up.cross(back), up, back), j.head)
	for name in ["l", "r"]:
		_lay("upper_arm_" + name, j["shoulder_" + name], j["elbow_" + name], right)
		_lay("forearm_" + name, j["elbow_" + name], j["wrist_" + name], right)
		var grip: Vector3 = j["grip_" + name]
		_lay("glove_" + name, j["wrist_" + name], grip + (grip - j["wrist_" + name]).normalized() * 0.025, right)
		_lay("thigh_" + name, j["hip_" + name], j["knee_" + name], right)
		_lay("shin_" + name, j["knee_" + name], j["ankle_" + name], right)
		_lay("cuff_" + name, (j["knee_" + name] as Vector3).lerp(j["ankle_" + name], 0.5), j["ankle_" + name], right)
		var toe: Vector3 = j["toe_" + name]
		var ankle: Vector3 = j["ankle_" + name]
		_lay("boot_" + name, ankle + (ankle - j["knee_" + name]).normalized() * -0.02, toe, right)
