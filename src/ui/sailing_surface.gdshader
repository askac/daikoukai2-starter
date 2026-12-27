shader_type canvas_item;
render_mode unshaded;

uniform sampler2D chart : filter_nearest, repeat_disable;
uniform vec3 projection = vec3(0.0);
uniform vec2 screen_center;
uniform sampler2D water_mask : filter_nearest, repeat_disable;
uniform sampler2D shore_depth : filter_linear, repeat_enable;
uniform sampler2D land_atlas : filter_nearest, repeat_disable;
uniform sampler2D fog_atlas : hint_default_black, filter_nearest, repeat_disable;
uniform float palette_delta = -1.0;
uniform vec2 chart_pixels;
uniform vec2 camera_origin;
uniform vec2 terrain_grid;
uniform float settlement_start = -1.0;
uniform vec2 surface_wind;
uniform float wave_phase;
uniform float daylight : hint_range(0.0, 1.0) = 1.0;
uniform bool storm;
uniform float fog_strength = 0.0;
uniform vec2 fog_offset;
uniform vec2 fog_wind;
uniform vec2 flagship_position;
uniform int wake_count = 0;
uniform vec4 wake_segments[12];
uniform float wake_ages[12];
uniform vec4 wake_bounds;
varying vec2 world_pixel;
varying vec2 local_pixel;

void vertex() {
	local_pixel = VERTEX;
	world_pixel = VERTEX + camera_origin;
}

float hash_cell(vec2 cell) {
	vec3 v = fract(cell.xyx * vec3(0.1031, 0.11369, 0.13787));
	v += dot(v, v.yzx + 19.19);
	return fract((v.x + v.y) * v.z);
}

// Value noise and its spatial derivatives share the same four corner samples.
vec3 relief(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	vec2 weight = f * f * (3.0 - 2.0 * f);
	vec2 slope = 6.0 * f * (1.0 - f);
	float nw = hash_cell(cell);
	float ne = hash_cell(cell + vec2(1, 0));
	float sw = hash_cell(cell + vec2(0, 1));
	float se = hash_cell(cell + vec2(1, 1));
	return vec3(slope.x * mix(ne - nw, se - sw, weight.y),
	            slope.y * mix(sw - nw, se - ne, weight.x),
	            mix(mix(nw, ne, weight.x), mix(sw, se, weight.x), weight.y));
}

float noise2(vec2 p) {
	return relief(p).z;
}

vec3 swell(vec2 p, vec2 direction, float frequency, float phase) {
	vec2 across = vec2(-direction.y, direction.x);
	float bend = sin(dot(p, across) * 0.031 + wave_phase) * 2.2;
	float alignment = max(0.0, dot(direction, surface_wind));
	float angle = dot(p, direction) * frequency + bend - phase;
	float height = sin(angle);
	float slope = cos(angle) * (0.84 + 0.48 * height);
	float strength = 0.085 + 0.34 * alignment * alignment;
	return vec3(direction * slope, height) * strength;
}

// Fixed wave directions let the wind change their strength without shifting
// crests to different world positions. Integer phase multiples wrap together.
vec3 ocean_wave(vec2 p) {
	vec3 wave = swell(p, vec2(0.8, 0.6), 0.099, wave_phase)
	          + swell(p, vec2(-0.6, 0.8), 0.157, wave_phase * 2.0)
	          + swell(p, vec2(-0.8, -0.6), 0.125, wave_phase)
	          + swell(p, vec2(0.6, -0.8), 0.208, wave_phase * 3.0);
	wave.xy += vec2(0.035, 0.055) * cos(dot(p, vec2(0.43, -0.28)) - wave_phase * 4.0);
	return wave;
}

bool is_settlement(vec2 uv) {
	vec2 cell = floor(uv * terrain_grid);
	return settlement_start >= 0.0 && cell.y * terrain_grid.x + cell.x >= settlement_start;
}

const float LAND_FOG_LIFT = 0.10;

// Keep the surface detail and borrow the hue of the corresponding
// DS:A6E4 ink. Black stipple and missing atlases give a neutral tint.
vec3 fog_palette(vec3 color, vec2 uv, float lift) {
	if (fog_strength <= 0.0) {
		return color;
	}
	vec3 ink = texture(fog_atlas, uv).rgb;
	vec3 weights = vec3(0.21, 0.72, 0.07);
	vec3 tint = ink - dot(ink, weights);
	float pale = mix(dot(color, weights), 1.0, lift);
	return mix(color, vec3(pale) + tint, fog_strength * 0.80);
}

vec3 land_surface(vec2 p, vec2 uv, vec3 ink, vec3 light) {
	vec3 ambient = mix(vec3(0.53, 0.63, 0.78), vec3(1.0), daylight);
	if (terrain_grid.x <= 0.0 || terrain_grid.y <= 0.0) {
		return ink * ambient;
	}
	if (is_settlement(uv)) {
		return ink * ambient;
	}

	// Blend nearby land colors without sampling a neighboring atlas tile.
	vec2 atlas_cell = floor(uv * terrain_grid);
	vec2 texel = 1.0 / vec2(textureSize(land_atlas, 0));
	vec2 lower = atlas_cell / terrain_grid + texel * 0.5;
	vec2 upper = (atlas_cell + 1.0) / terrain_grid - texel * 0.5;
	vec3 nearby = vec3(0.0);
	float count = 0.0;
	vec2 direction = vec2(1.0, 0.0);
	for (int i = 0; i < 4; i++) {
		vec2 sample_uv = clamp(uv + direction * texel, lower, upper);
		float solid = 1.0 - texture(water_mask, sample_uv).r;
		nearby += texture(land_atlas, sample_uv).rgb * solid;
		count += solid;
		direction = vec2(-direction.y, direction.x);
	}
	float smoothness = projection.x > 0.0 ? 0.53 : 0.26;
	vec3 ground = mix(ink, nearby / max(count, 1.0), smoothness * min(count, 1.0));
	ground = fog_palette(ground, uv, LAND_FOG_LIFT);

	// Broad relief varies across tile boundaries, while the original texels carry surface detail.
	vec3 hills = relief(p / 72.0);
	vec3 ground_roll = relief(p / 32.0 + vec2(9.0, 5.0));
	vec3 normal = normalize(vec3(-0.38 * hills.xy - 0.25 * ground_roll.xy, 1.0));
	float light_delta = dot(normal, light) - light.z;
	float mottling = 0.62 * hills.z + 0.38 * ground_roll.z - 0.5;
	return ground * (1.05 + 0.38 * light_delta + 0.19 * mottling) * ambient;
}

float wake_foam(vec2 p, vec2 world) {
	// The widest visible wake is eight pixels from its path.
	if (wake_count == 0 || any(lessThan(p, wake_bounds.xy - vec2(8.0))) ||
	                    any(greaterThan(p, wake_bounds.zw + vec2(8.0)))) {
		return 0.0;
	}
	float foam = 0.0;
	for (int i = 0; i < wake_count; i++) {
		vec4 segment = wake_segments[i];
		vec2 path = segment.zw - segment.xy;
		vec2 from_start = p - segment.xy;
		float progress = clamp(dot(from_start, path) / max(dot(path, path), 0.001), 0.0, 1.0);
		float distance_to_path = length(from_start - path * progress);
		float age = wake_ages[i];
		float width = mix(2.0, 8.0, age);
		float fade = 1.0 - smoothstep(0.08, 1.0, age);
		float edge = 1.0 - smoothstep(width * 0.32, width, distance_to_path);
		foam = max(foam, edge * fade);
	}
	vec2 drift = vec2(cos(wave_phase), sin(wave_phase)) * 1.3;
	float turbulence = noise2(world * 0.32 + drift);
	return foam * mix(0.24, 0.76, smoothstep(0.2, 0.8, turbulence));
}

vec3 water_surface(vec2 p, float depth, vec3 light) {
	float terrain = noise2(p / 62.0) * 0.64 + noise2(p / 23.0) * 0.27 + noise2(p / 8.0) * 0.09;

	vec3 wave = ocean_wave(p);
	vec3 normal = normalize(vec3(wave.xy, 1.0));
	float sky = dot(normal, light) * 0.5 + 0.5;
	vec3 water = mix(vec3(0.12, 0.49, 0.65), vec3(0.055, 0.26, 0.50), smoothstep(0.0, 0.85, depth));
	water *= 0.44 + 0.72 * sky + 0.19 * normal.y + 0.12 * terrain;
	float shoulder = smoothstep(0.01, 0.35, wave.z);
	water += vec3(0.018, 0.108, 0.15) * shoulder * (0.68 + 0.32 * daylight);
	vec3 half_vector = normalize(light + vec3(0.0, -0.16, 1.0));
	float spec = pow(max(dot(normal, half_vector), 0.0), 66.0);
	water += vec3(0.58, 0.77, 0.91) * spec * (0.12 + 0.25 * daylight);
	float gust = smoothstep(0.4, 0.95, length(surface_wind));
	float wave_front = smoothstep(0.01, 0.23, dot(wave.xy, light.xy));
	float whitecap = smoothstep(0.23, 0.49, wave.z) * gust * (0.24 + 0.76 * wave_front);
	// Smaller ripples fill the broad troughs without lifting the deep blue base.
	float ripple_bend = sin(dot(p, vec2(0.025, 0.089)) + wave_phase) * 2.2;
	float ripples = sin(dot(p, vec2(0.68, -0.27)) + ripple_bend + terrain * 4.0 - wave_phase * 5.0);
	water += vec3(0.007, 0.016, 0.023) * ripples * (0.4 + 0.6 * gust);
	whitecap *= smoothstep(0.30, 0.70, noise2(p / 9.0 + vec2(wave.z, terrain)));
	float crest = smoothstep(0.66, 0.98, sin(depth * 95.0 - wave_phase + terrain * 4.0));
	float foam = (1.0 - smoothstep(0.02, 0.19, depth)) * crest;
	// Fog inks 9 and 12 coincide. Use the center of the open-water tile
	// to keep the stipple out of the animated waves and wake.
	water = fog_palette(water, vec2(0.5) / terrain_grid, 0.19);
	water = mix(water, vec3(0.68, 0.85, 0.91), max(foam * 0.5, whitecap * 0.57));
	water = mix(water, vec3(0.63, 0.80, 0.91), wake_foam(p - camera_origin, p));
	water *= mix(vec3(0.39, 0.52, 0.70), vec3(1.0), daylight);
	return water;
}

// Resolve the chart cell before sampling its 16-pixel artwork. The chart
// wraps east-west; water continues beyond the northern and southern limits.
vec2 tile_uv(vec2 p) {
	vec2 cells = vec2(textureSize(chart, 0));
	vec2 pos = p / chart_pixels;
	vec2 id = vec2(fract(pos.x), clamp(pos.y, 0.0, 1.0));
	float tile = floor(texture(chart, id).r * 255.0 + 0.5);
	if (pos.y < 0.0 || pos.y >= 1.0) {
		tile = 0.0;
	}
	vec2 cell = vec2(mod(tile, terrain_grid.x), floor(tile / terrain_grid.x));
	return (cell + fract(pos * cells)) / terrain_grid;
}

vec3 coast(vec2 p, vec3 light, float far_fade, out vec2 uv) {
	// Only the perspective view has raised terrain. On the native grid
	// the coast must sample the same pixel as the hull and course cursor.
	float lift = projection.z > 0.0 ? 4.0 : 0.0;
	vec2 top = p + vec2(0.0, lift);
	uv = tile_uv(top);
	if (texture(water_mask, uv).r < 0.5) {
		vec3 rgb = texture(land_atlas, uv).rgb;
		vec3 soil = land_surface(top, uv, rgb, light);
		float rim = texture(water_mask, tile_uv(top + vec2(0.0, 1.4))).r;
		return soil * (1.09 + 0.25 * rim);
	}
	vec2 foot_uv = tile_uv(p);
	if (texture(water_mask, foot_uv).r < 0.5) {
		float face = noise2(p * vec2(0.24, 0.07));
		float lip = texture(water_mask, tile_uv(p + vec2(0.0, 1.3))).r;
		vec3 stone = mix(vec3(0.27, 0.19, 0.14), vec3(0.71, 0.52, 0.32), face);
		if (!is_settlement(foot_uv)) {
			stone = fog_palette(stone, foot_uv, LAND_FOG_LIFT);
		}
		return stone * (1.0 - 0.44 * lip) * mix(vec3(0.48, 0.57, 0.73), vec3(1.0), daylight);
	}
	vec2 chart_uv = p / chart_pixels;
	chart_uv.y = clamp(chart_uv.y, 0.0005, 0.9995);
	float depth = texture(shore_depth, chart_uv).r;
	vec3 sea = water_surface(p, depth, light);
	vec2 chop = p * vec2(0.10, 0.31);
	float swell = noise2(chop + vec2(cos(wave_phase), sin(wave_phase)));
	float glint = smoothstep(0.71, 0.96, swell) * smoothstep(0.30, 0.84, noise2(p / 18.0));
	sea += vec3(0.085, 0.165, 0.195) * (glint + 0.23 * (swell - 0.38)) * (0.34 + 0.66 * daylight);
	float near_bank = 1.0 - texture(water_mask, tile_uv(p - vec2(0.0, 2.0))).r;
	float surf = 0.6 + 0.4 * sin(p.x * 0.51 + p.y * 0.37 - wave_phase * 3.0);
	sea = mix(sea, vec3(0.68, 0.90, 0.90) * (0.4 + 0.6 * daylight), near_bank * surf * 0.72);
	return sea + vec3(0.04, 0.13, 0.15) * daylight * far_fade;
}

// Broad banks and lower filaments move at different speeds in chart space.
vec3 sea_fog(vec3 ground, vec2 p, vec2 uv) {
	// Warp the eddies at two scales before sampling the wisps along the wind.
	vec2 bank_scale = vec2(0.79, 1.42);
	vec3 bank = relief((p - fog_offset * 0.47) * bank_scale / 97.0);
	// The distortion travels with the low fog so it cannot push wisps sideways.
	vec2 drift = p - fog_offset;
	vec2 curl = drift * bank_scale;
	vec2 bend = vec2(noise2(curl / 97.0), noise2(curl / 57.0 + vec2(9.0, 1.0))) - 0.5;
	vec2 low_scale = vec2(0.84, 1.67);
	vec2 low = (drift + bend * 34.0) * low_scale;
	mat2 rotate_layer = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	vec3 fold = relief(rotate_layer * low / 42.0);
	// Stretch the fine strands downwind without rotating the fog field.
	// With no wind, all samples coincide and waves alone keep moving.
	vec2 eddy = low + 7.0 * fold.xy;
	float wisp = noise2(eddy / 18.0);
	vec2 detail = rotate_layer * eddy / 6.0;
	vec2 along = rotate_layer * (fog_wind * low_scale) * 0.5;
	float fine = 0.25 * (noise2(detail - along) + 2.0 * noise2(detail) + noise2(detail + along));
	float mass = dot(vec4(bank.z, fold.z, wisp, fine), vec4(0.45, 0.28, 0.19, 0.08));
	float thickness = smoothstep(0.13, 0.87, mass);
	float sunward = dot(0.65 * bank.xy + 0.35 * fold.xy, vec2(0.54, 0.60));

	vec2 relative = p - flagship_position;
	float range = length(relative);
	float path = max(range - 15.0, 0.0) * (0.005 + 0.009 * thickness);
	float cover = 1.0 - exp(-path * fog_strength);
	float veil = smoothstep(0.38, 0.83, mass) * smoothstep(10.0, 76.0, range);
	cover = mix(cover, 1.0, veil * 0.46 * fog_strength);

	float light = clamp(0.19 + 0.66 * thickness + 0.18 * sunward - relative.y * 0.00084, 0.0, 1.0);
	vec3 shade = mix(vec3(0.045, 0.115, 0.20), vec3(0.39, 0.54, 0.64), daylight);
	vec3 pearl = mix(vec3(0.33, 0.46, 0.59), vec3(0.94, 0.96, 0.95), daylight);
	vec3 air = mix(shade, pearl, light);

	// The chart already replaces undiscovered sites with terrain. Illuminate
	// only the highlights of the actual port artwork that remains.
	if (is_settlement(uv)) {
		float lamp = smoothstep(0.40, 0.85, texture(land_atlas, uv).r);
		vec3 amber = vec3(1.0, 0.77, 0.38);
		ground = mix(ground, amber, lamp * fog_strength * (0.72 - daylight * 0.55));
		cover *= 0.63 - lamp * 0.18;
	}
	return mix(ground, air, cover);
}

vec3 weather_light(vec3 ground, vec2 p, vec2 uv) {
	if (fog_strength > 0.0) {
		return sea_fog(ground, p, uv);
	}
	if (storm) {
		// Slanted rain follows the wind. One wave cycle moves whole streak lengths.
		vec2 streak = vec2(local_pixel.x - local_pixel.y * surface_wind.x * 0.45, local_pixel.y);
		float lane = hash_cell(vec2(floor(streak.x * 0.8), 0.0));
		float phase = fract(streak.y / 62.0 - wave_phase * 7.0 / TAU + lane * 25.0);
		float rain = smoothstep(0.77, 1.0, phase) * smoothstep(0.62, 1.0, lane);
		return ground * vec3(0.46, 0.56, 0.64) + vec3(0.55, 0.68, 0.77) * rain * 0.5;
	}
	return ground;
}

vec3 perspective_view(vec3 light) {
	vec2 offset = local_pixel - screen_center;
	float distance_scale = 1.0 + offset.y * projection.z;
	vec2 plane = offset / (projection.x * distance_scale);
	plane.y /= projection.y;
	vec2 p = camera_origin + screen_center + plane;
	// Keep haze and sky tint beyond the flagship, including its sails.
	float far_fade = smoothstep(0.25, 1.0, -offset.y / screen_center.y);
	vec2 uv;
	vec3 ground = coast(p, light, far_fade, uv);
	vec3 mist = mix(vec3(0.16, 0.26, 0.37), vec3(0.76, 0.89, 0.91), daylight);
	return weather_light(mix(ground, mist, 0.19 * far_fade), p, uv);
}

void fragment() {
	vec2 p = world_pixel;
	vec3 light = normalize(vec3(-0.46, -0.55, 0.78));
	if (palette_delta >= 0.0) {
		// MAIN 0xDCCD moves each channel by one hardware level per sea period.
		vec3 previous = texture(land_atlas, UV).rgb;
		vec3 target = texture(TEXTURE, UV).rgb;
		COLOR = vec4(clamp(target, previous - palette_delta, previous + palette_delta), 1.0);
	} else if (projection.x > 0.0) {
		COLOR = vec4(perspective_view(light), 1.0);
	} else if (texture(water_mask, UV).r >= 0.5) {
		vec2 chart_uv = p / chart_pixels;
		chart_uv.y = clamp(chart_uv.y, 0.0005, 0.9995);
		COLOR = vec4(weather_light(water_surface(p, texture(shore_depth, chart_uv).r, light), p, UV), 1.0);
	} else {
		COLOR = vec4(weather_light(land_surface(p, UV, texture(TEXTURE, UV).rgb, light), p, UV), 1.0);
	}
}
