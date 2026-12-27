#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2;

out vec2 v_p;
out vec2 v_px;
flat out vec3 v_blob[7]; // centre, 1/radius^2
flat out vec3 v_wax, v_hot, v_oil;

// Set saturation, then fix the brightness, so mixes stay clean and no album cover can light up the room.
vec3 tame(vec3 c, float sat, float luma, float peak) {
    float hi = max(max(c.r, c.g), max(c.b, 0.02));
    float lo = min(c.r, min(c.g, c.b));
    c = hi - (hi - c) * min(sat / max((hi - lo) / hi, 0.04), 3.0);
    return c * min(luma / max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.02), peak / hi);
}

void main() {
    vec2 pos = a_pos + u_jitter;
    v_p = pos * 0.5 * vec2(u_resolution.x / u_resolution.y, 1.0);
    v_px = (pos * 0.5 + 0.5) * u_resolution;

    for (int i = 0; i < 7; i++) {
        float f = float(i);
        float seed = fract(f * 0.618 + 0.13);
        float x = (f - 3.0) * 0.235 + 0.05 * sin(u_flow * (0.031 + 0.01 * seed) + f * 2.4);
        float y = 0.40 * sin(u_flow * (0.058 + 0.030 * seed) + f * 2.1);
        float band = i < 4 ? u_bands[0][i] : u_bands[1][i - 4];
        float r = (0.098 + 0.060 * seed) * (1.0 + 0.34 * band);
        v_blob[i] = vec3(x, y, 1.0 / (r * r));
    }
    v_wax = tame(u_color2, 0.70, 0.24, 0.54);
    v_hot = tame(mix(u_color2, vec3(1.0, 0.62, 0.30), 0.30), 0.68, 0.38, 0.70) * (0.85 + 0.15 * u_level);
    v_oil = tame(u_color1, 0.74, 0.085, 0.24);
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
