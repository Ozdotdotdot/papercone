#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;
uniform vec3 u_color1, u_color2;
uniform sampler2D u_audio;

out vec3 v_psub; // (p.x, p.y, subBase * INV_2PI)
out vec3 v_aUV;  // pre-interpolated scA lookup U for layers 0..2
out vec3 v_bUV;  // pre-interpolated scB lookup U for layers 0..2
out vec3 v_pUV;  // pre-interpolated scP base lookup U for layers 0..2
flat out vec4 v_k0; // (resY, lamp, inner, low_k)
flat out vec4 v_k1; // (mid_k, beat_k, energy_k, invResY)
flat out vec3 v_lagoon;
flat out vec3 v_violet;
flat out vec3 v_amber;

void main() {
    const float INV_2PI = 0.15915494309;
    vec2 pos = a_pos + u_jitter;
    float aspect = u_resolution.x / u_resolution.y;
    vec2 p = vec2(pos.x * 0.5 * aspect, pos.y * 0.5);
    float t = u_time * 0.12;

    v_psub = vec3(p, (dot(p, vec2(5.2, -8.4)) - 0.34 * t) * INV_2PI);

    // Exact linear phase bases for layers i = 0, 1, 2 (k = 0.35, 1.60, 2.85)
    v_aUV = vec3(
        (dot(p, vec2(6.685, 2.38)) + 0.378 + t * 0.292) * INV_2PI,
        (dot(p, vec2(5.560, 3.38)) + 1.728 + t * 0.442) * INV_2PI,
        (dot(p, vec2(4.435, 4.38)) + 3.078 + t * 0.592) * INV_2PI
    );
    v_bUV = vec3(
        (dot(p, vec2(-2.6925, 5.183)) - 0.2485 - t * 0.328) * INV_2PI,
        (dot(p, vec2(-3.3800, 4.408)) - 1.1360 - t * 0.428) * INV_2PI,
        (dot(p, vec2(-4.0675, 3.633)) - 2.0235 - t * 0.528) * INV_2PI
    );
    v_pUV = vec3(
        (dot(p, vec2( 2.9125, 13.3275)) + 0.6125 + 0.29 * t) * INV_2PI,
        (dot(p, vec2( 0.1000, 11.6400)) + 2.8000 + 0.29 * t) * INV_2PI,
        (dot(p, vec2(-2.7125,  9.9525)) + 4.9875 + 0.29 * t) * INV_2PI
    );

    float low = 0.5 * (texture(u_audio, vec2(2.0 / 64.0, 0.25)).r
                     + texture(u_audio, vec2(4.0 / 64.0, 0.25)).r);
    v_k0 = vec4(u_resolution.y, 0.76 + 0.70 * u_high + 0.42 * u_flux, 0.60 + 0.58 * u_bass + 0.32 * low, 0.09 + 0.10 * low);
    v_k1 = vec4(0.52 + 0.24 * u_mid, 0.20 + 0.65 * u_beat, 1.22 + 0.23 * u_energy, 1.0 / u_resolution.y);
    v_lagoon = vec3(0.014, 0.47, 0.41) + 0.38 * u_color1;
    v_violet = vec3(0.18, 0.055, 0.38) + 0.33 * u_color2;
    v_amber  = vec3(0.87, 0.42, 0.16) + 0.22 * u_color2;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
