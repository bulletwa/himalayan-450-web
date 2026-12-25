extends RefCounted
# Steering help for thumbs: the bike holds a line along the road, and an arrow moves that line across it.
# The road runs straight towards -z with its middle at x = 0. What comes out is a lean, as the keys give.

const REACH := 2.8  # m either side of the middle that the line may be put
const ACROSS := 3.0  # m/s the line moves under an arrow
const MOST := deg_to_rad(22.0)
const FREE := deg_to_rad(28.0)  # lean under an arrow at walking pace

var line := 0.0  # m, right of the road's middle


func reset() -> void:
	line = 0.0


# `pose` is the frame's, `speed` in km/h, `arrows` -1 (left) to 1. Returns radians, positive to the right.
func lean(pose: Transform3D, speed: float, arrows: float, delta: float) -> float:
	var x := pose.origin.x
	var forward := -pose.basis.z
	var heading := atan2(forward.x, -forward.z)  # 0 up the road, positive to the right
	var v := maxf(speed / 3.6, 0.0)
	if arrows != 0.0:
		# never far ahead of the bike, or it goes on crossing after the arrow is let go
		line = clampf(clampf(line + arrows * ACROSS * delta, x - 1.6, x + 1.6), -REACH, REACH)
	# Slow, an arrow turns the bike itself, as a handlebar would; fast, it moves the line across the road.
	var held := absf(arrows)
	var free := held * (1.0 - smoothstep(45.0, 65.0, speed))
	if free > 0.0:  # where the turn is taking the bike is where it will ride on once let go
		line = lerpf(line, clampf(x + v * sin(heading) * 1.5, -REACH, REACH), free)
	# Aim at the line far up the road, and the faster the gentler: the bike answers a lean late, and asking
	# briskly at speed made it weave. Only while an arrow is held is it brisker, to be felt under the thumb.
	var ahead := maxf(9.0, v * (2.5 - held))  # m
	var turn := wrapf(atan2(line - x, ahead) - heading, -PI, PI) * minf(2.0 - held, (10.0 + 30.0 * held) / maxf(v, 1.0))  # rad/s wanted
	var held_line := clampf(atan(v * turn / 9.81), -MOST, MOST) * smoothstep(0.6, 2.0, v)
	# less lean the faster: the road-holding does not come into it until well above town speed, or it would
	# push against the arrow halfway through a turn
	return lerpf(held_line, arrows * FREE * lerpf(1.0, 0.35, smoothstep(15.0, 50.0, speed)), free)
