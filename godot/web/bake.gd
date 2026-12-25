extends SceneTree
# godot --path godot --script web/bake.gd
# Saves the bike as the game has built it, with its finished surfaces, as two scenes the browser build loads:
#   assets/light.scn  for riding: only what can be seen, pieces that move together merged into one per surface,
#                     simplified to within about a millimetre
#   assets/full.scn   for the garage: every part as it is, vertex data packed smaller
# Every node carries what parts.gd needs to treat it as a part (meta "item").

const TOLERANCE := 0.0009  # m, how far a simplified surface may stray
const NEAR := 0.0003  # on the bars and tank, which the rider sees from half a metre
const SEEN_SIZE := 2048
const SEEN_DISTANCE := 2.6
const AZIMUTHS := 24
const ELEVATIONS := [-8.0, 5.0, 18.0, 32.0, 48.0, 66.0, 86.0]

var scene: Node
var frame := 0
var parts: Array = []  # what is drawn while riding: {item, keep}
var bodies: Array = []
var views: Array = []  # [body, camera transform]
var view_at := -1
var seen := {}
var box: SubViewport
var camera: Camera3D
var proxies: Array = []  # per body, the stand-ins drawn in plain colours


func _initialize() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 2:
		scene.set_physics_process(false)
		scene.set_process(false)
		_collect()
		_build_views()
	elif frame == 4:
		root.disable_3d = true
		for i in views.size():
			view_at = i
			_aim()
			RenderingServer.force_draw(false)  # now: a window that is covered is otherwise not redrawn
			_read()
		if true:
			var unseen := PackedStringArray()
			for i in parts.size():
				if not seen.has(i) and not parts[i].keep:
					unseen.append(str(i))
			print("views %d, unseen signature %s" % [views.size(), ",".join(unseen).md5_text()])
			_save_light()
			_save_full()
			quit()
	return false


func _collect() -> void:
	var model = scene.model
	scene.mirrors.set_live(false)
	scene.controls.rest()
	model.update(0.0, 0.0, 0.0, scene.sim.transforms()[0], scene.design[0])
	var keep := {}  # parts the game looks up or moves by itself: they stay as they are
	for m in scene.mirrors.mirrors:
		keep[m.node] = true
	for p in scene.controls._pieces:
		keep[p.item.node] = true
	for item in model.items:
		var node: MeshInstance3D = item.node
		if not node.visible:
			continue
		var alone: bool = keep.has(node) or item.info.get("node", "") == "m2284" or item.info.get("motion") != null or _clear(node)
		parts.append({"item": item, "keep": alone, "body": scene.parts.find(node.get_parent())})
	print("items %d, drawn while riding %d" % [model.items.size(), parts.size()])


func _surface_material(node: MeshInstance3D, s: int) -> Material:
	if node.material_override != null:
		return node.material_override
	var m := node.get_surface_override_material(s)
	return m if m != null else node.mesh.surface_get_material(s)


func _clear(node: MeshInstance3D) -> bool:
	for s in node.mesh.get_surface_count():
		var m := _surface_material(node, s)
		if m is BaseMaterial3D and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return true
		if m is ShaderMaterial and float(m.get_shader_parameter("alpha")) < 1.0 and m.get_shader_parameter("alpha") != null:
			return true
	return false


# Which parts can be seen at all. Each rigid body is looked at on its own, so that nothing is judged hidden
# by a part that can move out of the way (bars, fork, wheels, swingarm). Clear parts hide nothing.
func _build_views() -> void:
	box = SubViewport.new()
	box.size = Vector2i(SEEN_SIZE, SEEN_SIZE)
	box.own_world_3d = true
	box.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(box)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	camera = Camera3D.new()
	camera.environment = env
	camera.fov = 45.0
	box.add_child(camera)
	var by_body := {}
	for i in parts.size():
		var item: Dictionary = parts[i].item
		var node: MeshInstance3D = item.node
		if _clear(node):
			seen[i] = true
			continue
		var proxy := MeshInstance3D.new()
		proxy.mesh = node.mesh
		proxy.transform = item.home
		var flat := StandardMaterial3D.new()
		flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		flat.cull_mode = BaseMaterial3D.CULL_DISABLED
		var n := i + 1
		flat.albedo_color = Color8((n & 63) * 4 + 2, ((n >> 6) & 63) * 4 + 2, ((n >> 12) & 63) * 4 + 2)
		proxy.material_override = flat
		proxy.visible = false
		box.add_child(proxy)
		if not by_body.has(parts[i].body):
			by_body[parts[i].body] = []
		by_body[parts[i].body].append(proxy)
	for body in by_body:
		var around := AABB()
		var first := true
		for proxy in by_body[body]:
			var its: AABB = proxy.transform * proxy.mesh.get_aabb()
			around = its if first else around.merge(its)
			first = false
		var middle := around.get_center()
		for e in ELEVATIONS:
			for a in AZIMUTHS:
				var azimuth := TAU * a / AZIMUTHS
				var up := deg_to_rad(e)
				var from := middle + Vector3(cos(up) * sin(azimuth), sin(up), cos(up) * cos(azimuth)) * SEEN_DISTANCE
				views.append([by_body[body], Transform3D(Basis.looking_at(middle - from, Vector3.UP), from)])
	proxies = by_body.values()


func _aim() -> void:
	for group in proxies:
		for proxy in group:
			proxy.visible = group == views[view_at][0]
	camera.transform = views[view_at][1]
	camera.force_update_transform()  # or the server draws from where the camera was


func _read() -> void:
	var img := box.get_texture().get_image()
	if OS.has_environment("BAKE_LOOK") and view_at % 70 == 3:
		img.save_png(OS.get_environment("BAKE_LOOK") + "/view%d.png" % view_at)
	img.convert(Image.FORMAT_RGBA8)
	var data := img.get_data()
	var last := -1
	for p in range(0, data.size(), 4):
		var code := (data[p] >> 2) | ((data[p + 1] >> 2) << 6) | ((data[p + 2] >> 2) << 12)
		if code != last:
			last = code
			if code > 0:
				seen[code - 1] = true


# A surface's arrays in design space, with only what its material uses.
func _placed(item: Dictionary, s: int, material: Material) -> Array:
	var from: Array = item.node.mesh.surface_get_arrays(s)
	var home: Transform3D = item.home
	var turn := home.basis.inverse().transposed()
	var points: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = from[Mesh.ARRAY_NORMAL]
	for i in points.size():
		points[i] = home * points[i]
		normals[i] = (turn * normals[i]).normalized()
	var index := PackedInt32Array()
	if from[Mesh.ARRAY_INDEX] != null:
		index = from[Mesh.ARRAY_INDEX]
	else:
		for i in points.size():
			index.append(i)
	if home.basis.determinant() < 0.0:  # mirrored: keep the faces facing out
		for i in range(0, index.size(), 3):
			var t := index[i + 1]
			index[i + 1] = index[i + 2]
			index[i + 2] = t
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = points
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_INDEX] = index
	var pictured := material is BaseMaterial3D and (material.albedo_texture != null or material.normal_texture != null
			or material.roughness_texture != null or material.metallic_texture != null or material.emission_texture != null)
	if pictured or (material is ShaderMaterial and material.get_shader_parameter("camo") == true):
		out[Mesh.ARRAY_TEX_UV] = from[Mesh.ARRAY_TEX_UV]
	if material is BaseMaterial3D and material.normal_texture != null and from[Mesh.ARRAY_TANGENT] != null:
		var tangents: PackedFloat32Array = from[Mesh.ARRAY_TANGENT]
		for i in points.size():
			var t := (home.basis * Vector3(tangents[i * 4], tangents[i * 4 + 1], tangents[i * 4 + 2])).normalized()
			tangents[i * 4] = t.x
			tangents[i * 4 + 1] = t.y
			tangents[i * 4 + 2] = t.z
		out[Mesh.ARRAY_TANGENT] = tangents
	return out


# Many of the maker's meshes give every triangle its own corners, and nothing can be taken out of those. Corners at
# one point that face about the same way and carry the same picture coordinates become one.
func _weld(a: Array) -> Array:
	var points: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var uv = a[Mesh.ARRAY_TEX_UV]
	var cells := {}
	var to := PackedInt32Array()
	to.resize(points.size())
	var kept := PackedInt32Array()
	for i in points.size():
		var cell := Vector3i((points[i] * 20000.0).round())
		var found := -1
		for j in cells.get(cell, []):
			var other := kept[j]
			if normals[other].dot(normals[i]) > 0.8 and (uv == null or uv[other].distance_squared_to(uv[i]) < 1e-6):
				found = j
				break
		if found < 0:
			found = kept.size()
			kept.append(i)
			if not cells.has(cell):
				cells[cell] = []
			cells[cell].append(found)
		to[i] = found
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var p2 := PackedVector3Array()
	var n2 := PackedVector3Array()
	var uv2 := PackedVector2Array()
	var t2 := PackedFloat32Array()
	for i in kept:
		p2.append(points[i])
		n2.append(normals[i])
		if uv != null:
			uv2.append(uv[i])
		if a[Mesh.ARRAY_TANGENT] != null:
			t2.append_array(a[Mesh.ARRAY_TANGENT].slice(i * 4, i * 4 + 4))
	var index := PackedInt32Array()
	var old: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	for i in range(0, old.size(), 3):
		var x := to[old[i]]
		var y := to[old[i + 1]]
		var z := to[old[i + 2]]
		if x != y and y != z and x != z:
			index.append_array([x, y, z])
	out[Mesh.ARRAY_VERTEX] = p2
	out[Mesh.ARRAY_NORMAL] = n2
	out[Mesh.ARRAY_INDEX] = index
	if uv != null:
		out[Mesh.ARRAY_TEX_UV] = uv2
	if a[Mesh.ARRAY_TANGENT] != null:
		out[Mesh.ARRAY_TANGENT] = t2
	return out


# Fewer triangles, never further than `tolerance` from the surface that was there.
func _simplify(arrays: Array, tolerance: float) -> Array:
	arrays = _weld(arrays)
	if (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() < 36:
		return arrays
	var work := ImporterMesh.new()
	work.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	work.generate_lods(60.0, 25.0, [])
	var out := work.get_surface_arrays(0)
	var best := -1
	for l in work.get_surface_lod_count(0):
		if work.get_surface_lod_size(0, l) <= tolerance:
			best = l
	if best >= 0:
		out[Mesh.ARRAY_INDEX] = work.get_surface_lod_indices(0, best)
	return out


# Drops the vertices no triangle uses, and joins one surface's arrays onto another's.
func _append(into: Dictionary, arrays: Array) -> void:
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var moved := {}
	var old := PackedInt32Array()
	var base: int = into.count
	var added := PackedInt32Array()
	added.resize(index.size())
	for i in index.size():
		var v := index[i]
		if not moved.has(v):
			moved[v] = base + old.size()
			old.append(v)
		added[i] = moved[v]
	into.index.append_array(added)
	into.count = base + old.size()
	for v in old:
		into.points.append(arrays[Mesh.ARRAY_VERTEX][v])
		into.normals.append(arrays[Mesh.ARRAY_NORMAL][v])
		if arrays[Mesh.ARRAY_TEX_UV] != null:
			into.uv.append(arrays[Mesh.ARRAY_TEX_UV][v])
		if arrays[Mesh.ARRAY_TANGENT] != null:
			for k in 4:
				into.tangents.append(arrays[Mesh.ARRAY_TANGENT][v * 4 + k])


func _empty() -> Dictionary:
	return {"count": 0, "index": PackedInt32Array(), "points": PackedVector3Array(), "normals": PackedVector3Array(),
			"uv": PackedVector2Array(), "tangents": PackedFloat32Array()}


func _mesh_of(joined: Dictionary) -> Array:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = joined.points
	a[Mesh.ARRAY_NORMAL] = joined.normals
	a[Mesh.ARRAY_INDEX] = joined.index
	if not joined.uv.is_empty():
		a[Mesh.ARRAY_TEX_UV] = joined.uv
	if not joined.tangents.is_empty():
		a[Mesh.ARRAY_TANGENT] = joined.tangents
	return a


func _add(mesh: ArrayMesh, arrays: Array, material: Material) -> void:
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	mesh.surface_set_material(mesh.get_surface_count() - 1, material)


func _node(top: Node3D, mesh: ArrayMesh, data: Dictionary) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.set_meta("item", data)
	top.add_child(node)
	node.owner = top


func _data(part: Dictionary) -> Dictionary:
	var item: Dictionary = part.item
	var data := {"info": item.info, "body": part.body, "home": item.home, "shadow": item.node.cast_shadow}
	for key in ["decal", "graphic", "replaced", "internal"]:
		if item.has(key):
			data[key] = item[key]
	return data


var _riding := {}  # material: the one the riding scene wears


# The camouflage paint is drawn 3840 pixels wide: a quarter of that is plenty at riding distance, and it is
# most of the file and of a phone's picture memory. The garage keeps the whole one.
func _for_riding(material: Material) -> Material:
	if not (material is ShaderMaterial and material.get_shader_parameter("camo_map") is Texture2D):
		return material
	if not _riding.has(material):
		var copy: ShaderMaterial = material.duplicate()
		var picture: Image = copy.get_shader_parameter("camo_map").get_image()
		if picture.is_compressed():
			picture.decompress()
		picture.resize(picture.get_width() / 2, picture.get_height() / 2, Image.INTERPOLATE_LANCZOS)
		picture.generate_mipmaps()
		copy.set_shader_parameter("camo_map", ImageTexture.create_from_image(picture))
		_riding[material] = copy
	return _riding[material]


func _save_light() -> void:
	var top := Node3D.new()
	var merged := {}
	var before := 0
	var after := 0
	var hidden := 0
	for i in parts.size():
		var part: Dictionary = parts[i]
		var item: Dictionary = part.item
		var node: MeshInstance3D = item.node
		if not seen.has(i) and not part.keep:
			hidden += 1
			continue
		if part.keep:  # its own node, in its own coordinates
			var own := ArrayMesh.new()
			for s in node.mesh.get_surface_count():
				_add(own, node.mesh.surface_get_arrays(s), _for_riding(_surface_material(node, s)))
				before += node.mesh.surface_get_array_index_len(s) / 3
				after += node.mesh.surface_get_array_index_len(s) / 3
			_node(top, own, _data(part))
			continue
		var small: bool = node.mesh.get_aabb().size.length() * item.home.basis.get_scale().x < 0.1
		for s in node.mesh.get_surface_count():
			var material := _for_riding(_surface_material(node, s))
			var placed := _placed(item, s, material)
			before += placed[Mesh.ARRAY_INDEX].size() / 3
			var close: bool = part.body == 2 or item.info.group == "fuel tank"
			var simple := _simplify(placed, NEAR if close else TOLERANCE)
			after += simple[Mesh.ARRAY_INDEX].size() / 3
			var key := [part.body, small, material, simple[Mesh.ARRAY_TEX_UV] != null, simple[Mesh.ARRAY_TANGENT] != null]
			if not merged.has(key):
				merged[key] = _empty()
			_append(merged[key], simple)
	for key in merged:
		var mesh := ArrayMesh.new()
		_add(mesh, _mesh_of(merged[key]), key[2])
		var info := {"node": "", "name": "merged", "sku": "", "group": "frame", "motion": null, "loose": false, "cut": false}
		_node(top, mesh, {"info": info, "body": key[0], "home": Transform3D.IDENTITY,
				"shadow": GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if key[1] else GeometryInstance3D.SHADOW_CASTING_SETTING_ON})
	print("light: never seen %d, merged into %d, nodes %d, triangles %d -> %d" % [hidden, merged.size(), top.get_child_count(), before, after])
	_write(top, "res://assets/light.scn")


func _save_full() -> void:
	var top := Node3D.new()
	var model = scene.model
	var shared := {}  # one packed mesh for parts that share one
	for item in model.items:
		var node: MeshInstance3D = item.node
		var key := [node.mesh, node.material_override]
		for s in node.mesh.get_surface_count():
			key.append(_surface_material(node, s))
		if not shared.has(key):
			var mesh := ArrayMesh.new()
			for s in node.mesh.get_surface_count():
				_add(mesh, node.mesh.surface_get_arrays(s), _surface_material(node, s))
			shared[key] = mesh
		var data := _data({"item": item, "body": scene.parts.find(node.get_parent())})
		if item.has("sliced"):
			data["sliced"] = item.sliced
		_node(top, shared[key], data)
	print("full: %d nodes, %d meshes" % [top.get_child_count(), shared.size()])
	_write(top, "res://assets/full.scn")


func _write(top: Node3D, path: String) -> void:
	var packed := PackedScene.new()
	packed.pack(top)
	var error := ResourceSaver.save(packed, path, ResourceSaver.FLAG_COMPRESS)
	print("%s: %s, %.1f MB" % [path, error_string(error), FileAccess.get_file_as_bytes(path).size() / 1e6])
	top.free()
