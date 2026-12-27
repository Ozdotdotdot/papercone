#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;
uniform vec3 u_color1, u_color2;
uniform sampler2D u_audio;

out vec2 v_uv;
out vec2 v_rp;
out vec3 v_a;          // pre-interpolated (a1, a2, a3)
out vec3 v_l;          // pre-interpolated (l1, l2, l3)
flat out vec4 v_c12;   // (d1_center.xy, d2_center.xy)
flat out vec4 v_s0;    // (t_turns, 0.55*u_mid, beam_k, gM)
flat out vec4 v_s1;    // (ar_k, web_k, dia_k, dc_k)
flat out vec2 v_s2;    // (hi_k0, hi_k1)
flat out vec3 v_c1;
flat out vec3 v_c2;
flat out vec3 v_gold;
flat out vec3 v_emer;
flat out vec3 v_deep;
flat out vec3 v_rimc;
flat out vec3 v_gridc;

void main() {
    vec2 pos = a_pos + u_jitter;
    float minRes = min(u_resolution.x, u_resolution.y);
    vec2 uv = (pos * 0.5 * u_resolution) / minRes;
    v_uv = uv;

    float t = u_time * 0.30;
    float ang = 0.18 * sin(t * 0.35);
    float ca = cos(ang), sa = sin(ang);
    v_rp = vec2(ca * uv.x + sa * uv.y, -sa * uv.x + ca * uv.y);

    vec3 aoff = vec3(0.34 * sin(t * 0.42), 0.30 * sin(t * 0.31 + 1.7), 0.26 * cos(t * 0.26 + 4.0));
    v_a = vec3(
        dot(uv, vec2(-0.44, 0.90)) - aoff.x,
        dot(uv, vec2( 0.92, 0.39)) - aoff.y,
        dot(uv, vec2(-0.86, 0.51)) - aoff.z
    );
    v_l = vec3(
        dot(uv, vec2(0.90,  0.44)),
        dot(uv, vec2(0.39, -0.92)),
        dot(uv, vec2(0.51,  0.86))
    );

    float spec = texture(u_audio, vec2(0.32, 0.25)).r;
    float gB = 0.55 + 0.70 * u_bass + 0.40 * u_beat + 0.30 * spec;
    float gM = 0.55 + 0.60 * u_mid + 0.30 * u_energy;
    float gH = 0.45 + 0.85 * u_high + 0.65 * u_flux;

    vec3 c1 = mix(vec3(0.04, 0.62, 0.74), u_color1, 0.60);
    vec3 c2 = mix(vec3(0.70, 0.30, 0.88), u_color2, 0.60);
    vec3 gold = mix(vec3(0.99, 0.63, 0.20), u_color2, 0.32);
    vec3 emer = mix(vec3(0.10, 0.90, 0.56), u_color1, 0.30);

    v_c12 = vec4(
        sin(t * 0.37) * 0.48, cos(t * 0.29) * 0.30,
        cos(t * 0.24 + 2.2) * 0.55, sin(t * 0.33 + 0.8) * 0.26
    );
    v_s0 = vec4(t * 0.15915494309, u_mid * 0.55, 0.16 + 0.20 * gB + 0.10 * u_energy, gM);
    v_s1 = vec4(0.14 + 0.26 * gB + 0.14 * spec, 0.05 + 0.11 * gM, 0.22 + 0.30 * gM + 0.16 * u_beat, 0.08 + 0.12 * gB);
    v_s2 = vec2(0.32 + 0.96 * gH, gH * 0.55);
    v_c1 = c1;
    v_c2 = c2;
    v_gold = gold;
    v_emer = emer;
    v_deep = vec3(0.007, 0.007, 0.024) + (c1 + c2) * 0.009;
    v_rimc = mix(c1, gold, 0.25) * (0.10 + 0.13 * gM);
    v_gridc = (c1 + c2) * 0.0175;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
