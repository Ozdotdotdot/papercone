#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;
uniform vec3 u_color1, u_color2;

out vec2 v_p;
out vec2 v_uvc;
flat out vec4 v_k0; // (a_t_turns, b_t_turns, ph_t, lift)
flat out vec4 v_k1; // (lip_lo, lip_inv, (0.30*mid + 0.80)*0.625, face_k)
flat out vec4 v_k2; // (lip_k, weave_k, 0, 0)
flat out vec3 v_warp;
flat out vec3 v_dw;   // weft - warp
flat out vec3 v_base;

void main() {
    const float INV_2PI = 0.15915494309;
    vec2 pos = a_pos + u_jitter;
    float swell = 0.76 * u_bass + 0.24 * u_beat;
    float aspect = u_resolution.x / u_resolution.y;
    v_uvc = pos * 0.5;
    v_p = vec2(v_uvc.x * aspect, v_uvc.y) * (1.0 - 0.03 * swell);

    float t = u_time;
    float lip_lo = 0.56 - 0.14 * swell;
    v_k0 = vec4(-0.22 * t * INV_2PI, (0.16 * t + 0.18 * u_mid) * INV_2PI, -0.26 * t + 0.24 * swell, 2.45 + 0.22 * swell);
    v_k1 = vec4(lip_lo, 1.0 / (0.96 - lip_lo), (0.30 * u_mid + 0.80) * 0.625, 0.84 + 0.24 * u_energy);
    v_k2 = vec4(0.20 + 0.39 * swell, 0.16 + 0.49 * u_high + 0.36 * u_flux, 0.0, 0.0);

    vec3 warp = 0.79 * u_color1 + vec3(0.024, 0.085, 0.14);
    vec3 weft = 0.79 * u_color2 + vec3(0.15, 0.055, 0.035);
    v_warp = warp;
    v_dw = weft - warp;
    v_base = vec3(0.012, 0.021, 0.040) + 0.08 * warp;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
