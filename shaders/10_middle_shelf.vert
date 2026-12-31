#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform vec3 u_color1, u_color2, u_color3, u_color4;

out vec2 v_p;
out vec2 v_px;
flat out vec3 v_ink[5];
flat out vec3 v_night;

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

// The same for colours that stay light, which lean toward amber.
vec3 amber(vec3 c) {
    return mix(c, vec3(0.80, 0.43, 0.17), 0.80 * clamp((min(c.r, c.g) - c.b - 0.12) * 3.5, 0.0, 1.0));
}

void main() {
    vec2 pos = a_pos + u_jitter;
    v_p = pos * 0.5 * vec2(u_resolution.x / u_resolution.y, 1.0);
    v_px = (pos * 0.5 + 0.5) * u_resolution;
    // Five papers, alternating dark and light so neighbouring rings always separate.
    v_ink[0] = tame(dusk(u_color1), 0.76, 0.17, 0.46);
    v_ink[1] = tame(amber(u_color2), 0.76, 0.28, 0.62);
    v_ink[2] = tame(dusk(u_color1), 0.68, 0.062, 0.20);
    v_ink[3] = tame(mix(u_color4, LAMP, 0.90), 0.58, 0.37, 0.58);
    v_ink[4] = tame(dusk(u_color3), 0.78, 0.22, 0.54);
    v_night = mix(tame(dusk(u_color1), 0.62, 0.030, 0.08) * 1.3, v_ink[2] * 0.9, 0.55);  // the wall behind
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
