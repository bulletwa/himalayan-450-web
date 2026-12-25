extends ColorRect
# First person at speed: the edges of the view go soft while the road ahead stays sharp. Meant to be
# barely noticed. Studies agree that attention narrows with speed but give no figure for how much,
# so the amounts here are a choice.

const SHADER := """
shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float strength;
void fragment() {
	vec2 aspect = vec2(SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x, 1.0);
	float out_from_centre = length((SCREEN_UV - 0.5) * aspect) / length(0.5 * aspect);
	float lod = 1.5 * strength * smoothstep(0.4, 1.0, out_from_centre);
	// five taps spread over the softened width; mipmaps of the whole screen cost 2 ms a frame
	vec2 step = SCREEN_PIXEL_SIZE * exp2(lod) * 0.8 * min(lod, 1.0);
	vec3 sum = textureLod(screen, SCREEN_UV, 0.0).rgb * 2.0;
	sum += textureLod(screen, SCREEN_UV + step, 0.0).rgb + textureLod(screen, SCREEN_UV - step, 0.0).rgb;
	sum += textureLod(screen, SCREEN_UV + step * vec2(1.0, -1.0), 0.0).rgb;
	sum += textureLod(screen, SCREEN_UV - step * vec2(1.0, -1.0), 0.0).rgb;
	COLOR = vec4(sum / 6.0, 1.0);
}
"""

var strength := 0.0


func _ready() -> void:
	var shader := Shader.new()
	shader.code = SHADER
	var paint := ShaderMaterial.new()
	paint.shader = shader
	material = paint
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func set_speed(speed: float, in_helmet: bool, delta: float) -> void:
	var target := smoothstep(60.0, 140.0, absf(speed)) if in_helmet else 0.0
	strength = lerpf(strength, target, 1.0 - exp(-delta / 0.5))
	_show()


func clear() -> void:
	strength = 0.0
	_show()


func _show() -> void:
	visible = strength > 0.01
	(material as ShaderMaterial).set_shader_parameter("strength", strength)
