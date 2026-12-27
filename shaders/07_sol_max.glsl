#version 300 es
// TITLE: Nacre Current
// AUTHOR: GPT-6.2 Sol
// RENDER_MODE: cb2
precision highp float;

uniform sampler2D u_audio;
uniform sampler2D u_sincos;

in vec2 v_flow_uv;
in vec3 v_phase_base;
in vec2 v_aux;
flat in vec4 v_k0;
flat in vec4 v_k1;
flat in vec3 v_jade;
flat in vec3 v_dv;
out vec4 fragColor;

const vec3 KX = vec3(9.6, -6.3, 22.4);
const vec3 KY = vec3(5.1, 12.6, -12.7);
const vec3 AMPLITUDE = vec3(0.0118, 0.0061, 0.00135);
const vec3 SLOPE_X = AMPLITUDE * KX;
const vec3 SLOPE_Y = AMPLITUDE * KY;
const vec3 TRACE = SLOPE_X * KX + SLOPE_Y * KY;
const vec3 CROSS_K = KX * KY.yzx - KY * KX.yzx;
const vec3 AREA = AMPLITUDE * AMPLITUDE.yzx * CROSS_K * CROSS_K;
const vec3 KX_F = KX * (0.15915494309 * 0.19);
const vec3 KY_F = KY * (0.15915494309 * 0.164);

float invSmooth(float a, float invSpan, float x) {
    float t = clamp((x - a) * invSpan, 0.0, 1.0);
    return 1.0 - t * t * (3.0 - 2.0 * t);
}

void main() {
    float fft = texture(u_audio, vec2(v_aux.x, 0.25)).r;

    vec2 flow = vec2(
        texture(u_sincos, vec2(v_flow_uv.x, 0.5)).r,
        texture(u_sincos, vec2(v_flow_uv.y, 0.5)).r
    );

    vec3 phaseT = v_phase_base + KX_F * flow.x + KY_F * flow.y;
    vec2 sc0 = texture(u_sincos, vec2(phaseT.x, 0.5)).rg;
    vec2 sc1 = texture(u_sincos, vec2(phaseT.y, 0.5)).rg;
    vec2 sc2 = texture(u_sincos, vec2(phaseT.z, 0.5)).rg;

    float c2 = sc2.y;
    vec3 crest = vec3(sc0.y, sc1.y, c2 + 0.32 * (2.0 * c2 * c2 - 1.0));
    vec3 flank = vec3(sc0.x, sc1.x, sc2.x * (1.0 + 0.32 * c2));

    float trace = dot(crest, TRACE);
    float area = dot(crest * crest.yzx, AREA);
    float depth = v_k0.y;
    float scaledArea = depth * area;
    float fold = 1.0 - depth * (trace - scaledArea);
    float dispersion = 2.0 * scaledArea - trace;
    float innerFold = 1.0 - 0.64 * trace + 0.4096 * area;
    float softFocus = max(0.0, 1.0 - 0.72 * innerFold * innerFold);
    softFocus *= softFocus;
    float innerGlow = softFocus * softFocus;
    innerGlow *= innerGlow;

    float halo = invSmooth(0.035, 1.574803, abs(fold + 0.095 * dispersion));
    float fringe = invSmooth(0.024, 3.906250, abs(fold - 0.078 * dispersion));
    float core = invSmooth(0.010, 6.329114, abs(fold) * v_k0.w);

    vec2 slope = vec2(dot(flank, SLOPE_X), dot(flank, SLOPE_Y));
    vec2 normalXY = slope * v_k0.z;
    float pearl = max(0.0, (0.828 + dot(normalXY, vec2(-0.43, 0.36))) * inversesqrt(1.0 + dot(normalXY, normalXY)));
    pearl *= pearl; pearl *= pearl; pearl *= pearl; pearl *= pearl;
    float glint = pearl * (v_k1.x + pearl * v_k1.y);

    float rayDot = v_aux.y + dot(flow, vec2(0.1007, 0.39432)) - depth * dot(slope, vec2(0.53, 0.88));
    float wash = invSmooth(0.02, 1.851852, abs(rayDot));

    float dye = 0.50 + 0.32 * flow.y + 0.18 * crest.x;
    float body = 0.35 + dot(crest, vec3(0.106, 0.070, 0.024)) + 0.25 * softFocus + 0.28 * wash;
    float transmission = body * (v_k1.z + 0.16 * fft);

    vec3 col = vec3(0.012, 0.020, 0.050);
    col += (v_jade + v_dv * dye) * transmission;
    col += vec3(0.10, 0.32, 0.37) * (innerGlow * (0.52 + 0.46 * wash));
    col += vec3(0.055, 0.39, 0.43) * (halo * (0.47 + 0.55 * wash));
    col += vec3(0.32, 0.14, 0.065) * (fringe * (0.58 + 0.42 * dye));
    col += (vec3(0.45, 1.02, 0.87) + vec3(0.55, -0.28, 0.28) * dye) * (core * v_k1.w);
    col += vec3(0.60, 0.78, 0.95) * glint;

    col /= 0.87 + 0.81 * max(max(col.r, col.g), col.b);
    fragColor = vec4(col, 1.0);
}
