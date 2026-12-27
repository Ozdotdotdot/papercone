#version 300 es
precision highp float;
in vec2 a_pos;
uniform vec2 u_resolution;
uniform vec2 u_jitter;
uniform float u_bass, u_high, u_energy, u_flux, u_level, u_flow;
uniform vec3 u_color1, u_color2;

out vec2 v_flow_uv;    // pre-interpolated flow sincos U coordinates
out vec3 v_phase_base; // pre-interpolated KX_T*p.x + KY_T*p.y + ph_t
out vec2 v_aux;        // (fft_u, dot(p, vec2(0.53, 0.88)))
flat out vec4 v_k0;    // (unused, depth, norm_scale, core_px_scale)
flat out vec4 v_k1;    // (glint_a, glint_b, trans_base, core_k)
flat out vec3 v_jade;
flat out vec3 v_dv;

vec3 chroma(vec3 color) {
    return color - min(min(color.r, color.g), color.b);
}

void main() {
    const float INV_2PI = 0.15915494309;
    const vec3 KX_T = vec3(9.6, -6.3, 22.4) * INV_2PI;
    const vec3 KY_T = vec3(5.1, 12.6, -12.7) * INV_2PI;

    vec2 pos = a_pos + u_jitter;
    float aspect = u_resolution.x / u_resolution.y;
    vec2 p = vec2(pos.x * 0.5 * aspect, pos.y * 0.5);

    // Music sets how fast the current runs (u_flow), never where it is. Moving the phase with each beat
    // made the whole pattern lurch and snap back.
    float pressure = u_level;
    vec2 flow_t = u_flow * vec2(0.24, -0.19) * INV_2PI;
    vec3 ph_t = (u_flow * vec3(-0.48, 0.40, 0.66) + vec3(0.0, 1.6, -1.2)) * INV_2PI;

    v_flow_uv = vec2(
        dot(p, vec2(0.42971835, 0.68436625)) + flow_t.x,
        dot(p, vec2(-0.62070428, 0.41380285)) + flow_t.y
    );
    v_phase_base = KX_T * p.x + KY_T * p.y + ph_t;
    v_aux = vec2(0.25 + dot(p, vec2(0.16, 0.12)), dot(p, vec2(0.53, 0.88)));

    float pixelScale = min(1.0, 0.0012 * u_resolution.y);
    v_k0 = vec4(0.0, 0.96 + 0.14 * pressure, 4.4 + 0.25 * pressure, pixelScale);
    v_k1 = vec4(0.22 + 0.20 * u_high, 0.06 + 0.28 * u_flux, 0.75 + 0.30 * u_energy, 0.76 + 0.23 * u_bass);
    vec3 jade = vec3(0.027, 0.53, 0.38) + 0.30 * chroma(u_color1);
    vec3 violet = vec3(0.30, 0.10, 0.58) + 0.27 * chroma(u_color2);
    v_jade = jade;
    v_dv = violet - jade;
    gl_Position = vec4(a_pos, 0.0, 1.0);
}
