extends Node3D
# The open-air scene: a high valley road, for looks only. The ground the bike feels is the
# simulator's height field; this draws it and dresses the land beside it.

const ROAD_HALF := 4.0
const PATCH := Rect2(-24.0, -160.0, 48.0, 170.0)  # x, z: where the height field has features
const FROM := 120.0  # scenery starts this far behind the start
const TO := -2400.0  # and ends this far ahead
const CHUNK := 120.0
const SUN := Vector3(0.369, 0.766, 0.527)  # towards the outdoor key light

# The same value noise and its five-octave sum, looked up in tiling textures: many times cheaper than
# working them out for every pixel, and mipmapped, so fine grain fades instead of sparkling.
const LOOKUP := """
uniform sampler2D value_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fbm_map : filter_linear_mipmap_anisotropic, repeat_enable;
float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}
"""
const CELLS := 128.0  # noise cells across each texture

# Blue high-altitude sky, drifting cloud and three ranges, the farthest under snow.
const SKY := """
shader_type sky;
uniform vec3 sun_dir;
%s
float noise(vec2 p) {
	return textureLod(value_map, p / 128.0, 0.0).r;
}
float fbm(vec2 p) {
	return textureLod(fbm_map, p / 128.0, 0.0).r;
}
// Mottling on a mountainside, from two sides so that it never stretches into streaks.
float face_noise(vec2 around, float y, float scale) {
	vec2 w = around * around;
	return fbm(vec2(around.x, y * 1.7) * scale) * w.y + fbm(vec2(around.y + 2.3, y * 1.7) * scale) * w.x;
}
// Height of a skyline at this compass direction, seamless all the way round.
float ridge(vec2 around, float scale, float seed) {
	float sum = 0.0;
	float amp = 0.55;
	vec2 p = around * scale + seed;
	for (int i = 0; i < 6; i++) {
		sum += amp * (1.0 - abs(noise(p) * 2.0 - 1.0));
		p = p * 2.1 + 7.3;
		amp *= 0.5;
	}
	return sum;
}
void sky() {
	vec3 d = EYEDIR;
	vec2 around = normalize(d.xz + vec2(1e-5));
	float y = d.y;
	vec3 haze = vec3(0.66, 0.74, 0.84);
	vec3 c = mix(haze, vec3(0.10, 0.27, 0.62), pow(clamp(y, 0.0, 1.0), 0.55));
	if (y > 0.0) {
		vec2 p = d.xz / (y + 0.12) * 1.4;
		float cloud = smoothstep(0.50, 0.78, fbm(p + fbm(p * 2.0) * 0.8));
		c = mix(c, vec3(0.97, 0.97, 0.98), cloud * 0.85 * smoothstep(0.03, 0.2, y));
	}
	float s = max(dot(d, sun_dir), 0.0);
	c += vec3(1.0, 0.9, 0.72) * (pow(s, 1500.0) * 8.0 + pow(s, 12.0) * 0.12);
	// ranges, far to near
	float h = 0.015 + 0.27 * pow(ridge(around, 2.6, 3.0), 2.0);
	if (y < h) {
		float line = 0.085 + 0.05 * (face_noise(around, y, 24.0) - 0.5) * 2.0;
		float snow = smoothstep(line - 0.008, line + 0.008, y + 0.035 * (face_noise(around, y, 40.0) - 0.5));
		float shade = smoothstep(0.35, 0.65, face_noise(around, y, 22.0));  // of the rock
		// spurs fanning down from the summits, lit on their crests, bare rock in the gullies between
		float spur = ridge(around + vec2(y, -y) * 0.35, 11.0, 17.0);
		snow *= mix(0.3, 1.0, smoothstep(0.42, 0.62, spur));
		vec3 rock = mix(vec3(0.27, 0.32, 0.43), vec3(0.37, 0.41, 0.50), shade);
		vec3 white = mix(vec3(0.66, 0.73, 0.87), vec3(0.98, 0.97, 0.96), smoothstep(0.55, 0.78, spur));
		c = mix(mix(rock, white, snow), haze, 0.22 + 0.5 * smoothstep(0.07, 0.0, y));
	}
	h = 0.008 + 0.13 * pow(ridge(around, 3.4, 41.0), 2.0);
	if (y < h) {
		vec3 earth = mix(vec3(0.27, 0.23, 0.22), vec3(0.43, 0.36, 0.29), face_noise(around, y, 30.0));
		c = mix(earth, haze, 0.3 + 0.45 * smoothstep(0.04, 0.0, y));
	}
	h = 0.002 + 0.06 * pow(ridge(around, 5.5, 87.0), 2.0);
	if (y < h) {
		vec3 earth = mix(vec3(0.30, 0.24, 0.17), vec3(0.45, 0.37, 0.25), face_noise(around, y, 60.0));
		c = mix(earth, haze, 0.18 + 0.5 * smoothstep(0.02, 0.0, y));
	}
	if (y < 0.0) {
		c = mix(haze, vec3(0.30, 0.25, 0.18), smoothstep(0.0, 0.25, -y));
	}
	COLOR = c;
}
"""

# Tarmac with its paint, gravel shoulders, dry earth, and the proving features picked out.
# Grain fades out where it would be finer than a pixel.
const GROUND := """
shader_type spatial;
uniform bool outside_only;
uniform vec4 patch_rect;
uniform sampler2D grain_map : filter_linear_mipmap_anisotropic, repeat_enable;  // slope x, z, tone
varying vec3 world;
varying vec3 slope;
%s
void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	slope = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}
float noise(vec2 p) {
	return texture(value_map, p / 128.0).r;
}
float fbm(vec2 p) {
	return texture(fbm_map, p / 128.0).r;
}
float band(float v, float half_width, float soft) {
	return 1.0 - smoothstep(half_width - soft, half_width + soft, abs(v));
}
void fragment() {
	vec2 p = world.xz;
	if (outside_only && p.x > patch_rect.x && p.x < patch_rect.z && p.y > patch_rect.y && p.y < patch_rect.w) {
		discard;
	}
	float px = max(length(fwidth(p)), 0.001);
	float ahead = -p.y;
	// chippings at two sizes, the second turned so that the tile does not repeat visibly
	vec3 near = texture(grain_map, p / 1.3).rgb;
	vec3 wide = texture(grain_map, mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / 4.7).rgb;
	float fine = near.b - 0.5;
	float grit = wide.b - 0.5;
	float broad = fbm(p * 0.07);
	float mid = fbm(p * 0.9);

	vec3 earth = mix(vec3(0.34, 0.26, 0.16), vec3(0.50, 0.41, 0.27), smoothstep(0.3, 0.7, broad));
	earth = mix(earth, vec3(0.27, 0.28, 0.15), smoothstep(0.52, 0.70, fbm(p * 0.16 + 19.0)) * 0.8);
	earth *= 0.8 + 0.4 * mid;
	earth += grit * 0.22 + fine * 0.14;
	vec3 colour = earth;
	float rough = 0.96;

	float edge = abs(p.x) + (noise(p * 1.7) - 0.5) * 0.35;
	vec3 gravel = vec3(0.43, 0.39, 0.32) + grit * 0.22 + fine * 0.14;
	colour = mix(colour, gravel, 1.0 - smoothstep(ROAD + 0.8, ROAD + 1.3, edge));

	float road = 1.0 - smoothstep(ROAD - px, ROAD + px, edge);
	vec3 tar = vec3(0.215, 0.215, 0.225) * (0.82 + 0.36 * fbm(p * vec2(0.9, 0.12)));
	tar += fine * 0.05 + grit * 0.025;
	tar *= 1.0 - 0.14 * (band(abs(p.x - 0.1) - 0.65, 0.3, 0.3));  // wheel tracks, darker and smoother
	float crack = band(fbm(p * 0.55 + 4.0) - 0.5, 0.0008, 0.0008) * smoothstep(0.5, 0.65, fbm(p * 0.09));
	tar *= 1.0 - 0.12 * crack;
	float worn = 0.62 + 0.38 * smoothstep(0.25, 0.55, noise(p * 6.0));
	float edge_line = band(abs(p.x) - 3.6, 0.07, px);
	float dash = step(mod(ahead, 6.0), 2.6) * step(2.0, abs(ahead - 68.0) - 8.0);
	float centre_line = band(p.x + 1.8, 0.06, px) * dash;
	tar = mix(tar, vec3(0.78, 0.77, 0.73), edge_line * worn);
	tar = mix(tar, vec3(0.83, 0.62, 0.12), centre_line * worn);
	for (int i = 0; i < 3; i++) {
		float bump = band(ahead - 60.0 - 8.0 * float(i), 0.3, px) * band(p.x, 3.0, px);
		float stripe = step(0.5, fract(p.x * 1.6));
		tar = mix(tar, mix(vec3(0.07), vec3(0.85, 0.66, 0.10), stripe), bump * worn);
	}
	colour = mix(colour, tar, road);
	rough = mix(rough, 0.78 - 0.1 * band(abs(p.x - 0.1) - 0.65, 0.3, 0.3), road);

	float rocky = band(p.x + 10.0, 4.0, 0.25) * band(ahead - 80.0, 60.0, 0.4);
	vec3 stones = vec3(0.33, 0.29, 0.24) * (0.6 + 0.9 * noise(p * 4.0)) + grit * 0.3;
	colour = mix(colour, stones, rocky);
	float ramp = band(p.x - 10.0, 2.0, px) * band(ahead - 43.0, 3.0, px);
	vec3 boards = vec3(0.35, 0.22, 0.12) * (0.75 + 0.5 * hash(vec2(floor(ahead * 4.0), 3.0))) + grit * 0.12;
	colour = mix(colour, boards, ramp);

	// how strongly the surface catches the light: stones more than earth, earth more than tarmac
	float bumps = mix(mix(0.5, 0.8, 1.0 - smoothstep(ROAD + 0.8, ROAD + 1.3, edge)), 0.25, road);
	bumps = mix(bumps, 1.0, rocky);
	vec2 tilt = (near.rg - 0.5) * bumps + (wide.rg - 0.5) * bumps * 0.6;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(slope) + vec3(tilt.x, 0.0, tilt.y), 0.0)).xyz);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ALBEDO = clamp(colour, 0.0, 1.0);  // the browser's renderer already comes out this much darker
#else
	ALBEDO = pow(clamp(colour, 0.0, 1.0), vec3(1.7));
#endif
	ROUGHNESS = clamp(rough - fine * 0.35 * road, 0.0, 1.0);
	SPECULAR = 0.25;
}
"""

var environment: Environment
var _random := RandomNumberGenerator.new()


static var _maps := {}


static func _noise(octaves: int, type: FastNoiseLite.NoiseType, per_pixel: float, size: int) -> Image:
	var noise := FastNoiseLite.new()
	noise.seed = 450
	noise.noise_type = type
	noise.frequency = per_pixel
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM if octaves > 1 else FastNoiseLite.FRACTAL_NONE
	noise.fractal_octaves = octaves
	return noise.get_seamless_image(size, size, false, false, 0.1, false)


static func _texture(image: Image) -> ImageTexture:
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


# "value" and "fbm" for the shaders; "grain", broken stone with its slopes in red and green and its tone in
# blue; "mottle" and "lumps", a faint blotching and a normal map for everything painted one colour.
static func maps() -> Dictionary:
	if not _maps.is_empty():
		return _maps
	var size := 1024
	_maps["value"] = _texture(_noise(1, FastNoiseLite.TYPE_VALUE, CELLS / size, size))
	_maps["fbm"] = _texture(_noise(5, FastNoiseLite.TYPE_VALUE, CELLS / size, size))
	size = 512
	var stones := _noise(1, FastNoiseLite.TYPE_CELLULAR, 90.0 / size, size)
	var dust := _noise(3, FastNoiseLite.TYPE_VALUE, 160.0 / size, size)
	var tone := stones.get_data()
	var fine := dust.get_data()
	var height := PackedFloat32Array()
	height.resize(size * size)
	for i in size * size:
		height[i] = tone[i] / 255.0 * 0.6 + fine[i] / 255.0 * 0.4
	var level := 0.0  # the tone has to average nothing, or the grain darkens the whole ground
	for h in height:
		level += h
	level /= height.size()
	var grain := PackedByteArray()
	grain.resize(size * size * 3)
	for y in size:
		for x in size:
			var i := y * size + x
			var dx := height[y * size + (x + 1) % size] - height[y * size + (x + size - 1) % size]
			var dz := height[(y + 1) % size * size + x] - height[(y + size - 1) % size * size + x]
			grain[i * 3] = clampi(int(128.0 - dx * 420.0), 0, 255)
			grain[i * 3 + 1] = clampi(int(128.0 - dz * 420.0), 0, 255)
			grain[i * 3 + 2] = clampi(int((height[i] - level) * 460.0 + 128.0), 0, 255)
	_maps["grain"] = _texture(Image.create_from_data(size, size, false, Image.FORMAT_RGB8, grain))
	size = 256
	var blotch := _noise(4, FastNoiseLite.TYPE_VALUE, 6.0 / size, size)
	var levels := blotch.get_data()
	for i in levels.size():
		levels[i] = clampi(int(218.0 + (levels[i] - 128) * 0.9), 0, 255)
	_maps["mottle"] = _texture(Image.create_from_data(size, size, false, Image.FORMAT_L8, levels))
	var lumps := _noise(3, FastNoiseLite.TYPE_VALUE, 14.0 / size, size)
	lumps.bump_map_to_normal_map(5.0)
	_maps["lumps"] = _texture(lumps)
	return _maps


static func sky_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = SKY % LOOKUP
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("value_map", maps().value)
	material.set_shader_parameter("fbm_map", maps().fbm)
	material.set_shader_parameter("sun_dir", SUN.normalized())
	return material


# Light and air that go with the sky.
static func dress_environment(env: Environment) -> void:
	env.tonemap_exposure = 1.0
	env.ambient_light_energy = 0.9
	env.fog_enabled = true
	env.fog_light_color = Color(0.66, 0.74, 0.84)
	env.fog_density = 0.0007
	env.fog_sky_affect = 0.0
	env.fog_sun_scatter = 0.12
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.15
	env.adjustment_contrast = 1.12


func build(ground: Callable) -> void:
	_random.seed = 450  # the same valley every time
	_build_ground(ground)
	_build_scatter(ground)
	_build_markers()
	_build_flags()


func _ground_material(outside_only: bool) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = (GROUND % LOOKUP).replace("ROAD", "%.1f" % ROAD_HALF)
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("value_map", maps().value)
	material.set_shader_parameter("fbm_map", maps().fbm)
	material.set_shader_parameter("grain_map", maps().grain)
	material.set_shader_parameter("outside_only", outside_only)
	material.set_shader_parameter("patch_rect", Vector4(PATCH.position.x, PATCH.position.y, PATCH.end.x, PATCH.end.y))
	return material


func _place(mesh: Mesh, material: Material, at := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = at
	add_child(node)
	return node


func _build_ground(ground: Callable) -> void:
	var step := 0.2
	var nx := int(PATCH.size.x / step)
	var nz := int(PATCH.size.y / step)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in nz + 1:
		for i in nx + 1:
			var x := PATCH.position.x + i * step
			var z := PATCH.position.y + j * step
			st.add_vertex(Vector3(x, ground.call(x, z), z))
	for j in nz:
		for i in nx:
			var a := j * (nx + 1) + i
			for k in [a, a + 1, a + nx + 1, a + 1, a + nx + 2, a + nx + 1]:
				st.add_index(k)
	st.generate_normals()
	_place(st.commit(), _ground_material(false))
	var far := PlaneMesh.new()
	far.size = Vector2(8000, 8000)
	_place(far, _ground_material(true))


# Is this spot clear of the road and the proving features?
func _open(x: float, z: float, margin: float) -> bool:
	if absf(x) < ROAD_HALF + margin:
		return false
	if x > -14.5 - margin and x < -5.5 + margin and z > -141.0 and z < -19.0:
		return false
	return not (x > 7.0 and x < 13.0 and z > -50.0 and z < -36.0)


func _matte(colour: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.roughness = 0.95
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.albedo_texture = maps().mottle
	m.normal_enabled = true
	m.normal_texture = maps().lumps
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.9
	return m


# Thin enough for the sun behind to come through: grass and cloth.
func _thin(m: StandardMaterial3D, through: Color) -> StandardMaterial3D:
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.backlight_enabled = true
	m.backlight = through
	return m


# Grass tufts, stones, boulders and deodars, in chunks so that only those near the camera are drawn.
func _build_scatter(ground: Callable) -> void:
	var grass := _thin(_matte(Color(1, 1, 1)), Color(0.35, 0.3, 0.12))
	grass.albedo_texture = null  # blades are too small for blotches
	grass.normal_enabled = false
	var kinds := [
		# mesh, material, count per chunk, nearest to the road, farthest, smallest, largest, seen up to, sunk
		[_tuft(), grass, 900, 1.4, 38.0, 0.5, 1.4, 90.0, 0.0],
		[_rock(1), _matte(Color(0.40, 0.36, 0.31)), 220, 0.8, 30.0, 0.04, 0.16, 90.0, 0.02],
		[_rock(2), _matte(Color(0.37, 0.33, 0.29)), 22, 11.0, 90.0, 0.3, 1.8, 600.0, 0.15],
		[_deodar(), _matte(Color(1, 1, 1)), 7, 22.0, 150.0, 0.7, 1.5, 900.0, 0.0],
	]
	var z := FROM
	while z > TO:
		for kind in kinds:
			var many := MultiMesh.new()
			many.transform_format = MultiMesh.TRANSFORM_3D
			many.mesh = kind[0]
			var spots: Array[Transform3D] = []
			for i in int(kind[2]):
				var side := -1.0 if _random.randf() < 0.5 else 1.0
				var near: float = ROAD_HALF + kind[3]
				var x: float = side * lerpf(near, kind[4], _random.randf())
				var at_z := z - _random.randf() * CHUNK
				if not _open(x, at_z, 0.5):
					continue
				var size := _random.randf_range(kind[5], kind[6])
				var basis := Basis(Vector3.UP, _random.randf() * TAU).scaled(Vector3.ONE * size)
				# relative to the chunk, so that the distance test is made from the chunk's own middle
				spots.append(Transform3D(basis, Vector3(x, ground.call(x, at_z) - kind[8] * size, at_z - (z - CHUNK / 2.0))))
			many.instance_count = spots.size()
			for i in spots.size():
				many.set_instance_transform(i, spots[i])
			var node := MultiMeshInstance3D.new()
			node.multimesh = many
			node.material_override = kind[1]
			node.position.z = z - CHUNK / 2.0
			node.visibility_range_end = kind[7] + CHUNK / 2.0
			if kind[6] < 1.45:  # small things cast no shadow worth its cost
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(node)
		z -= CHUNK


func _tuft() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 14:
		var a := TAU * i / 14.0 + _random.randf()
		var out := Vector3(cos(a), 0, sin(a))
		var across := Vector3(-out.z, 0, out.x) * 0.012
		var foot := out * _random.randf() * 0.09
		var tip := foot + out * _random.randf_range(0.03, 0.14) + Vector3.UP * _random.randf_range(0.08, 0.24)
		for corner in [[foot - across, 0.55], [foot + across, 0.55], [tip, 1.0]]:
			var shade: float = corner[1]
			st.set_color(Color(0.62 * shade, 0.52 * shade, 0.24 * shade))
			st.set_normal(Vector3.UP)
			st.add_vertex(corner[0])
	return st.commit()


func _rock(seed_value: int) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.5
	sphere.radial_segments = 9
	sphere.rings = 5
	var arrays := sphere.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)  # flat faces read as broken stone
	for i in index:
		var p := points[i]
		var lump := 0.75 + 0.5 * fposmod(sin(p.dot(Vector3(12.9, 78.2, 37.7)) + seed_value) * 43758.5, 1.0)
		st.set_color(Color.WHITE)
		st.add_vertex(p * lump)
	st.generate_normals()
	return st.commit()


func _deodar() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# bottom, top, radius: a trunk and four drooping tiers
	var parts := [[0.0, 2.0, 0.22], [1.2, 3.8, 1.9], [2.6, 5.0, 1.5], [3.9, 6.2, 1.1], [5.1, 7.4, 0.7]]
	for n in parts.size():
		var part: Array = parts[n]
		var colour := Color(0.20, 0.13, 0.08) if n == 0 else Color(0.09, 0.17, 0.11).lightened(n * 0.025)
		for i in 11:
			var a := TAU * i / 11.0
			var b := TAU * (i + 1) / 11.0
			var ra: float = part[2] * (1.0 if i % 2 == 0 else 0.78)
			var rb: float = part[2] * (1.0 if (i + 1) % 2 == 0 else 0.78)
			var corners := [Vector3(cos(a) * ra, part[0], sin(a) * ra), Vector3(0, part[1], 0), Vector3(cos(b) * rb, part[0], sin(b) * rb)]
			var normal: Vector3 = (corners[2] - corners[0]).cross(corners[1] - corners[0]).normalized()
			if normal.dot(corners[0] + corners[2]) < 0.0:
				normal = -normal
			for k in [0, 2, 1]:
				st.set_color(colour)
				st.set_normal(normal)
				st.add_vertex(corners[k])
	return st.commit()


# Roadside stones, white with a yellow cap, as on Indian mountain roads.
func _build_markers() -> void:
	var white := BoxMesh.new()
	white.size = Vector3(0.22, 0.45, 0.14)
	var cap := CylinderMesh.new()
	cap.top_radius = 0.11
	cap.bottom_radius = 0.11
	cap.height = 0.14
	var meshes := [[white, Color(0.86, 0.85, 0.80), 0.225, 0.0], [cap, Color(0.92, 0.68, 0.08), 0.45, PI / 2.0]]
	var count := int((FROM - TO) / 25.0)
	for part in meshes:
		var many := MultiMesh.new()
		many.transform_format = MultiMesh.TRANSFORM_3D
		many.mesh = part[0]
		many.instance_count = count * 2
		for i in count:
			for s in 2:
				var at := Vector3(-5.3 if s == 0 else 5.3, part[2], FROM - i * 25.0)
				many.set_instance_transform(i * 2 + s, Transform3D(Basis(Vector3.RIGHT, part[3]), at))
		var node := MultiMeshInstance3D.new()
		node.multimesh = many
		node.material_override = _matte(part[1])
		add_child(node)


# Strings of prayer flags over the road every so often: something to judge speed by.
func _build_flags() -> void:
	var colours := [Color(0.10, 0.28, 0.75), Color(0.90, 0.90, 0.88), Color(0.78, 0.09, 0.08), Color(0.08, 0.50, 0.22), Color(0.94, 0.72, 0.08)]
	var cloth: Array[StandardMaterial3D] = []
	for colour in colours:
		var m := _matte(colour)
		m.vertex_color_use_as_albedo = false
		cloth.append(_thin(m, colour * 0.6))
	var flag := QuadMesh.new()
	flag.size = Vector2(0.3, 0.36)
	var pole := CylinderMesh.new()
	pole.top_radius = 0.05
	pole.bottom_radius = 0.07
	pole.height = 5.6
	var wood := _matte(Color(0.25, 0.18, 0.12))
	var cord := _matte(Color(0.1, 0.09, 0.08))
	for z in [-105.0, -430.0, -880.0, -1500.0, -2100.0]:
		for x in [-6.2, 6.2]:
			_place(pole, wood, Vector3(x, 2.8, z))
		var before := Vector3(-6.2, 5.55, z)
		for i in range(1, 31):
			var t := i / 30.0
			var at := Vector3(-6.2 + 12.4 * t, 5.55 - 4.0 * t * (1.0 - t) * 0.75, z)
			var line := BoxMesh.new()
			line.size = Vector3(before.distance_to(at), 0.015, 0.015)
			_place(line, cord, (before + at) / 2.0).rotation.z = atan2(at.y - before.y, at.x - before.x)
			if i < 30:
				var node := _place(flag, cloth[i % 5], at + Vector3(0, -0.19, 0))
				node.rotation = Vector3(_random.randf_range(-0.35, 0.35), _random.randf_range(-0.25, 0.25), _random.randf_range(-0.08, 0.08))
			before = at
