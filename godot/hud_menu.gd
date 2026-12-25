extends Control
# The menu, the help card, the garage's button bar and the cards for a crash and a phone held upright.
# Every button sends the key that does the same job, so there is one set of actions.

signal act(key: int)

const PANEL := Color(0.05, 0.06, 0.08, 0.9)
const ACCENT := Color(1.0, 0.72, 0.25)
const KEYS := {
	"Ride": [["W", "throttle"], ["Space", "front brake"], ["S", "rear brake"], ["A  D", "lean"], ["R", "restart"], ["1-6", "rear preload"]],
	"Gears and aids": [["E", "shift up"], ["Q", "shift down"], ["N", "neutral"], ["F", "clutch"], ["C", "auto shift"], ["B", "rear ABS"], ["M", "ride mode"]],
	"View": [["V", "camera"], ["drag", "look around"], ["scroll", "zoom"], ["Z", "reset view"], ["H", "rider"], ["T", "telemetry"], ["G", "garage"], ["?", "this help"]],
}
const GARAGE_BAR := [["Ride", KEY_G], ["Parts list", KEY_L], ["Explode", KEY_X], ["Cutaway", KEY_K], ["Run engine", KEY_T],
	["Stress", KEY_F], ["< System", KEY_BRACKETLEFT], ["System >", KEY_BRACKETRIGHT], ["Loose parts", KEY_N], ["Reset view", KEY_Z]]

var touch := false
var has_garage := true

var _menu_button: Button
var _menu: PanelContainer
var _grid: GridContainer
var _help: PanelContainer
var _crash: PanelContainer
var _turn: ColorRect
var _bar: HFlowContainer
var _labels := {}  # key: the menu button whose words change
var _preload := 3


func _ready() -> void:
	theme = _theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_button = _button("Menu", func(): _open(_menu))
	add_child(_menu_button)
	_bar = HFlowContainer.new()
	_bar.alignment = FlowContainer.ALIGNMENT_CENTER
	for entry in GARAGE_BAR:
		_bar.add_child(_button(entry[0], act.emit.bind(entry[1])))
	_bar.visible = false
	add_child(_bar)
	# held by its bottom edge, so that it grows upwards as it wraps
	_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_bar.offset_left = 12
	_bar.offset_right = -12
	_bar.offset_top = -12
	_bar.offset_bottom = -12
	_menu = _card()
	_grid = GridContainer.new()
	for entry in [[KEY_J, "Steering assist"], [KEY_R, "Restart"], [KEY_V, "Camera"], [KEY_M, "Ride mode"], [KEY_B, "Rear ABS"], [KEY_C, "Auto shift"],
			[KEY_1, "Preload"], [KEY_T, "Telemetry"], [KEY_H, "Rider"], [KEY_SLASH, "Help"], [KEY_G, "Garage"]]:
		var key: int = entry[0]
		var button := _button(entry[1], _choose.bind(key))
		button.custom_minimum_size = Vector2(170, 46)
		_labels[key] = button
		_grid.add_child(button)
	var box := VBoxContainer.new()
	box.add_child(_grid)
	box.add_child(_button("Close", close))
	_menu.add_child(box)
	_crash = _card()
	var down := VBoxContainer.new()
	down.add_child(_heading("Crashed"))
	down.add_child(_button("Restart", act.emit.bind(KEY_R)))
	_crash.add_child(down)
	_turn = ColorRect.new()
	_turn.color = Color(0.05, 0.06, 0.08, 0.97)
	_turn.set_anchors_preset(Control.PRESET_FULL_RECT)
	var words := Label.new()
	words.text = "Turn your phone sideways to ride"
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.autowrap_mode = TextServer.AUTOWRAP_WORD
	words.set_anchors_preset(Control.PRESET_FULL_RECT)
	words.add_theme_font_size_override("font_size", 22)
	_turn.add_child(words)
	_turn.visible = false
	add_child(_turn)
	resized.connect(_layout)
	_layout()


func _theme() -> Theme:
	var made := Theme.new()
	made.default_font_size = 16
	for state in [["normal", Color(0.05, 0.06, 0.08, 0.72)], ["hover", Color(0.18, 0.2, 0.25, 0.92)], ["pressed", ACCENT]]:
		var box := StyleBoxFlat.new()
		box.bg_color = state[1]
		box.set_corner_radius_all(10)
		box.set_border_width_all(1)
		box.border_color = Color(1, 1, 1, 0.25)
		box.content_margin_left = 16
		box.content_margin_right = 16
		box.content_margin_top = 10
		box.content_margin_bottom = 10
		made.set_stylebox(state[0], "Button", box)
	made.set_color("font_pressed_color", "Button", Color.BLACK)
	var card := StyleBoxFlat.new()
	card.bg_color = PANEL
	card.set_corner_radius_all(16)
	card.set_content_margin_all(18)
	made.set_stylebox("panel", "PanelContainer", card)
	made.set_constant("h_separation", "GridContainer", 8)
	made.set_constant("v_separation", "GridContainer", 8)
	made.set_constant("separation", "VBoxContainer", 10)
	return made


func _button(text: String, pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE  # or Space, the front brake, would press it again
	button.pressed.connect(pressed)
	return button


func _heading(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_color", ACCENT)
	return label


func _card() -> PanelContainer:
	var card := PanelContainer.new()
	card.visible = false
	add_child(card)
	return card


func _build_help() -> void:
	if _help != null:
		remove_child(_help)
		_help.queue_free()
	_help = _card()
	var box := VBoxContainer.new()
	if touch:
		box.add_child(_heading("How to ride"))
		var text := Label.new()
		text.text = "The bike holds the road by itself.\nLeft thumb: the arrows move it across.\nRight thumb: hold GAS or BRAKE.\nGears change by themselves.\nTo ride off the road, turn steering assist off in the menu."
		box.add_child(text)
	else:
		var columns := HBoxContainer.new()
		columns.add_theme_constant_override("separation", 28)
		for group in KEYS:
			var column := VBoxContainer.new()
			column.add_child(_heading(group))
			var grid := GridContainer.new()
			grid.columns = 2
			for entry in KEYS[group]:
				var cap := Button.new()
				cap.text = entry[0]
				cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cap.focus_mode = Control.FOCUS_NONE
				cap.custom_minimum_size = Vector2(66, 0)
				var does := Label.new()
				does.text = entry[1]
				grid.add_child(cap)
				grid.add_child(does)
			column.add_child(grid)
			columns.add_child(column)
		box.add_child(columns)
	box.add_child(_button("Got it" if touch else "Got it  (Esc)", close))
	_help.add_child(box)


func _open(card: PanelContainer) -> void:
	var was := card.visible
	close()
	card.visible = not was
	_layout()


func help() -> void:
	_build_help()
	_open(_help)


func is_open() -> bool:
	return _menu.visible or (_help != null and _help.visible)


func helping() -> bool:
	return _help != null and _help.visible


func close() -> void:
	_menu.visible = false
	if _help != null:
		_help.visible = false


func _choose(key: int) -> void:
	if key == KEY_1:
		act.emit(KEY_1 + _preload % 6)
		return
	if key in [KEY_J, KEY_R, KEY_SLASH, KEY_G, KEY_T, KEY_H]:
		close()
	act.emit(key)


# What main.gd knows, shown on the menu and deciding which pieces are up.
func show_state(state: Dictionary) -> void:
	_preload = state.preload
	_grid.columns = 3 if touch else 2  # short and wide on a phone, so that buttons keep their size
	_labels[KEY_J].visible = touch
	_labels[KEY_J].text = "Steering assist: %s" % ("on" if state.assist else "off")
	if touch and _menu_button.custom_minimum_size.y < 48.0:
		_menu_button.custom_minimum_size = Vector2(76, 48)
		_layout()
	_labels[KEY_B].text = "Rear ABS: %s" % ("on" if state.abs else "off")
	_labels[KEY_C].text = "Auto shift: %s" % ("on" if state.auto else "off")
	_labels[KEY_M].text = "Mode: %s" % ("Eco" if state.eco else "Performance")
	_labels[KEY_1].text = "Preload: %d" % state.preload
	_labels[KEY_T].text = "Telemetry: %s" % ("on" if state.telemetry else "off")
	_labels[KEY_G].visible = has_garage
	_bar.visible = state.garage
	_bar.offset_right = -12.0 - state.beside  # clear of the parts list
	_menu_button.visible = not state.garage
	_turn.visible = state.upright
	if _turn.visible:
		move_child(_turn, -1)
	var fallen: bool = state.crashed and not state.garage and not is_open()  # or it covers the menu
	if fallen != _crash.visible:
		_crash.visible = fallen
		_layout()


func _layout() -> void:
	_menu_button.reset_size()
	_menu_button.position = Vector2(size.x - _menu_button.size.x - 16, 14)
	for card: PanelContainer in [_menu, _help, _crash]:
		if card == null or not card.visible:
			continue
		card.reset_size()
		var fit := minf(1.0, minf((size.x - 24) / card.size.x, (size.y - 24) / card.size.y))
		card.scale = Vector2.ONE * fit
		card.position = (size - card.size * fit) / 2.0
