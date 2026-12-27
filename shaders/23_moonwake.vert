#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2;

out vec2 v_p;
out vec2 v_px;
flat out vec3 v_moon, v_sky, v_sea;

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
    v_moon = tame(mix(u_color2, vec3(0.95, 0.82, 0.62), 0.40), 0.42, 0.52, 0.72) * (0.90 + 0.10 * u_level);
    v_sky = tame(mix(u_color1, vec3(0.16, 0.20, 0.40), 0.25), 0.68, 0.115, 0.30);
    v_sea = v_sky * 0.55;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
