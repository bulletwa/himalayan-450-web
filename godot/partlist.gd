extends PanelContainer
# The parts, by system, in a list that scrolls and searches. Choosing a row lights the part up.

signal chosen(items: Array)

var tree := Tree.new()
var search := LineEdit.new()
var rows: Array = []  # {group, sku, name, qty, price, items}
var _by_item := {}  # item's node: its row
var _lines := {}  # row index: TreeItem
var _quiet := false


func _init() -> void:
	var box := VBoxContainer.new()
	add_child(box)
	# or Godot hands the wheel on to the garage, which zooms while the list scrolls
	for control: Control in [self, box, search, tree]:
		control.mouse_force_pass_scroll_events = false
	search.placeholder_text = "search by name or part number"
	search.clear_button_enabled = true
	search.text_changed.connect(func(_text): _fill())
	search.text_submitted.connect(func(_text): _first())
	box.add_child(search)
	tree.columns = 3
	tree.hide_root = true
	tree.allow_search = false  # letters are the garage's shortcuts, not a type-ahead
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.column_titles_visible = true
	for column in [[0, "part", true, 0], [1, "qty", false, 44], [2, "price", false, 96]]:
		tree.set_column_title(column[0], column[1])
		tree.set_column_expand(column[0], column[2])
		tree.set_column_custom_minimum_width(column[0], column[3])
		tree.set_column_clip_content(column[0], true)
	tree.item_selected.connect(_selected)
	box.add_child(tree)


# One row per part number in each system. Unnumbered pieces of a system share a row.
func load_parts(items: Array, price: Callable) -> void:
	var found := {}
	var counted := {}  # the parts list's own quantity for each part number
	for item in items:
		var info: Dictionary = item.info
		if not info.has("node"):
			counted[info.sku] = counted.get(info.sku, 0) + 1
	for item in items:
		var info: Dictionary = item.info
		var key := "%s|%s" % [info.group, info.sku]
		if not found.has(key):
			found[key] = {"group": info.group, "sku": info.sku, "name": info.name if info.sku != "" else "unnumbered pieces",
					"items": [], "listed_name": false}
		var row: Dictionary = found[key]
		if not item.get("replaced", false) and not item.get("graphic", false):
			row["items"].append(item)
		if not info.has("node") and info.sku != "":
			row["name"] = info.name  # the parts list's name beats a mesh's
	var shaped := {}
	for row in found.values():
		if not row["items"].is_empty() and row.sku != "":
			shaped[row.sku] = true
	rows.clear()
	_by_item.clear()
	for row in found.values():
		# A part drawn elsewhere under another system does not need a second, empty row here.
		if row["items"].is_empty() and (row.sku == "" or shaped.has(row.sku)):
			continue
		row["qty"] = counted.get(row.sku, row["items"].size())
		row["price"] = price.call(row.sku)
		rows.append(row)
	rows.sort_custom(func(a, b): return [a.group, a["items"].is_empty(), a.name] < [b.group, b["items"].is_empty(), b.name])
	for i in rows.size():
		for item in rows[i]["items"]:
			_by_item[item.node] = i
	_fill()


func _fill() -> void:
	_quiet = true
	tree.clear()
	_lines.clear()
	var want := search.text.strip_edges().to_lower()
	var top := tree.create_item()
	var heads := {}
	for i in rows.size():
		var row: Dictionary = rows[i]
		if want != "" and not ("%s %s %s" % [row.name, row.sku, row.group]).to_lower().contains(want):
			continue
		if not heads.has(row.group):
			var head := tree.create_item(top)
			head.set_text(0, row.group)
			head.set_custom_color(0, Color(1.0, 0.8, 0.3))
			head.collapsed = want == ""
			for column in 3:
				head.set_selectable(column, false)
			heads[row.group] = head
		var line := tree.create_item(heads[row.group])
		line.set_text(0, row.name)
		line.set_tooltip_text(0, "%s\n%s" % [row.name, row.sku if row.sku != "" else "no part number"])
		line.set_text(1, str(row.qty))
		line.set_text(2, row.price)
		line.set_metadata(0, i)
		if row["items"].is_empty():
			line.set_custom_color(0, Color(0.55, 0.55, 0.55))
			line.set_text(2, row.price if row.price != "" else "no shape")
			line.set_tooltip_text(0, "%s\n%s\nno 3D shape of this part" % [row.name, row.sku])
		_lines[i] = line
	_quiet = false


func _first() -> void:
	tree.grab_focus()
	var keys := _lines.keys()
	if not keys.is_empty():
		_lines[keys[0]].select(0)


func _selected() -> void:
	if _quiet:
		return
	var line := tree.get_selected()
	if line != null:
		chosen.emit(rows[line.get_metadata(0)]["items"])


# Show the row of a part that was clicked on the bike, without choosing it again.
func reveal(item: Dictionary) -> void:
	_quiet = true
	tree.deselect_all()
	if not item.is_empty() and _by_item.has(item.node):
		if search.text != "" and not _lines.has(_by_item[item.node]):
			search.text = ""
			_fill()
			_quiet = true
		var line: TreeItem = _lines.get(_by_item[item.node])
		if line != null:
			line.get_parent().collapsed = false
			line.select(0)
			tree.scroll_to_item(line, true)
	_quiet = false
