#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;

out vec2 v_uv;
out vec2 v_p;
flat out vec4 v_t0; // (t*0.35, t*0.45, t*0.59, t*0.73) * INV_2PI
flat out vec4 v_t1; // (t*0.87*INV_2PI, ripT_turns, ripEnvK, ampDecay)
flat out vec4 v_l1; // (l1.xyz, diff1_k)
flat out vec4 v_l2; // (l2.xyz, diff2_k)
flat out vec4 v_k0; // (caustic_k, spec1_k, spec2_k, halo_r)

void main() {
    const float INV_2PI = 0.15915494309;
    vec2 pos = a_pos + u_jitter;
    float minRes = min(u_resolution.x, u_resolution.y);
    vec2 uv = (pos * 0.5 * u_resolution) / minRes;
    v_uv = uv;

    float t = u_time * 0.55;
    float zoom = 1.55 - 0.12 * u_bass - 0.06 * u_beat;
    float ang = sin(t * 0.17) * 0.12;
    float ca = cos(ang), sa = sin(ang);
    vec2 zp = uv * zoom;
    v_p = vec2(ca * zp.x + sa * zp.y, -sa * zp.x + ca * zp.y);

    v_t0 = vec4(t * 0.35, t * 0.45, t * 0.59, t * 0.73) * INV_2PI;
    v_t1 = vec4(
        t * 0.87 * INV_2PI,
        (-t * 1.6 - u_bass * 2.4) * INV_2PI,
        0.14 + 0.24 * u_bass,
        0.56 + 0.05 * u_mid
    );
    v_l1 = vec4(normalize(vec3(sin(t * 0.31) * 0.8, cos(t * 0.23) * 0.7, 1.1)), 0.48 + 0.35 * u_energy);
    v_l2 = vec4(normalize(vec3(-cos(t * 0.27) * 0.9, sin(t * 0.19) * 0.6, 0.9)), 0.28 + 0.32 * u_mid);
    v_k0 = vec4(
        0.55 + 0.55 * u_bass,
        0.35 + 0.55 * u_high + 0.35 * u_beat,
        0.25 + 0.45 * u_flux,
        0.38 + 0.06 * u_bass
    );
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
