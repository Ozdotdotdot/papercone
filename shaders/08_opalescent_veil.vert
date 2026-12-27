#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;
uniform vec3 u_color1, u_color2;
uniform sampler2D u_audio;

out vec2 v_uv;
flat out vec4 v_h0;    // (h1.xy, h2.xy)
flat out vec4 v_k0;    // (gH, warm, t_turns, gl_amp)
flat out vec4 v_k1;    // (gB, gM, 0.08*u_mid, 0.10*u_mid)
flat out vec3 v_base;
flat out vec3 v_h1c;
flat out vec3 v_h2c;
flat out vec3 v_c1;
flat out vec3 v_c2;
flat out vec3 v_gold;
flat out vec3 v_blush;

void main() {
    vec2 pos = a_pos + u_jitter;
    float minRes = min(u_resolution.x, u_resolution.y);
    v_uv = (pos * 0.5 * u_resolution) / minRes;

    float t = u_time * 0.32;
    float spec = texture(u_audio, vec2(0.24, 0.25)).r;
    float gB = 0.72 + 0.48 * u_bass + 0.30 * u_beat + 0.28 * spec;
    float gM = 0.75 + 0.38 * u_mid + 0.20 * u_energy;
    float gH = 0.60 + 0.85 * u_high + 0.70 * u_flux + 0.30 * u_beat;
    float warm = clamp(0.16 * u_bass + 0.22 * u_flux + 0.10 * u_beat, 0.0, 0.38);

    vec3 c1 = mix(vec3(0.05, 0.62, 0.72), u_color1, 0.60);
    vec3 c2 = mix(vec3(0.72, 0.28, 0.86), u_color2, 0.60);
    vec3 gold = mix(vec3(0.98, 0.62, 0.20), u_color2, 0.30);
    vec3 blush = mix(vec3(0.98, 0.55, 0.68), u_color1, 0.28);

    v_h0 = vec4(
        sin(t * 0.52) * 0.52, cos(t * 0.37) * 0.30 - 0.05,
        cos(t * 0.41 + 2.2) * 0.58, sin(t * 0.48 + 1.1) * 0.32
    );
    v_k0 = vec4(gH, warm, t * 0.15915494309, 0.05 + 0.30 * u_high + 0.26 * u_flux);
    v_k1 = vec4(gB, gM, 0.08 * u_mid, 0.10 * u_mid);
    v_base = vec3(0.012, 0.009, 0.024) + (c1 + c2) * 0.0175;
    v_h1c = mix(c1, blush, 0.35) * (0.19 * gB);
    v_h2c = mix(c2, gold, 0.30) * (0.16 * gM);
    v_c1 = c1;
    v_c2 = c2;
    v_gold = gold;
    v_blush = blush;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
