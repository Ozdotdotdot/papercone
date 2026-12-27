#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2;

out vec2 v_p;
out vec2 v_px;
flat out vec3 v_sky, v_sun, v_sheet[6];
flat out vec4 v_liftA;
flat out vec2 v_liftB;
flat out vec3 v_disc; // centre, radius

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

    v_sky = tame(mix(u_color1, vec3(0.20, 0.24, 0.42), 0.25), 0.66, 0.17, 0.42);
    v_sun = tame(mix(u_color2, vec3(0.92, 0.52, 0.30), 0.30), 0.62, 0.46, 0.72) * (0.88 + 0.12 * u_level);
    for (int i = 0; i < 6; i++) {
        float k = float(i) / 5.0;
        v_sheet[i] = tame(mix(u_color2, u_color1, smoothstep(0.15, 0.85, k)), 0.60 + 0.12 * k,
                          mix(0.240, 0.045, pow(k, 0.7)), 0.42);
    }

    // Bass moves the nearest sheets, treble the farthest.
    v_liftA = vec4(u_bands[1].z, u_bands[1].x, u_bands[0].w, u_bands[0].z);
    v_liftB = vec2(u_bands[0].y, u_bands[0].x);
    v_disc = vec3(0.30 + 0.05 * sin(u_flow * 0.021), 0.155 + 0.02 * sin(u_flow * 0.017), 0.135 + 0.010 * u_bands[0].x);
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
