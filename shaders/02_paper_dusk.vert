#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution, u_jitter;
uniform float u_level, u_flow, u_head;
uniform vec4 u_bands[2];
uniform vec3 u_color1, u_color2;
uniform sampler2D u_history;

out vec2 v_p;
out vec2 v_px;
flat out vec3 v_sky, v_sun, v_sheet[6];
flat out vec4 v_liftA;
flat out vec2 v_liftB;
flat out vec3 v_disc; // centre, radius
flat out vec3 v_cloud;
flat out vec3 v_puff[3]; // centre, size

// Set saturation, then fix the brightness, so mixes stay clean and no album cover can light up the room.
vec3 tame(vec3 c, float sat, float luma, float peak) {
    float hi = max(max(c.r, c.g), max(c.b, 0.02));
    float lo = min(c.r, min(c.g, c.b));
    c = hi - (hi - c) * min(sat / max((hi - lo) / hi, 0.04), 3.0);
    return c * min(luma / max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.02), peak / hi);
}

// Yellow turns to olive when darkened, so lean strong yellows toward another colour first.
vec3 lean(vec3 c, vec3 toward) {
    return mix(c, toward, 0.80 * clamp((min(c.r, c.g) - c.b - 0.15) * 3.0, 0.0, 1.0));
}

void main() {
    vec2 pos = a_pos + u_jitter;
    v_p = pos * 0.5 * vec2(u_resolution.x / u_resolution.y, 1.0);
    v_px = (pos * 0.5 + 0.5) * u_resolution;

    vec3 night = lean(u_color1, vec3(0.16, 0.22, 0.44));
    vec3 earth = lean(u_color2, vec3(0.70, 0.36, 0.17));
    vec3 light = lean(u_color2, vec3(0.95, 0.58, 0.26));
    // Blue or green mixed with orange goes grey, so on those covers the sun keeps mostly its own colour.
    float cool = 1.0 - smoothstep(-0.10, 0.35, u_color2.r - u_color2.b);

    v_sky = tame(mix(night, vec3(0.20, 0.24, 0.42), 0.25), 0.66, 0.17, 0.42);
    v_sun = tame(mix(light, vec3(0.92, 0.52, 0.30), 0.30 + 0.60 * cool), 0.62, 0.46, 0.72) * (0.88 + 0.12 * u_level);
    for (int i = 0; i < 6; i++) {
        float k = float(i) / 5.0;
        v_sheet[i] = tame(mix(earth, night, smoothstep(0.15, 0.85, k)), 0.60 + 0.12 * k,
                          mix(0.240, 0.045, pow(k, 0.7)), 0.42);
    }

    // Bass moves the nearest sheets, treble the farthest.
    v_liftA = vec4(u_bands[1].z, u_bands[1].x, u_bands[0].w, u_bands[0].z);
    v_liftB = vec2(u_bands[0].y, u_bands[0].x);
    v_disc = vec3(0.30 + 0.05 * sin(u_flow * 0.021), 0.155 + 0.02 * sin(u_flow * 0.017), 0.135 + 0.010 * u_bands[0].x);
    // Clouds: the left one breathes with the left speaker, the right one with the right.
    vec2 heard = vec2(0.0);
    for (int i = 0; i < 8; i++) heard += textureLod(u_history, vec2(u_head - (0.1 + 0.2 * float(i)) * 0.125, 0.5), 0.0).rg;
    heard *= 0.125;
    v_cloud = tame(mix(light, vec3(0.90, 0.74, 0.62), 0.50 + 0.40 * cool), 0.42, 0.37, 0.56);
    v_puff[0] = vec3(-0.520 + 0.050 * sin(u_flow * 0.030), 0.300 + 0.016 * heard.x, 0.190 * (0.94 + 0.16 * heard.x));
    v_puff[1] = vec3(-0.090 + 0.040 * sin(u_flow * 0.024 + 2.0), 0.395 + 0.010 * (heard.x + heard.y), 0.105 * (0.94 + 0.08 * (heard.x + heard.y)));
    v_puff[2] = vec3( 0.690 + 0.045 * sin(u_flow * 0.027 + 4.0), 0.335 + 0.016 * heard.y, 0.150 * (0.94 + 0.16 * heard.y));
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
