#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform float u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux;
uniform vec3 u_color1, u_color2;

out vec2 v_p;
flat out vec4 v_k0; // (x_off, arc_t_turns, arc_amp, y_scale)
flat out vec4 v_k1; // (edge_k, lamp_off, flash, roll_e)
flat out vec4 v_k2; // (ember_k, 0, 0, 0)
flat out vec3 v_glass;
flat out vec3 v_fire;

void main() {
    float aspect = u_resolution.x / u_resolution.y;
    v_p = vec2(a_pos.x * 0.5 * aspect, a_pos.y * 0.5);
    float swell = 0.65 * u_bass + 0.35 * u_beat;
    float drift = sin(0.08 * u_time);
    v_k0 = vec4(
        0.05 * drift,
        (-0.14 * u_time + 0.14 * swell) * 0.15915494309,
        0.19 + 0.025 * u_bass,
        3.45 - 0.18 * swell
    );
    v_k1 = vec4(
        11.5 - 2.2 * swell,
        0.22 * drift + 0.08 * u_mid,
        0.56 + 0.46 * u_high + 0.42 * u_flux,
        0.15 + 0.12 * u_energy
    );
    v_k2 = vec4(0.37 + 0.40 * swell, 0.0, 0.0, 0.0);
    v_glass = vec3(0.050, 0.39, 0.45) + 0.45 * u_color1;
    v_fire = vec3(0.64, 0.27, 0.085) + 0.32 * u_color2;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
