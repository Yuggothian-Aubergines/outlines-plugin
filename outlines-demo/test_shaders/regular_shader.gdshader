// This is a placeholder shader material.
// It doesn't provide an outline, use it with an OutlinedComponent
// to check that shader materials get correctly swapped.
// Any shader material can be in its place as long as it writes to alpha, or else it will disappear

shader_type spatial;
render_mode depth_prepass_alpha; // Without it, this won't correctly occlude outlined object behind it

uniform sampler2D tex : source_color;

void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO.rgb = t.bgr;
	ALPHA = t.a; // Without it, this will disappear when receiving an outline
}
