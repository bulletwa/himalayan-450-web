extends RefCounted
# Where the eye is, riding or in the garage. Drag to look around, scroll or pinch to zoom,
# right-drag or Shift-drag to slide, Z to put the view back.

const PRESETS := ["chase", "side", "front", "handlebar"]
# yaw (0 is behind the bike), pitch, distance
const RIDING := {"chase": [0.3, 0.2, 3.6], "side": [1.5708, 0.02, 2.8], "front": [2.7, 0.12, 3.0], "handlebar": [0.0, -0.42, 0.0]}
const GARAGE := [1.35, 0.12, 4.0]

var preset := 3  # ride off seeing through the rider's eyes
var orbit := Vector2(GARAGE[0], GARAGE[1])  # yaw, pitch
var reach: float = GARAGE[2]
var pan := Vector3.ZERO  # how far the view has been slid off the bike
var heading := 0.0
var press_at := Vector2.ZERO
var garage := false
var centre_shift := 0.0  # part of the screen's width the garage view moves left, clear of the parts list


var _fingers := {}


func reset() -> void:
	var start: Array = GARAGE if garage else RIDING[PRESETS[preset]]
	orbit = Vector2(start[0], start[1])
	reach = start[2]
	pan = Vector3.ZERO


func enter(in_garage: bool) -> void:
	garage = in_garage
	reset()


func next_preset() -> void:
	preset = (preset + 1) % PRESETS.size()
	reset()


# Returns "pick" for a click that did not drag, "focus" for a double click.
func input(event: InputEvent, camera: Camera3D) -> String:
	# Two fingers pinch. A finger also arrives as a mouse, which must not turn the view while riding.
	if event is InputEventScreenTouch:
		if event.pressed:
			_fingers[event.index] = event.position
		else:
			_fingers.erase(event.index)
		return ""
	if event is InputEventScreenDrag:
		if garage and _fingers.size() == 2 and _fingers.has(event.index):
			var other: Vector2 = _fingers[_fingers.keys()[0] if _fingers.keys()[1] == event.index else _fingers.keys()[1]]
			var before: float = other.distance_to(_fingers[event.index])
			var now: float = other.distance_to(event.position)
			if now > 1.0:
				_zoom(before / now)
		_fingers[event.index] = event.position
		return ""
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION and (not garage or _fingers.size() > 1):
		press_at = Vector2(INF, INF)
		return ""
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(1.1)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.double_click:
				press_at = Vector2(INF, INF)  # its release is not a click
				return "focus"
			if event.pressed:
				press_at = event.position
			elif press_at.distance_to(event.position) < 6.0:
				return "pick"
	elif event is InputEventMouseMotion:
		var left: bool = event.button_mask & MOUSE_BUTTON_MASK_LEFT != 0
		if event.button_mask & MOUSE_BUTTON_MASK_RIGHT != 0 or event.button_mask & MOUSE_BUTTON_MASK_MIDDLE != 0 \
				or (left and event.shift_pressed):
			var scale := maxf(reach, 1.0) * 0.0013
			pan += (-camera.basis.x * event.relative.x + camera.basis.y * event.relative.y) * scale
		elif left:
			orbit.x -= event.relative.x * 0.008
			orbit.y = clampf(orbit.y + event.relative.y * 0.006, -1.45, 1.45)
	elif event is InputEventPanGesture:
		_zoom(1.0 + event.delta.y * 0.03)
	elif event is InputEventMagnifyGesture:
		_zoom(1.0 / event.factor)
	return ""


func _zoom(by: float) -> void:
	reach = clampf(reach * by, 0.35, 14.0)


func _away(yaw: float, pitch: float) -> Vector3:
	return Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))


func place_garage(camera: Camera3D, centre: Vector3, spread: float) -> void:
	camera.position = centre + pan + _away(orbit.x, orbit.y) * reach * spread
	camera.look_at(centre + pan)
	camera.h_offset = centre_shift * reach * spread * 0.9  # also shifts the ray of a click, so picking holds


# Riding, the view turns with the bike. `ground` gives the height under a point, to stay above it.
func place_ride(camera: Camera3D, frame: Transform3D, delta: float, snap: bool, ground: Callable, crashed := false, head := Vector3.ZERO, look := 0.0, stand := 0.0) -> void:
	camera.h_offset = 0.0
	var forward := -frame.basis.z
	var now := atan2(-forward.x, -forward.z)  # yaw of "behind the bike"
	heading = now if snap else lerp_angle(heading, now, 1.0 - exp(-delta * 6.0))
	var turn := orbit
	var far := reach
	if PRESETS[preset] == "handlebar":
		if not crashed:  # the rider's eyes, leaning and pitching with the bike; dragging looks around
			var basis := frame.basis.orthonormalized()
			# the eye goes with the head; standing, all the way forward with it, or the shoulders end up ahead of the eye
			var eye := frame * Vector3(0.0, 1.50, -0.54) + Vector3(head.x * 0.85, head.y * 0.85, head.z * lerpf(0.34, 1.0, stand)) + pan
			camera.position = eye
			camera.look_at(eye + basis * _away(orbit.x + PI - look * 0.25, orbit.y - 1.2 * maxf(head.y, 0.0)), basis.y)  # a little into the bend
			return
		# the rider is off the bike: watch from outside, still turned by dragging
		turn = Vector2(RIDING.chase[0] + orbit.x, RIDING.chase[1])
		far = RIDING.chase[2]
	if crashed:
		far = maxf(far, 4.4)  # far and high enough to take in the rider on the road as well as the bike
		turn.y = maxf(turn.y, 0.4)
	var ahead := Vector3(-sin(heading), 0.0, -cos(heading))
	var centre: Vector3 = frame.origin + ahead * 0.7 + Vector3.UP * 0.62 + pan
	var at := centre + _away(heading + turn.x, turn.y) * far
	at.y = maxf(at.y, ground.call(at.x, at.z) + 0.12)
	camera.position = at
	camera.look_at(centre)
