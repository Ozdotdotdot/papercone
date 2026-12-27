#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2, u_color3, u_color4;

out vec4 v_pos;            // screen-height coordinates, pixel coordinates
flat out vec4 v_wax[4];    // x1, y1, x2, y2 for eight lumps
flat out vec4 v_size[2];   // 1/radius^2 for the same eight
flat out vec4 v_far[2];    // four big soft lumps behind
flat out vec4 v_farSize;
flat out vec3 v_oil, v_skin, v_flesh, v_core, v_heart;

// Set saturation, then fix the brightness, so mixes stay clean and no album cover can light up the room.
vec3 tame(vec3 c, float sat, float luma, float peak) {
    float hi = max(max(c.r, c.g), max(c.b, 0.02));
    float lo = min(c.r, min(c.g, c.b));
    c = hi - (hi - c) * min(sat / max((hi - lo) / hi, 0.04), 3.0);
    return c * min(luma / max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.02), peak / hi);
}

// Lamplight. A TV looks far bluer than the lamps beside it, so matching them takes a deep amber.
const vec3 LAMP = vec3(0.70, 0.50, 0.28);

// Yellow turns to olive when darkened, so lean it toward umber first.
vec3 dusk(vec3 c) {
    return mix(c, vec3(0.42, 0.20, 0.13), 0.75 * clamp((min(c.r, c.g) - c.b) * 2.5, 0.0, 1.0));
}

float band(int i) { return i < 4 ? u_bands[0][i] : u_bands[1][i - 4]; }

vec3 lump(int i) {
    float f = float(i);
    float seed = fract(f * 0.618 + 0.13);
    if (i < 5) {
        // Big slow wax
        float x = (f - 2.0) * 0.36 + 0.07 * sin(u_flow * (0.041 + 0.01 * seed) + f * 2.4);
        float y = -0.03 + 0.37 * sin(u_flow * (0.070 + 0.035 * seed) + f * 2.3);
        float r = (0.150 + 0.055 * seed) * (0.92 + 0.30 * band(i));
        return vec3(x, y, 1.0 / (r * r));
    }
    // Small beads that break off and climb the whole way up
    float climb = fract(u_flow * (0.022 + 0.008 * seed) + seed);
    float x = (f - 6.0) * 0.50 + 0.09 * sin(u_flow * 0.11 + f * 1.7);
    float r = 0.062 * (0.85 + 0.45 * band(i)) * smoothstep(0.0, 0.12, climb);
    return vec3(x, -0.62 + 1.28 * climb, 1.0 / (r * r + 1e-4));
}

void main() {
    vec2 pos = a_pos + u_jitter;
    v_pos = vec4(pos * 0.5 * vec2(u_resolution.x / u_resolution.y, 1.0), (pos * 0.5 + 0.5) * u_resolution);
    for (int i = 0; i < 4; i++) {
        vec3 a = lump(i * 2), b = lump(i * 2 + 1);
        v_wax[i] = vec4(a.xy, b.xy);
        v_size[i / 2][(i % 2) * 2] = a.z;
        v_size[i / 2][(i % 2) * 2 + 1] = b.z;
    }
    for (int i = 0; i < 4; i++) {
        float f = float(i);
        vec2 c = vec2((f - 1.5) * 0.52 + 0.08 * sin(u_flow * 0.023 + f * 1.3), 0.34 * sin(u_flow * 0.036 + f * 1.9 + 0.8));
        if (i % 2 == 0) v_far[i / 2].xy = c; else v_far[i / 2].zw = c;
        float r = 0.235 + 0.035 * sin(f * 2.2);
        v_farSize[i] = 1.0 / (r * r);
    }
    v_oil = tame(dusk(u_color1), 0.74, 0.050, 0.16);
    v_skin = tame(dusk(mix(u_color2, u_color1, 0.18)), 0.76, 0.115, 0.34);
    v_flesh = tame(u_color2, 0.76, 0.21, 0.54);
    v_core = tame(mix(mix(u_color3, dusk(u_color3), 0.5), u_color2, 0.20), 0.76, 0.29, 0.62);
    v_heart = tame(mix(u_color4, LAMP, 0.90), 0.60, 0.40, 0.62) * (0.86 + 0.14 * u_level);
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
