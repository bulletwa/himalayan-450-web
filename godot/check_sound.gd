extends SceneTree
# Checks the wind and helmet mix:  Godot --headless --path godot --script check_sound.gd

const Helmet := preload("res://helmet.gd")

var failed := false


func _expect(ok: bool, what: String) -> void:
	if not ok:
		failed = true
		printerr("FAILED: " + what)


func _db(power: float) -> float:
	return 10.0 * log(maxf(power, 1e-20)) / log(10.0)


# RMS dB, peak, and the share of the power below about 250 Hz.
func _measure(samples: PackedVector2Array) -> Array:
	var k := 1.0 - exp(-TAU * 250.0 / Helmet.RATE)
	var low := 0.0
	var all := 0.0
	var under := 0.0
	var peak := 0.0
	for s in samples:
		low += k * (s.x - low)
		under += low * low
		all += s.x * s.x
		peak = maxf(peak, absf(s.x))
	return [_db(all / samples.size()), peak, under / maxf(all, 1e-20)]


func _initialize() -> void:
	# the engine as the simulator makes it, hard on the throttle
	var sim := SimBike.new()
	var engine := {}
	for i in 1500:  # 25 s is enough to pass 120 km/h
		sim.advance(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0, true, true, 0.0)
		var speed: float = sim.telemetry().speed
		var samples := sim.audio()
		for at in [80.0, 120.0]:
			if absf(speed - at) < 4.0:
				engine.get_or_add(at, PackedVector2Array()).append_array(samples)
	sim.free()
	for inside in [1.0, 0.0]:
		var before := -200.0
		for speed in [40.0, 80.0, 120.0]:
			var wind := Helmet.Wind.new()
			wind.random.seed = 1
			wind.block(speed, inside, 2205)  # settle
			var got := _measure(wind.block(speed, inside, 66150))
			print("%s %3.0f km/h: %.1f dBFS, peak %.2f, %.0f%% low" % ["helmet" if inside else "open  ", speed, got[0], got[1], got[2] * 100.0])
			_expect(got[0] > before, "wind rises with speed")
			_expect(got[1] < 1.0, "wind does not clip")
			if inside:
				_expect(got[2] > 0.5, "helmet wind is mostly low")
				if engine.has(speed):
					var level: float = _measure(engine[speed])[0] + Helmet.engine_gain_db(speed, 1.0)
					print("       engine: %.1f dBFS, %.1f dB over the wind" % [level, level - got[0]])
					_expect(got[0] - level >= -8.0 and got[0] - level <= 0.0, "engine sits over the wind at %d" % speed)
				else:
					_expect(speed < 50.0, "engine measured at %d km/h" % speed)
			before = got[0]
	# made a frame at a time, as when riding, there must be no click where one block meets the next
	var riding := Helmet.Wind.new()
	riding.random.seed = 1
	var last := 0.0
	var seam := 0.0
	var within := 0.0
	for i in 600:
		var block := riding.block(100.0, 1.0, 368)
		if i > 10:
			seam += absf(block[0].x - last)
			for n in range(1, block.size()):
				within += absf(block[n].x - block[n - 1].x) / (block.size() - 1)
		last = block[block.size() - 1].x
	print("step between blocks %.1f times the step inside them" % (seam / within))
	_expect(seam < within * 2.0, "no click between blocks")
	_expect(Helmet.Wind.level_db(0.0, 1.0) < -90.0, "no wind at a stop")
	print("sound checks FAILED" if failed else "sound checks passed")
	quit(1 if failed else 0)
