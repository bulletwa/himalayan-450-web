extends RefCounted
# The detailed model from cad/model.py: one mesh node per part, with explode, cutaway, moving
# internals and picking. Private data: assets/bike.json is generated and not committed.

const PATH := "res://assets/bike.json"
const BIN := "res://assets/bike.bin"  # positions, normals, picture coordinates and corners
const CAMO := "res://assets/camo.png"
const MAKER := "res://assets/maker.glb"  # the maker's own model, private (tools/maker_model.py); optional
const MAKER_PARTS := "res://assets/maker.json"
# Systems that sit inside the engine, which the maker's model does not include.
const INSIDE := ["engine", "transmission", "crankshaft", "balancer", "cam chain", "clutch assembly", "alternator", "starter drive", "lubrication system"]
# The twin's list and the maker's name some systems twice.
const SAME := {"exhaust": "silencer and exhaust pipe", "cooling system": "cooling", "electrical": "electrics",
		"seat assembly": "seat", "stands": "stand assembly", "lighting and instrument cluster": "lighting",
		# these showed only a few screws by themselves: they belong to the thing they are screwed to
		"covers": "engine", "crankcase": "engine", "cylinder head": "engine", "gear change": "transmission",
		"windscreen": "bodywork", "side panels": "bodywork", "induction": "fuel and air", "throttle body": "fuel and air"}
# Views that open the engine up and so show its insides.
const ENGINE_VIEWS := ["engine", "transmission", "crankshaft", "balancer", "cam chain", "clutch assembly", "alternator",
		"starter drive", "lubrication system", "crankcase", "cylinder head", "covers", "gear change"]
const CENTRE := Vector3(0, 0.62, -0.72)
# One surface shader; the numbers for each finish come with the model (cad/finishes.py).
const SHADER := """
shader_type spatial;
render_mode cull_disabled%s;
uniform vec3 colour : source_color;
uniform float metal;
uniform float rough;
uniform float spec;
uniform float coat;
uniform float coat_rough;
uniform float grain;  // mm, 0 for a smooth surface
uniform float depth;  // mm
uniform float wear;
uniform float alpha;
uniform bool camo;
uniform sampler2D camo_map : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool cuttable;
uniform float cut_on;
uniform vec3 plane_point;
uniform vec3 plane_normal;
varying vec3 world;
varying vec3 local;
void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	local = VERTEX * length(MODEL_MATRIX[0].xyz);  // in metres, for the grain
}
float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
void fragment() {
	if (cuttable && cut_on > 0.5 && dot(world - plane_point, plane_normal) > 0.0) {
		discard;
	}
	// Inside faces show in red where a casing has been sliced open.
	bool inside = cuttable && cut_on > 0.5 && !FRONT_FACING;
	vec3 base = colour;
	if (camo) {
		vec4 ink = texture(camo_map, UV);
		base = mix(base, ink.rgb, ink.a);
	}
	ALBEDO = inside ? vec3(0.45, 0.06, 0.04) : base;
	METALLIC = metal;
	SPECULAR = spec;
	ROUGHNESS = clamp(rough + wear * (noise(local * 14.0) - 0.5) * 2.0, 0.02, 1.0);
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = coat_rough;
	if (depth > 0.0) {
		vec3 p = local * (1000.0 / grain);
		float fade = clamp(2.0 - 3.0 * length(fwidth(p)), 0.0, 1.0);  // gone before it is fine enough to weave
		float h = noise(p) * depth * 0.001 * fade;
		vec3 dpx = dFdx(VERTEX);
		vec3 dpy = dFdy(VERTEX);
		vec3 r1 = cross(dpy, NORMAL);
		vec3 r2 = cross(NORMAL, dpx);
		float det = dot(dpx, r1);
		NORMAL = normalize(abs(det) * NORMAL - sign(det) * (dFdx(h) * r1 + dFdy(h) * r2));
	}
	%s
}
"""

var meta: Dictionary
var items: Array[Dictionary] = []
var materials := {}
var groups: Array[String] = []
var unplaced: Array[String] = []  # systems whose parts' places on the bike are not known
var explode := 0.0
var cut := false
var only := ""  # show a single group
var fork_move := Vector3.ZERO  # how far the fork sliders sit from their design place, in design axes
var swing_now := 0.0
var placeholders := false  # small parts whose position on the bike is a stand-in
var prices := {}  # part number: row of research/prices.csv
var _lit: StandardMaterial3D
var _solid: Shader
var _finishes := {}  # the maker's surfaces, apart from `materials`, which are all cutting shaders
var _plane_point := Vector3.ZERO
var _plane_normal := Vector3.RIGHT

const PRICES := "../research/prices.csv"  # beside the Godot project; private, never published


static func available() -> bool:
	return FileAccess.file_exists(PATH)


func build(bodies: Array[Node3D], design: Array) -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	meta = data.meta
	var blob := FileAccess.get_file_as_bytes(BIN)
	var meshes: Array[ArrayMesh] = []
	for m in data.meshes:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _vectors(blob, m.v)
		arrays[Mesh.ARRAY_NORMAL] = _vectors(blob, m.n)
		arrays[Mesh.ARRAY_INDEX] = blob.slice(int(m.i[0]), int(m.i[0]) + int(m.i[1]) * 4).to_int32_array()
		if m.has("uv"):
			var flat := blob.slice(int(m.uv[0]), int(m.uv[0]) + int(m.uv[1]) * 4).to_float32_array()
			var uv := PackedVector2Array()
			uv.resize(flat.size() / 2)
			for i in uv.size():
				uv[i] = Vector2(flat[i * 2], flat[i * 2 + 1])
			arrays[Mesh.ARRAY_TEX_UV] = uv
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		meshes.append(mesh)
	var solid := Shader.new()
	solid.code = SHADER % ["", ""]
	var glass := Shader.new()
	glass.code = SHADER % [", depth_draw_never", "ALPHA = clamp(alpha + 0.6 * pow(1.0 - abs(dot(NORMAL, VIEW)), 4.0), 0.0, 1.0);"]
	var picture: ImageTexture = null
	if FileAccess.file_exists(CAMO):
		var image := Image.load_from_file(ProjectSettings.globalize_path(CAMO))
		image.generate_mipmaps()
		picture = ImageTexture.create_from_image(image)
	for inst in data.instances:
		var b: Array = inst.basis
		var home := Transform3D(Basis(Vector3(b[0], b[1], b[2]), Vector3(b[3], b[4], b[5]), Vector3(b[6], b[7], b[8])), _v(inst.at))
		var node := MeshInstance3D.new()
		node.mesh = meshes[int(inst.mesh)]
		var see_through: bool = meta.finishes[inst.finish].alpha < 1.0
		node.material_override = _material(glass if see_through else solid, inst, picture)
		var body := int(inst.body)
		bodies[body].add_child(node)
		inst.group = SAME.get(inst.group, inst.group)
		var group: String = inst.group
		if not groups.has(group):
			groups.append(group)
		var item := {"node": node, "info": inst, "home": home, "to_body": (design[body] as Transform3D).affine_inverse()}
		items.append(item)
		node.transform = item.to_body * home
	groups.sort()
	_solid = solid  # both faces drawn: many of the maker's meshes are open
	if FileAccess.file_exists(MAKER) and FileAccess.file_exists(MAKER_PARTS):
		_add_maker(bodies, design, solid)
	_list_groups()
	_load_prices()


# The bike as web/bake.gd saved it: the light one for riding or the full one for the garage.
func load_baked(bodies: Array[Node3D], design: Array, path: String) -> void:
	meta = (JSON.parse_string(FileAccess.get_file_as_string(PATH)) as Dictionary).meta
	var scene: Node = (load(path) as PackedScene).instantiate()
	for node: MeshInstance3D in scene.get_children():
		var item: Dictionary = node.get_meta("item")
		item = item.duplicate()
		var body := int(item.body)
		scene.remove_child(node)
		node.owner = null
		bodies[body].add_child(node)
		node.cast_shadow = item.shadow
		item["node"] = node
		item["to_body"] = (design[body] as Transform3D).affine_inverse()
		node.transform = item.to_body * (item.home as Transform3D)
		items.append(item)
		var surfaces: Array = [item.get("sliced")]
		for s in node.mesh.get_surface_count():
			surfaces.append(node.mesh.surface_get_material(s))
		for m in surfaces:  # the ones the cutaway has to tell where to slice
			if m is ShaderMaterial:
				materials[m.get_instance_id()] = m
	scene.free()
	_list_groups()
	_load_prices()


# Puts this bike away while the other one is out; `update` shows it again.
func put_away() -> void:
	for item in items:
		item.node.visible = false
		item["shown"] = -1.0


func _load_prices() -> void:
	var file := FileAccess.open(ProjectSettings.globalize_path("res://").path_join(PRICES), FileAccess.READ)
	if file == null:
		return
	var head := file.get_csv_line()
	while not file.eof_reached():
		var line := file.get_csv_line()
		if line.size() != head.size():
			continue
		var row := {}
		for i in head.size():
			row[head[i]] = line[i]
		prices[row.part_number] = row


# Screws and clips draw four times over for shadows nobody can see at road speed. In the garage they count.
func small_shadows(on: bool) -> void:
	for item in items:
		var node: MeshInstance3D = item.node
		if node.mesh.get_aabb().size.length() * item.home.basis.get_scale().x < 0.1:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# "£353.72", or "" when nothing was found.
func price(sku: String) -> String:
	if not prices.has(sku):
		return ""
	var row: Dictionary = prices[sku]
	var sign: String = {"INR": "₹", "GBP": "£", "USD": "$", "EUR": "€"}.get(row.currency, row.currency + " ")
	return sign + row.price


# Only systems with something to show are listed; those made only of unplaced parts are noted.
func _list_groups() -> void:
	groups.clear()
	unplaced.clear()
	var placed := {}
	for item in items:
		if item.get("replaced", false):
			continue
		var group: String = item.info.group
		if not groups.has(group):
			groups.append(group)
		if item.info.loose:
			placed[group] = false
	unplaced.assign(placed.keys())
	groups.sort()


# The maker's meshes become items like any other, so they move, explode and can be picked. They replace
# the twin's outside shapes; the twin keeps what is inside the casings and anything the maker left out.
func _add_maker(bodies: Array[Node3D], design: Array, shader: Shader) -> void:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(ProjectSettings.globalize_path(MAKER), state) != OK:
		return
	var scene := document.generate_scene(state)
	var table: Array = JSON.parse_string(FileAccess.get_file_as_string(MAKER_PARTS))
	var drawn_numbers := {}
	for row in table:
		drawn_numbers[row.sku] = true
	for item in items:
		var info: Dictionary = item.info
		var kind: String = "" if info.motion == null else info.motion.kind
		if kind in ["shock", "rocker", "link"]:
			item["replaced"] = drawn_numbers.has(info.sku)
		else:  # the maker's model has the whole outside; the twin keeps only what is inside the engine
			var internal: bool = (info.group in INSIDE or kind in ["spin", "piston", "rod", "valve"]) and not info.cut
			item["replaced"] = not internal
			item["internal"] = internal
	for row in table:
		var node := scene.find_child(row.node, true, false) as MeshInstance3D
		if node == null:
			continue
		var home := node.transform
		node.get_parent().remove_child(node)
		node.owner = null
		var body := int(row.body)
		bodies[body].add_child(node)
		row.group = SAME.get(row.group, row.group)
		# The tank's graphics are separate see-through sheets: they would float over the sliced shell.
		var paint := node.mesh.surface_get_material(0) as BaseMaterial3D
		var graphic: bool = paint != null and paint.albedo_texture != null and paint.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
		var decal: bool = graphic and row.group == "fuel tank"
		var item := {"decal": decal, "graphic": graphic, "node": node, "info": row, "home": home, "to_body": (design[body] as Transform3D).affine_inverse()}
		if row.cut:  # drawn with the cutting shader while the bike is sliced open
			item["sliced"] = _material(shader, row, null)
		_finish(node, row)
		items.append(item)
		node.transform = item.to_body * home
	scene.free()


# The maker's model keeps the export's defaults for surfaces: rubber, plastic and paint are all marked as
# bright metal. Its colours and pictures are kept and each surface is given the finish of what it is.
func _finish(node: MeshInstance3D, row: Dictionary) -> void:
	for s in node.mesh.get_surface_count():
		var made := node.mesh.surface_get_material(s) as BaseMaterial3D
		if made != null and row.name == "LED HEADLAMP WITHOUT RIM" and made.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			var lit := made.duplicate() as BaseMaterial3D  # the headlamp is on whenever the engine is
			lit.emission_enabled = true
			lit.emission = Color(1.0, 0.97, 0.92)
			lit.emission_energy_multiplier = 2.0
			node.set_surface_override_material(s, lit)
			continue
		if made == null or made.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
				or (made.metallic > 0.95 and made.roughness < 0.05):  # glass, graphics and mirrors are right
			continue
		var kind := _kind(made.resource_name, row.group, String(row.name).to_upper(), made.albedo_color.v)
		var key := "maker %d %s" % [made.get_instance_id(), kind]
		if not _finishes.has(key):
			_finishes[key] = _surface(made, kind)
		node.set_surface_override_material(s, _finishes[key])


# A finish from cad/finishes.py, from the maker's name for the material and what the part is.
func _kind(material: String, group: String, part: String, light: float) -> String:
	var has := func(words: Array) -> bool: return words.any(func(w): return part.contains(w))
	if group == "seat":
		return "seat"
	if material == "Material.015" and group.ends_with("wheel"):
		return "tyre"
	if has.call(["GRIP"]):
		return "rubber"
	if has.call(["SWITCH"]):
		return "plastic"
	if material.begins_with("mat_black_gloss"):
		return "gloss_black"
	if material.contains("screw"):
		return "zinc"
	if material.begins_with("chrome"):
		return "chrome"
	if material.begins_with("mat_silver"):
		return "alu"
	if material.begins_with("metal_silver"):
		return "alu"
	if material.begins_with("bromze"):
		return "cat_shield"
	if material.begins_with("mat_black_rough"):
		return "plastic"
	if material.begins_with("metal_black") or material.begins_with("mat_black"):
		if group == "engine":
			return "engine_black"
		return "plastic" if group.contains("mudguard") or group == "bodywork" else "powder"
	if not material.begins_with("solid_"):
		return ""  # pictured or specially made: only its shine is put right
	if has.call(["BOLT", "NUT", "WASHER", "SCREW", "CLIP", "CLAMP", "STUD", "SPACER", "RING"]):
		return "zinc"
	if has.call(["SEAL", "DAMPER", "HOSE", "GROMMET", "RUBBER"]):
		return "rubber"
	if has.call(["PAINTED", "MUDGUARD"]) or group in ["fuel tank", "bodywork"]:
		return "paint"
	if group == "silencer and exhaust pipe":
		return "muffler"
	if group in ["electrics", "electrical", "fuel and air", "induction", "controls", "throttle body"]:
		return "plastic"
	return "alu" if light > 0.6 else "powder"


func _surface(made: BaseMaterial3D, kind: String) -> Material:
	if kind == "" or made.albedo_texture != null or made.normal_texture != null:
		var own := made.duplicate() as BaseMaterial3D
		var f: Dictionary = meta.finishes.get(kind, {})
		own.metallic = f.get("metal", minf(made.metallic, 0.3))
		own.roughness = f.get("rough", made.roughness)
		return own
	var f: Dictionary = meta.finishes[kind]
	var colour := made.albedo_color
	if colour.s > 0.35 and colour.v > 0.3 and made.resource_name.begins_with("solid_"):
		colour = Color(0.45, 0.45, 0.46)  # the export marks some parts in false colours
	if kind in ["plastic", "rubber", "powder", "gloss_black", "seat"]:
		colour = colour.darkened(0.3)  # no longer a metal, the same value reads grey
	var m := ShaderMaterial.new()
	m.shader = _solid
	for pair in [["colour", colour], ["metal", f.metal], ["rough", f.rough], ["spec", f.spec], ["coat", f.coat],
			["coat_rough", f.coat_rough], ["grain", f.grain], ["depth", f.depth], ["wear", f.wear], ["alpha", 1.0],
			["camo", false], ["cuttable", false]]:
		m.set_shader_parameter(pair[0], pair[1])
	return m


func _vectors(blob: PackedByteArray, entry: Array) -> PackedVector3Array:
	var flat := blob.slice(int(entry[0]), int(entry[0]) + int(entry[1]) * 4).to_float32_array()
	var out := PackedVector3Array()
	out.resize(flat.size() / 3)
	for i in out.size():
		out[i] = Vector3(flat[i * 3], flat[i * 3 + 1], flat[i * 3 + 2])
	return out


func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


func _material(shader: Shader, inst: Dictionary, picture: Texture2D) -> ShaderMaterial:
	var c: Array = inst.colour
	var key := "%s %s %s" % [c, inst.finish, inst.cut]
	if not materials.has(key):
		var m := ShaderMaterial.new()
		m.shader = shader
		var f: Dictionary = meta.finishes[inst.finish]
		m.set_shader_parameter("colour", Color(c[0], c[1], c[2]))
		m.set_shader_parameter("metal", f.metal)
		m.set_shader_parameter("rough", f.rough)
		m.set_shader_parameter("spec", f.spec)
		m.set_shader_parameter("coat", f.coat)
		m.set_shader_parameter("coat_rough", f.coat_rough)
		m.set_shader_parameter("grain", f.grain)
		m.set_shader_parameter("depth", f.depth)
		m.set_shader_parameter("wear", f.wear)
		m.set_shader_parameter("alpha", f.alpha)
		m.set_shader_parameter("camo", f.camo and picture != null)
		m.set_shader_parameter("camo_map", picture)
		m.set_shader_parameter("cuttable", inst.cut)
		materials[key] = m
	return materials[key]


# Pose every part. `crank` is the four-stroke angle (0..4 pi), `swing` the swingarm angle and
# `shaft` the gearbox output angle. `frame` is the frame body's world transform.
func update(crank: float, swing: float, shaft: float, frame: Transform3D, design_frame: Transform3D) -> void:
	_plane_point = frame.origin
	_plane_normal = frame.basis.x
	for m in materials.values():
		m.set_shader_parameter("cut_on", 1.0 if cut else 0.0)
		m.set_shader_parameter("plane_point", frame.origin)
		m.set_shader_parameter("plane_normal", frame.basis.x)
	var link := _linkage(swing)
	swing_now = swing
	for item in items:
		var info: Dictionary = item.info
		var node: MeshInstance3D = item.node
		var stand_in: bool = info.loose
		# Engine and gearbox internals are inside their casings: draw them only once something opens them.
		var inside: bool = info.group in ["engine", "transmission"] and not info.cut
		var opened: bool = cut or explode > 0.0 or only != ""
		node.visible = (only == "" or info.group == only) and (not stand_in or placeholders or explode > 0.0 or only != "") \
				and (not inside or opened) and not (cut and item.get("decal", false))
		if item.has("replaced"):  # one of the twin's own parts, with the maker's model loaded
			# Its engine insides show only when the engine is opened, never strewn about with the maker's parts.
			node.visible = node.visible and not item.replaced
			if item.get("internal", false):
				node.visible = node.visible and explode <= 0.0 and (cut or only in ENGINE_VIEWS)
		if item.get("lit", false) and not item.get("replaced", false):
			node.visible = true  # a selected part shows even if it is normally out of sight
		if item.has("sliced"):
			node.material_override = item.sliced if cut else null
		var motion = info.motion
		var t: Transform3D = item.home
		if motion != null:
			t = _moved(motion, t, crank, shaft, link)
		if explode > 0.0:
			t.origin += ((item.home.origin - CENTRE) * Vector3(2.4, 0.8, 0.8) + Vector3(0, 0.75, 0)) * explode
		if motion != null or explode != item.get("shown", -1.0):
			node.transform = item.to_body * t
			item["shown"] = explode


func _about(centre: Vector3, angle: float, t: Transform3D) -> Transform3D:
	var turn := Basis(Vector3.RIGHT, angle)
	return Transform3D(turn * t.basis, centre + turn * (t.origin - centre))


func _piston_drop(theta: float) -> float:
	var r: float = meta.stroke / 2.0
	var l: float = meta.rod
	return r * (1.0 - cos(theta)) + l - sqrt(l * l - pow(r * sin(theta), 2.0))


func _moved(motion: Dictionary, t: Transform3D, crank: float, shaft: float, link: Dictionary) -> Transform3D:
	var axis := _v(meta.axis)
	match motion.kind:
		"spin":
			var rate: String = motion.ratio
			var angle := 0.0
			match rate:
				"crank": angle = crank
				"cam": angle = crank * 0.5
				"clutch": angle = -crank * 36.0 / 73.0
				"balancer": angle = -crank
				"output": angle = shaft
			return _about(_v(motion.centre), -angle, t)
		"piston":
			t.origin -= axis * _piston_drop(crank)
		"rod":
			var r: float = meta.stroke / 2.0
			var centre := _v(meta.crank)
			var big: Vector3 = centre + (axis * cos(crank) + _v(meta.forward) * sin(crank)) * r
			var small: Vector3 = centre + axis * (r + meta.rod - _piston_drop(crank))
			var lean := Basis(Quaternion(axis, (small - big).normalized()))
			return Transform3D(lean * t.basis, big)
		"valve":
			var cams: Dictionary = meta.cams
			var exhaust: bool = motion.exhaust
			var peak: float = deg_to_rad(720.0 - cams.exhaust_centre) if exhaust else deg_to_rad(cams.intake_centre)
			var duration: float = deg_to_rad(cams.exhaust_duration if exhaust else cams.intake_duration)
			var since := fposmod(crank - peak + duration / 2.0, 4.0 * PI)
			if since < duration:
				var lift: float = (cams.exhaust_lift if exhaust else cams.intake_lift) * pow(sin(PI * since / duration), 2.0)
				t.origin -= _v(motion.axis) * lift
		"rocker":
			return _about(_v(meta.rocker), link.rocker_turn, t)
		"link":
			return _segment(_v(meta.joint), _v(meta.arm), link.joint, link.arm, t)
		"shock":
			return _segment(_v(meta.shock_low), _v(meta.shock_top), link.shock, _v(meta.shock_top), t)
		"hose", "rearhose", "chain":  # flexible: one end stays, the other follows the wheel
			var a := _v(motion.a)
			var b := _v(motion.b)
			var moved: Vector3 = a + fork_move
			if motion.kind != "hose":
				var pivot := _v(meta.pivot)
				moved = pivot + Basis(Vector3.RIGHT, -swing_now) * (a - pivot)
			return _segment(a, b, moved, b, t)
	return t


# Carry a part that joins a0-b0 so that it joins a1-b1, stretching along its length.
func _segment(a0: Vector3, b0: Vector3, a1: Vector3, b1: Vector3, t: Transform3D) -> Transform3D:
	var from := (b0 - a0).normalized()
	var stretch := (b1 - a1).length() / (b0 - a0).length()
	var s := Basis(Vector3.RIGHT, from, Vector3.RIGHT.cross(from))
	var scale_along := s * Basis.from_scale(Vector3(1.0, stretch, 1.0)) * s.transposed()
	var turn := Basis(Quaternion(from, (b1 - a1).normalized()))
	var m := turn * scale_along
	return Transform3D(m * t.basis, a1 + m * (t.origin - a0))


# Same construction as the physics linkage, in Godot axes.
func _linkage(swing: float) -> Dictionary:
	var pivot := _v(meta.pivot)
	var rocker := _v(meta.rocker)
	var l: Dictionary = meta.linkage
	var arm: Vector3 = pivot + Basis(Vector3.RIGHT, -swing) * (_v(meta.arm) - pivot)
	var d := Vector2(-(arm.z - rocker.z), arm.y - rocker.y)
	var a: float = l.rocker_link_arm
	var cos_angle := clampf((a * a + d.length_squared() - l.link_length * l.link_length) / (2.0 * a * d.length()), -1.0, 1.0)
	var angle := atan2(d.y, d.x) + acos(cos_angle)
	var at := func(radius: float, ang: float) -> Vector3: return rocker + Vector3(0, sin(ang), -cos(ang)) * radius
	var joint: Vector3 = at.call(a, angle)
	var rest := _v(meta.joint) - rocker
	return {
		"arm": arm, "joint": joint, "shock": at.call(l.rocker_shock_arm, angle + l.rocker_angle),
		"rocker_turn": angle - atan2(rest.y, -rest.z),
	}


# The part whose surface the ray meets first. Graphics sheets are looked through, and so is the half
# of a casing that the cutaway has sliced off.
func pick(from: Vector3, direction: Vector3) -> Dictionary:
	var best := {}
	var near := INF
	for item in items:
		var node: MeshInstance3D = item.node
		if not node.visible or item.get("graphic", false):
			continue
		var inverse := node.global_transform.affine_inverse()
		var at: Vector3 = inverse * from
		var along: Vector3 = (inverse.basis * direction).normalized()
		if node.mesh.get_aabb().grow(0.002).intersects_ray(at, along) == null:
			continue
		if not item.has("faces"):
			item["faces"] = node.mesh.generate_triangle_mesh()
		for layer in 24:
			var hit: Dictionary = item.faces.intersect_ray(at, along)
			if hit.is_empty():
				break
			var world: Vector3 = node.global_transform * hit.position
			if cut and item.info.cut and (world - _plane_point).dot(_plane_normal) > 0.0:
				at = hit.position + along * 0.0002  # sliced away: look for the next surface behind it
				continue
			if from.distance_to(world) < near:
				near = from.distance_to(world)
				best = item
			break
	return best


# Every copy of the same part: by part number, or the one piece if it has none.
func copies(item: Dictionary) -> Array:
	if item.is_empty():
		return []
	var sku: String = item.info.sku
	if sku == "":
		return [item]
	return items.filter(func(i): return i.info.sku == sku and not i.get("replaced", false))


# One look for every part: a tint on its surface, and a faint one drawn through whatever is in front.
func highlight(chosen: Array) -> void:
	if _lit == null:
		_lit = _tint(0.6, false)
		_lit.next_pass = _tint(0.22, true)
	for other in items:
		if other.get("lit", false):
			other.node.material_overlay = null
			other["lit"] = false
			other["shown"] = -1.0
	for item in chosen:
		item.node.material_overlay = _lit
		item["lit"] = true


func _tint(alpha: float, through: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = Color(1.0, 0.5, 0.05, alpha)
	m.no_depth_test = through
	m.render_priority = 2 if through else 1
	return m


func select(item: Dictionary) -> void:
	highlight(copies(item))
