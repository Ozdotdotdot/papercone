#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2, u_color3, u_color4;

out vec4 v_pos;          // screen-height coordinates, pixel coordinates
flat out vec4 v_cell[3]; // x1, y1, x2, y2 for six cells
flat out vec3 v_ink[5];
flat out vec3 v_night, v_core;
flat out float v_reach;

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

void main() {
    vec2 pos = a_pos + u_jitter;
    v_pos = vec4(pos * 0.5 * vec2(u_resolution.x / u_resolution.y, 1.0), (pos * 0.5 + 0.5) * u_resolution);
    // Three cells live on each side. They wander, and now and then reach across to meet the others.
    for (int i = 0; i < 6; i++) {
        float f = float(i);
        float side = i < 3 ? -1.0 : 1.0;
        float n = mod(f, 3.0);
        vec2 home = vec2(side * (0.74 - 0.27 * n), (n - 1.0) * 0.30 * side);
        vec2 c = home + vec2(0.150, 0.115) * vec2(sin(u_flow * (0.067 + 0.011 * n) + f * 2.4), sin(u_flow * (0.083 - 0.009 * n) + f * 1.7 + 1.0));
        if (i % 2 == 0) v_cell[i / 2].xy = c; else v_cell[i / 2].zw = c;
    }
    v_ink[0] = tame(mix(u_color1, dusk(u_color1), 0.5), 0.76, 0.17, 0.46);
    v_ink[1] = tame(mix(u_color4, LAMP, 0.90), 0.58, 0.34, 0.56);
    v_ink[2] = tame(u_color2, 0.76, 0.25, 0.58);
    v_ink[3] = tame(dusk(u_color1), 0.68, 0.060, 0.20);
    v_ink[4] = tame(mix(u_color3, dusk(u_color3), 0.5), 0.78, 0.21, 0.52);
    v_night = tame(dusk(u_color1), 0.62, 0.028, 0.08);
    v_core = tame(LAMP, 0.62, 0.42, 0.68);
    v_reach = 0.235 + 0.035 * u_bands[0].x + 0.030 * u_level;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
