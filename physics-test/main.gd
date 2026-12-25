extends Label
# The same ride on the Mac and in the browser: nine seconds at full throttle, then the state and the time taken.


func _ready() -> void:
	var sim = ClassDB.instantiate("SimBike")
	if sim == null:
		_say("FAILED: the physics did not load")
		return
	add_child(sim)
	var started := Time.get_ticks_usec()
	for i in 540:
		sim.advance(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0, true, true, 0.0)
	var taken := (Time.get_ticks_usec() - started) / 1000.0
	var t: Dictionary = sim.telemetry()
	var at: Vector3 = sim.transforms()[0].origin
	_say("speed %.6f km/h\nrpm %.6f\nat %.5f %.5f %.5f\n%.0f ms for 9 s of riding" % [t.speed, t.rpm, at.x, at.y, at.z, taken])


func _say(words: String) -> void:
	text = words
	print(words)
	if OS.has_feature("web"):
		JavaScriptBridge.eval("document.title = %s" % JSON.stringify(words.replace("\n", " | ")))
