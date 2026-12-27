#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;

out vec2 v_uv;
out vec2 v_q0;
out vec2 v_pnd;
out vec2 v_p2b;
flat out vec4 v_l1;  // (l1.xyz, shin * 1.442695)
flat out vec4 v_l2;  // (l2.xyz, t)
flat out vec4 v_b12; // (b1.xy, b2.xy)

void main() {
    vec2 pos = a_pos + u_jitter;
    float minRes = min(u_resolution.x, u_resolution.y);
    vec2 uv = (pos * 0.5 * u_resolution) / minRes;
    v_uv = uv;

    float t = u_time * 0.38;
    vec2 drift = vec2(t * 0.11, -t * 0.07) + 0.10 * vec2(sin(t * 0.31), cos(t * 0.24));
    float ang = 0.14 * sin(t * 0.19);
    float ca = cos(ang), sa = sin(ang);
    vec2 p0 = uv * 1.18 + drift;
    vec2 p = vec2(ca * p0.x + sa * p0.y, -sa * p0.x + ca * p0.y);
    v_q0 = p * 1.35;
    v_pnd = p - drift;
    v_p2b = uv * (1.85 - 0.10 * u_bass) - drift * 1.6;

    float shin = 46.0 + 70.0 * u_high + 30.0 * u_flux;
    v_l1 = vec4(normalize(vec3(sin(t * 0.36) * 0.75, 0.55 + 0.25 * cos(t * 0.27), 1.05)), shin * 1.442695);
    v_l2 = vec4(normalize(vec3(-0.65, cos(t * 0.29) * 0.70, 0.85)), t);
    v_b12 = vec4(
        sin(t * 0.43) * 0.38, cos(t * 0.31) * 0.26,
        cos(t * 0.27 + 2.1) * 0.46, sin(t * 0.38 + 1.2) * 0.30
    );
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
