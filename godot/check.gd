extends SceneTree
# Checks of the moving internals. Run: Godot --path godot --script check.gd

const Parts := preload("res://parts.gd")


func _initialize() -> void:
	var bodies: Array[Node3D] = []
	var design := []
	for i in 7:
		var node := Node3D.new()
		root.add_child(node)
		bodies.append(node)
		design.append(Transform3D.IDENTITY)
	var model := Parts.new()
	model.build(bodies, design)
	var meta: Dictionary = model.meta
	var bad: Array[String] = []
	var rest: Dictionary = model._linkage(0.0)
	if rest.joint.distance_to(model._v(meta.joint)) > 0.001 or rest.shock.distance_to(model._v(meta.shock_low)) > 0.001:
		bad.append("linkage does not match the design pose")
	var top: Vector3 = model._v(meta.shock_top)
	var squeezed: Dictionary = model._linkage(0.35)
	var stroke: float = top.distance_to(rest.shock) - top.distance_to(squeezed.shock)
	if stroke < 0.05 or stroke > 0.09:
		bad.append("shock stroke %f" % stroke)
	if absf(model._piston_drop(0.0)) > 1e-6 or absf(model._piston_drop(PI) - meta.stroke) > 1e-6:
		bad.append("piston stroke")
	# Turn the engine two revolutions: parts must move and come back.
	var moving: Array = model.items.filter(func(i): return i.info.motion != null)
	var kinds := {}
	for item in moving:
		var kind: String = item.info.motion.kind
		if kind in ["piston", "rod", "valve"]:
			var far := 0.0
			for step in 73:
				var t: Transform3D = model._moved(item.info.motion, item.home, step * PI / 18.0, 0.0, rest)
				far = maxf(far, t.origin.distance_to(item.home.origin))
			kinds[kind] = maxf(kinds.get(kind, 0.0), far)
	if not (kinds.get("piston", 0.0) > 0.08 and kinds.get("valve", 0.0) > 0.008 and kinds.get("rod", 0.0) > 0.02):
		bad.append("internals do not move: %s" % kinds)
	# With the maker's model loaded: none of the twin's outside parts may show, and nothing that rides
	# on the frame may sit in a wheel hub, or it would be left behind when the suspension moves.
	if model.items.any(func(i): return i.has("replaced")):
		model.update(0.0, 0.0, 0.0, Transform3D.IDENTITY, Transform3D.IDENTITY)
		# (the drag links are the exception: the maker's model has none, so the twin's fill the gap)
		var old := model.items.filter(func(i): return i.has("replaced") and i.node.visible \
				and not (i.info.motion != null and i.info.motion.kind == "link"))
		if not old.is_empty():
			bad.append("%d old parts showing, e.g. %s" % [old.size(), old[0].info.name])
		for item in model.items:
			if not item.info.has("node") or int(item.info.body) != 0 or item.info.motion != null:
				continue
			var box: AABB = item.home * item.node.mesh.get_aabb()
			var c := box.get_center()
			for end in [Vector2(0.0, 0.328), Vector2(1.51, 0.345)]:
				if absf(c.x) < 0.14 and Vector2(-c.z, c.y).distance_to(end) < 0.08 and box.get_longest_axis_size() < 0.2:
					bad.append("frame part in a wheel hub: %s %s" % [item.info.sku, item.node.name])
	# Every price must belong to a part on the bike, or it would never be seen.
	var numbers := {}
	for item in model.items:
		numbers[item.info.sku] = true
	var strays: Array = model.prices.keys().filter(func(sku): return not numbers.has(sku))
	if not strays.is_empty():
		bad.append("%d prices for unknown part numbers, e.g. %s" % [strays.size(), strays.slice(0, 3)])
	print("part numbers with a price %d of %d" % [model.prices.size() - strays.size(), numbers.size() - int(numbers.has(""))])
	print("parts %d, moving %d, travel %s, shock stroke %.3f m" % [model.items.size(), moving.size(), kinds, stroke])
	print("CHECK FAILED: %s" % [bad] if bad else "parts checks passed")
	quit(1 if bad else 0)
