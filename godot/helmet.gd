extends Node
# What the ride sounds like: the engine from the simulator and wind made here, either in the open
# (outside views) or inside the helmet (first person). Only differences between levels are meant to
# be right; no speaker plays the 108 dB a rider hears.
#
# Inside the helmet the wind follows Brown & Gordon, "Motorcycle Helmet Noise and Active Noise
# Reduction", Open Acoustics Journal 2011, fig. 3 (a half helmet on a Kawasaki EX500): most of it
# below 200 Hz. The paper has the engine 18 dB or more under it at speed, and a helmet muffles it; here
# the engine is left unfiltered and over the wind, because that is how the rider asked to hear it. The
# outside wind is a choice too.

const RATE := 22050.0
# speed km/h, dB in the 100 Hz third-octave band
const LOW_BAND := [[20.0, 72.0], [40.0, 93.0], [60.0, 98.0], [80.0, 104.0], [100.0, 106.0], [120.0, 108.0], [140.0, 110.0]]
const LOUDEST := -15.0  # RMS dB below full scale of the helmet wind at 120 km/h; peaks stay near -3
const OUTSIDE_QUIETER := 14.0
const HEADROOM := 6.0  # dB taken off both, or engine and wind together reach full scale and crackle
const BASS_CUT := 70.0  # Hz: below this small speakers only rattle and crackle
const CUSHION := 1100  # frames of silence ahead of the engine, so that a late frame leaves no gap
const FADE := 0.25  # seconds from one kind of hearing to the other

var inside := 0.0  # 0 outside, 1 in the helmet
var wind := Wind.new()
var _engine: AudioStreamGeneratorPlayback
var _air: AudioStreamGeneratorPlayback
var _engine_bus := 0
var _engine_room := 0  # frames free in the engine's buffer when it is empty


# Wind noise as a plain function of speed, so that it can be checked without a speaker.
class Wind:
	var random := RandomNumberGenerator.new()
	var state := [0.0, 0.0, 0.0, 0.0, 0.0]
	var gust := 0.0
	var scale := 0.0  # of the last block, to glide from

	# `frames` samples at this speed, `inside` from 0 (open air) to 1 (in the helmet).
	func block(speed: float, inside_amount: float, frames: int) -> PackedVector2Array:
		var out := PackedVector2Array()
		out.resize(frames)
		# The top of the noise climbs with speed; in the open there is far more of it.
		var quick := clampf((speed - 40.0) / 80.0, 0.0, 1.0)
		var corner := [lerpf(900.0, 250.0, inside_amount), lerpf(900.0, 250.0, inside_amount),
				lerpf(3000.0, lerpf(350.0, 1500.0, quick), inside_amount)]
		var k: Array = corner.map(func(hz: float) -> float: return 1.0 - exp(-TAU * hz / RATE))
		var target := 0.0
		var level := level_db(speed, inside_amount)
		if level > -90.0:
			target = db_to_linear(level) / sqrt(_power(k))
		var from := scale
		scale = target
		var slow := 1.0 - exp(-TAU * 3.0 / RATE)
		var a: float = state[0]
		var b: float = state[1]
		var c: float = state[2]
		var d: float = state[3]
		var e: float = state[4]
		var cut := 1.0 - exp(-TAU * BASS_CUT / RATE)
		for i in frames:
			a += k[0] * (random.randf_range(-1.0, 1.0) - a)
			b += k[1] * (a - b)
			c += k[2] * (b - c)
			d += cut * (c - d)  # two high passes: take the bass cut away twice
			e += cut * (c - d - e)
			gust += slow * (random.randf_range(-1.0, 1.0) - gust)  # buffeting
			var v := (c - d - e) * lerpf(from, target, float(i + 1) / frames) * clampf(1.0 + 7.0 * gust, 0.7, 1.3)
			v = clampf(v, -1.0, 1.0)
			out[i] = Vector2(v, v)
		state = [a, b, c, d, e]  # carried on, or every block starts with a click
		return out

	# Mean square of white noise from -1 to 1 after the five filters.
	func _power(k: Array) -> float:
		var a := 0.0
		var b := 0.0
		var c := 0.0
		var d := 0.0
		var e := 0.0
		var cut := 1.0 - exp(-TAU * BASS_CUT / RATE)
		var sum := 0.0
		for i in 2000:  # the response to one pulse has died away well before this
			a += k[0] * ((1.0 if i == 0 else 0.0) - a)
			b += k[1] * (a - b)
			c += k[2] * (b - c)
			d += cut * (c - d)
			e += cut * (c - d - e)
			sum += (c - d - e) * (c - d - e)
		return sum / 3.0

	# RMS dB below full scale; -100 is silence.
	static func level_db(speed: float, inside_amount: float) -> float:
		var v := absf(speed)
		if v < 5.0:
			return -100.0
		var band: float = LOW_BAND[0][1] - (LOW_BAND[0][0] - v) * 1.4
		for i in range(1, LOW_BAND.size()):
			if v >= LOW_BAND[i - 1][0]:
				band = lerpf(LOW_BAND[i - 1][1], LOW_BAND[i][1], minf((v - LOW_BAND[i - 1][0]) / (LOW_BAND[i][0] - LOW_BAND[i - 1][0]), 1.0))
		return LOUDEST + band - 108.0 - OUTSIDE_QUIETER * (1.0 - inside_amount)


# How much the helmet turns the engine down: only a little, so that it stays on top of the wind.
static func engine_gain_db(speed: float, inside_amount: float) -> float:
	return inside_amount * lerpf(-2.0, -4.0, smoothstep(10.0, 80.0, absf(speed)))


func _ready() -> void:
	_engine_bus = _bus("Engine")
	AudioServer.set_bus_volume_db(_bus("Wind"), -HEADROOM)
	_engine = _player("Engine")
	_engine_room = _engine.get_frames_available()
	_air = _player("Wind")


func _bus(title: String) -> int:
	var at := AudioServer.get_bus_index(title)
	if at < 0:
		at = AudioServer.bus_count
		AudioServer.add_bus(at)
		AudioServer.set_bus_name(at, title)
	return at


func _player(bus: String) -> AudioStreamGeneratorPlayback:
	var stream := AudioStreamGenerator.new()
	stream.mix_rate = RATE
	stream.buffer_length = 0.2 if OS.has_feature("web") else 0.12  # one thread also draws there
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.bus = bus
	# a browser's default plays ready-made samples only, and these sounds are made as they go
	player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	add_child(player)
	player.play()
	return player.get_stream_playback()


# Called each physics step while riding, with the engine's new samples and the road speed.
func push(samples: PackedVector2Array, speed: float, in_helmet: bool, delta: float) -> void:
	inside = move_toward(inside, 1.0 if in_helmet else 0.0, delta / FADE)
	AudioServer.set_bus_volume_db(_engine_bus, engine_gain_db(speed, inside) - HEADROOM)
	if _engine.get_frames_available() >= _engine_room:  # just started, or ran dry
		var silence := PackedVector2Array()
		silence.resize(CUSHION)
		_engine.push_buffer(silence)
	var room := _engine.get_frames_available()
	_engine.push_buffer(samples if samples.size() <= room else samples.slice(samples.size() - room))
	_air.push_buffer(wind.block(speed, inside, _air.get_frames_available()))
