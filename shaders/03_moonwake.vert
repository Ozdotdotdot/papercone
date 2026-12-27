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
flat out vec3 v_moon, v_sky, v_sea, v_cloud, v_lampL, v_lampR;
flat out vec4 v_halo; // three halo radii, star brightness

// Set saturation, then fix the brightness, so mixes stay clean and no album cover can light up the room.
vec3 tame(vec3 c, float sat, float luma, float peak) {
    float hi = max(max(c.r, c.g), max(c.b, 0.02));
    float lo = min(c.r, min(c.g, c.b));
    c = hi - (hi - c) * min(sat / max((hi - lo) / hi, 0.04), 3.0);
    return c * min(luma / max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.02), peak / hi);
}

// Yellow turns to olive when darkened, so lean it toward night blue first.
vec3 dusk(vec3 c) {
    return mix(c, vec3(0.15, 0.19, 0.36), 0.75 * clamp((min(c.r, c.g) - c.b) * 2.5, 0.0, 1.0));
}

void main() {
    vec2 pos = a_pos + u_jitter;
    v_p = pos * 0.5 * vec2(u_resolution.x / u_resolution.y, 1.0);
    v_px = (pos * 0.5 + 0.5) * u_resolution;
    v_moon = tame(mix(u_color2, vec3(0.95, 0.74, 0.52), 0.55), 0.46, 0.50, 0.72) * (0.92 + 0.08 * u_level);
    v_sky = tame(mix(dusk(u_color1), vec3(0.16, 0.20, 0.40), 0.25), 0.68, 0.125, 0.32);
    v_sea = v_sky * 0.55;
    v_cloud = tame(mix(dusk(u_color1), dusk(u_color2), 0.45), 0.50, 0.20, 0.36);
    // Two lanterns on the shore, one per speaker, the colour of the lamps in the room
    vec4 now = textureLod(u_history, vec2(u_head - 0.01, 0.5), 0.0);
    vec3 lamp = vec3(0.92, 0.57, 0.22); // deep amber: a TV looks far bluer than real lamps
    v_lampL = lamp * (0.42 + 0.50 * now.r);
    v_lampR = lamp * (0.42 + 0.50 * now.g);
    float bass = u_bands[0].x;
    v_halo = vec4(0.034, 0.080, 0.138, 0.0) + vec4(0.012, 0.022, 0.034, 0.0) * bass;
    v_halo.w = 0.16 + 0.44 * u_bands[1].w;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
