#version 300 es
// TITLE: Bioluminescent Caustics
// AUTHOR: Gemini 4 Neon
// RENDER_MODE: cb4
precision highp float;

uniform float u_time, u_beat;
uniform vec3 u_color1, u_color2;
uniform sampler2D u_audio;
uniform sampler2D u_sincos;

in vec2 v_uv;
in vec2 v_p;
flat in vec4 v_t0;
flat in vec4 v_t1;
flat in vec4 v_l1;
flat in vec4 v_l2;
flat in vec4 v_k0;
out vec4 fragColor;

const float INV_2PI = 0.15915494309;
const mat2 R0 = mat2( 0.7518398, -0.6593458,  0.6593458,  0.7518398);
const mat2 R1 = mat2( 0.5148188, -0.8572990,  0.8572990,  0.5148188);
const mat2 R2 = mat2( 0.2287528, -0.9734845,  0.9734845,  0.2287528);
const mat2 R3 = mat2(-0.0791209, -0.9968650,  0.9968650, -0.0791209);
const mat2 M0 = R0;
const mat2 M1 = R1 * M0;
const mat2 M2 = R2 * M1;
const mat2 M3 = R3 * M2;

void main() {
    float r = length(v_uv);
    float spec = texture(u_audio, vec2(clamp(r * 0.65, 0.02, 0.95), 0.25)).r;

    float h = 0.0;
    vec2 grad = vec2(0.0);
    vec2 q = v_p;
    float amp = 0.52;
    float ad = v_t1.w;

    // Exact 4 original octaves using L1-cached u_sincos LUT (bit-faithful to original!)
    {
        q = R0 * q;
        vec2 scY = texture(u_sincos, vec2(q.y * 0.2100845 - v_t0.x, 0.5)).rg;
        vec2 scA = texture(u_sincos, vec2(q.x * 0.2626057 + v_t0.y + scY.y * INV_2PI, 0.5)).rg;
        float ridge = 1.0 - abs(scA.x);
        h += ridge * ridge * amp;
        float dRd = -2.0 * ridge * (scA.x >= 0.0 ? 1.0 : -1.0) * scA.y * (amp * 1.65);
        vec2 gL = vec2(dRd, -dRd * scY.x * 0.8);
        grad += vec2(M0[0][0]*gL.x + M0[0][1]*gL.y, M0[1][0]*gL.x + M0[1][1]*gL.y);
        float cqx = texture(u_sincos, vec2(q.x * 0.1838240, 0.5)).g;
        q += vec2(0.18 * scA.x, -0.14 * cqx);
        amp *= ad;
    }
    {
        q = R1 * q;
        vec2 scY = texture(u_sincos, vec2(q.y * 0.3403369 - v_t0.x, 0.5)).rg;
        vec2 scA = texture(u_sincos, vec2(q.x * 0.4254212 + v_t0.z + scY.y * INV_2PI, 0.5)).rg;
        float ridge = 1.0 - abs(scA.x);
        h += ridge * ridge * amp;
        float dRd = -2.0 * ridge * (scA.x >= 0.0 ? 1.0 : -1.0) * scA.y * (amp * 2.673);
        vec2 gL = vec2(dRd, -dRd * scY.x * 0.8);
        grad += vec2(M1[0][0]*gL.x + M1[0][1]*gL.y, M1[1][0]*gL.x + M1[1][1]*gL.y);
        float cqx = texture(u_sincos, vec2(q.x * 0.2977948, 0.5)).g;
        q += vec2(0.18 * scA.x, -0.14 * cqx);
        amp *= ad;
    }
    {
        q = R2 * q;
        vec2 scY = texture(u_sincos, vec2(q.y * 0.5513458 - v_t0.x, 0.5)).rg;
        vec2 scA = texture(u_sincos, vec2(q.x * 0.6891823 + v_t0.w + scY.y * INV_2PI, 0.5)).rg;
        float ridge = 1.0 - abs(scA.x);
        h += ridge * ridge * amp;
        float dRd = -2.0 * ridge * (scA.x >= 0.0 ? 1.0 : -1.0) * scA.y * (amp * 4.33026);
        vec2 gL = vec2(dRd, -dRd * scY.x * 0.8);
        grad += vec2(M2[0][0]*gL.x + M2[0][1]*gL.y, M2[1][0]*gL.x + M2[1][1]*gL.y);
        float cqx = texture(u_sincos, vec2(q.x * 0.4824276, 0.5)).g;
        q += vec2(0.18 * scA.x, -0.14 * cqx);
        amp *= ad;
    }
    {
        q = R3 * q;
        vec2 scY = texture(u_sincos, vec2(q.y * 0.8931803 - v_t0.x, 0.5)).rg;
        vec2 scA = texture(u_sincos, vec2(q.x * 1.1164753 + v_t1.x + scY.y * INV_2PI, 0.5)).rg;
        float ridge = 1.0 - abs(scA.x);
        h += ridge * ridge * amp;
        float dRd = -2.0 * ridge * (scA.x >= 0.0 ? 1.0 : -1.0) * scA.y * (amp * 7.0150212);
        vec2 gL = vec2(dRd, -dRd * scY.x * 0.8);
        grad += vec2(M3[0][0]*gL.x + M3[0][1]*gL.y, M3[1][0]*gL.x + M3[1][1]*gL.y);
    }

    float rP = max(length(v_p), 0.001);
    vec2 scRip = texture(u_sincos, vec2(rP * 1.1936621 + v_t1.y, 0.5)).rg;
    float ripEnv = exp2(rP * -1.8033688) * v_t1.z;
    h += scRip.x * ripEnv;
    grad += v_p * ((7.5 * scRip.y - 1.25 * scRip.x) * (ripEnv / rP));

    vec3 n = vec3(-grad, 1.85) * inversesqrt(dot(grad, grad) + 3.4225);

    float diff1 = max(dot(n, v_l1.xyz), 0.0);
    float diff2 = max(dot(n, v_l2.xyz), 0.0);
    float r1 = max(2.0 * diff1 * n.z - v_l1.z, 0.0);
    float r1_2 = r1 * r1; float r1_4 = r1_2 * r1_2; float r1_8 = r1_4 * r1_4;
    float spec1 = r1_8 * r1_8 * r1_4 * r1_2;

    float r2 = max(2.0 * diff2 * n.z - v_l2.z, 0.0);
    float r2_2 = r2 * r2; float r2_4 = r2_2 * r2_2; float r2_8 = r2_4 * r2_4; float r2_16 = r2_8 * r2_8;
    float spec2 = r2_16 * r2_16 * r2_4;

    float ch = clamp(h * 0.78, 0.0, 1.0);
    float caustic = ch * ch * sqrt(ch + 0.0001);

    vec3 c1 = mix(vec3(0.08, 0.38, 0.56), u_color1, 0.72);
    vec3 c2 = mix(vec3(0.85, 0.42, 0.28), u_color2, 0.72);
    float mixT = 0.5 + 0.4 * texture(u_sincos, vec2((u_time * 0.22 + r * 2.0) * INV_2PI, 0.5)).r;

    vec3 col = mix(c1 * 0.08, vec3(0.015, 0.02, 0.035), 0.65);
    col += c1 * (diff1 * v_l1.w) + c2 * (diff2 * v_l2.w);
    col += mix(c1, c2, mixT) * (caustic * (v_k0.x + 0.35 * spec));
    col += mix(vec3(0.85, 0.95, 1.0), c2 + 0.35, 0.45) * (spec1 * v_k0.y);
    col += (c2 * 0.8 + 0.2) * (spec2 * v_k0.z);

    float halo = exp2(-abs(r - (v_k0.w + 0.04 * spec)) * 25.96851);
    col += mix(c1, c2, 0.6) * (halo * (0.12 + 0.28 * u_beat + 0.18 * spec));

    float vt = clamp((1.38 - r) * 0.862069, 0.0, 1.0);
    col *= 0.28 + 0.72 * (vt * vt * (3.0 - 2.0 * vt));
    col = col / (0.935 + col * 0.78);
    fragColor = vec4(col, 1.0);
}
