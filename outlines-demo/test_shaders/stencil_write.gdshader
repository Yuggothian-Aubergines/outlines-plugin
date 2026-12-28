// This shader displays the texture and writes it to stencil.
// Universal for the transparent pass outline (will correctly switch between transparency modes)
// If the "alpha line" is uncommented, can't be used with the opaque pass outline
// (the shader will go to the transparent pass, rendering later than the effect)

// Functionally identical to a regular overlay/override material, so it's easier to use them instead
// unless you need this shader as a template/testing ground

shader_type spatial;
//render_mode depth_prepass_alpha; // Doesn't affect the outline, use whatever

stencil_mode write, compare_always, 1;

uniform sampler2D tex : source_color;
// With scissors stencil will see opacity, without them it will treat the entire texture as solid.
uniform bool scissors = false;
uniform float scissors_threshold : hint_range(0.01, 0.99, 0.01) = 0.5;

void fragment() {
	vec4 t = texture(tex, UV);
	if (scissors && t.a < scissors_threshold) discard;
	ALBEDO.rgb = t.rgb;
	ALPHA = t.a; // The "alpha line". See comment above
}
