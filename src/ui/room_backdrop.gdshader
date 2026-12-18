shader_type canvas_item;
render_mode unshaded;

uniform float softness : hint_range(0.0, 1.5, 0.05) = 0.65;

// Filter only the painting. Keep the sampling footprint in display pixels.
void fragment() {
	vec2 step_uv = fwidth(UV) * softness * (4.0 / 3.0);
	vec4 color = vec4(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			float weight = (x == 0 ? 0.4 : 0.3) * (y == 0 ? 0.4 : 0.3);
			color += texture(TEXTURE, UV + vec2(float(x), float(y)) * step_uv) * weight;
		}
	}
	COLOR = color;
}
