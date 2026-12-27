#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2;

out vec2 v_p;
out vec2 v_px;
flat out vec3 v_wall[6];
flat out float v_open;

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
    // The two album colours trade places over about four minutes.
    float swap = 0.5 + 0.5 * sin(u_flow * 0.026);
    float band[6] = float[6](u_bands[0].x, u_bands[0].y, u_bands[0].z, u_bands[0].w, u_bands[1].x, u_bands[1].z);
    for (int i = 0; i < 6; i++) {
        float k = float(i) / 5.0;
        vec3 c = mix(u_color1, u_color2, mix(k, 1.0 - k, swap));
        v_wall[i] = tame(c, 0.68, 0.10 + 0.24 * k, 0.24 + 0.40 * k) * (0.52 + 0.48 * band[i]);
    }
    v_open = 1.0 + 0.045 * u_level + 0.020 * sin(u_flow * 0.05);
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
