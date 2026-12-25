extends Control
# The Himalayan 450's round screen, drawn as the maker's analogue theme shows it (owner's manual pages
# 55 to 62, and photographs of the dark face) and laid on the bike's own instrument.

const SIZE := 600
const R := SIZE / 2.0
const RADIUS := 0.056  # m, the screen
# Where the screen is on the model, in design axes, and the way it faces.
const AT := Vector3(0.0, 1.1832, -1.2566)
const NORMAL := Vector3(0.0, 0.359, 0.933)
const FACE := Color(0.025, 0.035, 0.06)
const WHITE := Color(0.92, 0.94, 0.96)
const GREY := Color(0.45, 0.5, 0.58)
const GOLD := Color(0.62, 0.56, 0.4)
const GREEN := Color(0.2, 0.85, 0.35)
const AMBER := Color(1.0, 0.65, 0.1)
const TANK := 17.0  # litres
const AIR := 18  # deg C, the simulation has no weather

var _data := {}
var _checked := false  # the anti-lock lamp goes out once the bike has passed 5 km/h
var _time := 0.0
var _screen: MeshInstance3D  # the glass on the model
var _view: SubViewport


# The screen as a flat picture, for the corner of the window as well as for the bike. `parent` keeps it.
func picture(parent: Node) -> Texture2D:
	if _view == null:
		_view = SubViewport.new()
		_view.size = Vector2i(SIZE, SIZE)
		_view.transparent_bg = true
		_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_view.msaa_2d = Viewport.MSAA_4X
		parent.add_child(_view)
		size = Vector2(SIZE, SIZE)
		_view.add_child(self)
	return _view.get_texture()


# Puts the screen on the model; false if the model has no instrument.
func build(items: Array[Dictionary]) -> bool:
	var home: MeshInstance3D = null
	var item: Dictionary
	for entry in items:
		if entry.info.get("node", "") == "m2284":
			item = entry
			home = entry.node
	if home == null:
		return false
	picture(home)

	var glass := StandardMaterial3D.new()
	glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	glass.albedo_texture = _view.get_texture()
	glass.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * RADIUS * 2.0
	var screen := MeshInstance3D.new()
	screen.mesh = quad
	screen.material_override = glass
	var z := NORMAL.normalized()
	var x := Vector3.UP.cross(z).normalized()
	var at := Transform3D(Basis(x, z.cross(x), z), AT + z * 0.006)
	screen.transform = (item.home as Transform3D).affine_inverse() * at
	home.add_child(screen)
	_screen = screen
	return true


# Carries the screen over to the other bike's instrument.
func move_to(items: Array[Dictionary]) -> void:
	for entry in items:
		if entry.info.get("node", "") == "m2284" and _screen != null and _screen.get_parent() != entry.node:
			_screen.reparent(entry.node, false)


# The model's glass is drawn at the 3D picture's size, where the small lettering breaks up. `face` draws the
# same picture straight on the window, over the glass. Nothing on the bike comes between it and the rider.
func sharpen(face: Polygon2D) -> void:
	face.texture = (get_viewport() as SubViewport).get_texture()
	face.uv = PackedVector2Array([Vector2.ZERO, Vector2(SIZE, 0), Vector2(SIZE, SIZE), Vector2(0, SIZE)])
	face.visible = false


func lay(face: Polygon2D, camera: Camera3D, on: bool) -> void:
	face.visible = on and _screen != null and _screen.is_visible_in_tree() and not camera.is_position_behind(_screen.global_position) \
			and _screen.global_basis.z.dot(camera.global_position - _screen.global_position) > 0.0  # not on its back
	if not face.visible:
		return
	var corners := PackedVector2Array()
	for corner: Vector2 in [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		corners.append(camera.unproject_position(_screen.global_transform * Vector3(corner.x * RADIUS, corner.y * RADIUS, 0.0)))
	face.polygon = corners


func push(data: Dictionary) -> void:
	if data.time < _time:  # restarted
		_checked = false
	_time = data.time
	_checked = _checked or data.speed > 5.0
	_data = data
	queue_redraw()


func _draw() -> void:
	var c := Vector2(R, R)
	draw_circle(c, R, FACE)
	if _data.is_empty():
		return
	_revs(c)
	# clock and air temperature
	var now := Time.get_time_dict_from_system()
	_write(Vector2(398, 182), "%02d:%02d | %d°" % [now.hour, now.minute, AIR], 38)
	_write(Vector2(218, 192), "ECO" if _data.eco else "PERF", 24, GREEN if _data.eco else GREY)

	var pill := StyleBoxFlat.new()
	pill.draw_center = false
	pill.set_border_width_all(5)
	pill.set_corner_radius_all(70)
	pill.border_color = GOLD
	draw_style_box(pill, Rect2(132, 220, 420, 140))
	var gear: int = _data.gear
	_write(Vector2(197, 326), str(gear) if gear > 0 else "N", 100, WHITE if gear > 0 else GREEN)
	if gear >= 1 and gear < 6 and _data.rpm > 7000.0:  # time to change up
		draw_colored_polygon(PackedVector2Array([Vector2(267, 270), Vector2(247, 300), Vector2(287, 300)]), AMBER)
	_write(Vector2(385, 332), "%.0f" % maxf(_data.speed, 0.0), 120)
	_write(Vector2(500, 326), "km/h", 30)

	_fuel(Vector2(178, 420))
	_write(Vector2(420, 405), "TRIP", 24, GREY)
	_write(Vector2(420, 445), "%.1f km" % (_data.distance / 1000.0), 38)
	if not _checked:
		_lamp(Vector2(245, 405), "ABS", AMBER)
	_write(Vector2(R, 556), "ROYAL ENFIELD", 34)


# The engine speed: a dial from 1000 rpm at the lower left to 9000 at the upper right.
func _revs(c: Vector2) -> void:
	var angle := func(k: float) -> float: return deg_to_rad(-232.0 + (k - 1.0) * 22.9)  # y runs down
	var revs := clampf(_data.rpm / 1000.0, 0.6, 9.0)
	draw_arc(c, R * 0.93, angle.call(0.6), angle.call(9.0), 90, Color(GREY, 0.35), 14.0, true)
	draw_arc(c, R * 0.93, angle.call(0.6), angle.call(revs), 90, WHITE, 14.0, true)
	for k in range(1, 10):
		var out := Vector2.from_angle(angle.call(float(k)))
		draw_line(c + out * R * 0.86, c + out * R * 0.97, FACE, 5.0, true)
		_write(c + out * R * 0.76 + Vector2(0, 15), str(k), 42)
	var out := Vector2.from_angle(angle.call(revs))
	draw_line(c + out * R * 0.66, c + out * R * 0.98, WHITE, 7.0, true)
	_write(Vector2(305, 122), "R.P.M x1000", 22, GREY)


# Four bars, the last one blinking when it is all that is left.
func _fuel(at: Vector2) -> void:
	var left := clampf(1.0 - _data.fuel / TANK, 0.0, 1.0)
	var bars := ceili(left * 4.0)
	for i in 4:
		var on := i < bars and (bars > 1 or int(_time * 2.0) % 2 == 0)
		draw_rect(Rect2(at + Vector2(i * 14 - 4, 14 - i * 6), Vector2(10, 14 + i * 6)), WHITE if on else Color(GREY, 0.3))
	_write(at + Vector2(20, 56), "FUEL", 20, GREY)


func _lamp(at: Vector2, text: String, colour: Color) -> void:
	draw_arc(at, 30.0, 0.0, TAU, 32, colour, 4.0, true)
	_write(at + Vector2(0, 8), text, 22, colour)


# `at` is the middle of the text's baseline.
func _write(at: Vector2, text: String, height: int, colour := WHITE) -> void:
	var font := get_theme_default_font()
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, height).x
	draw_string(font, at - Vector2(wide / 2.0, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, height, colour)
