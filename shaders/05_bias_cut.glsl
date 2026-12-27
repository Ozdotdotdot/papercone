#version 300 es
// TITLE: Bias Cut
// AUTHOR: GPT-6.2 Astra
// RENDER_MODE: direct
precision highp float;

uniform sampler2D u_sincos;

in vec2 v_p;
in vec2 v_uvc;
flat in vec4 v_k0;
flat in vec4 v_k1;
flat in vec4 v_k2;
flat in vec3 v_warp;
flat in vec3 v_dw;
flat in vec3 v_base;
out vec4 fragColor;

void main() {
    const float INV_2PI = 0.15915494309;
    vec2 scA = texture(u_sincos, vec2(dot(v_p, vec2(0.68436625, 0.27056340)) + v_k0.x, 0.5)).rg;
    vec2 scB = texture(u_sincos, vec2(dot(v_p, vec2(-0.33422538, 0.54112681)) + v_k0.y, 0.5)).rg;

    float lift = v_k0.w;
    float phase = dot(v_p, vec2(-7.0, 18.0)) + lift * scA.x + 2.6 * scB.x + v_k0.z;
    vec2 scP = texture(u_sincos, vec2(phase * INV_2PI, 0.5)).rg;
    float crest = scP.x;
    float roll = scP.y;

    vec2 slope = vec2(-7.0, 18.0) + (lift * scA.y) * vec2(4.3, 1.7) + (2.6 * scB.y) * vec2(-2.1, 3.4);
    vec2 nxy = (-0.093 * roll) * slope;
    float invL = inversesqrt(dot(nxy, nxy) + 1.0);
    float face = 0.5 + 0.5 * (dot(nxy, vec2(-0.36, 0.80)) + 0.48) * invL;
    float satin = max((dot(nxy, vec2(0.44, -0.72)) + 0.536) * invL, 0.0);
    float streak = satin * satin;
    streak *= streak;
    streak *= streak;

    float lt = clamp((crest - v_k1.x) * v_k1.y, 0.0, 1.0);
    float lip = lt * lt * (3.0 - 2.0 * lt);

    float grain = 0.5 + 0.5 * texture(u_sincos, vec2(phase * 1.75070437 + scA.y * 0.13528170, 0.5)).g;
    float shineAmt = 0.38 * streak + grain * grain * streak * v_k2.y;

    float dt = clamp(0.40 * scB.y - 0.30 * scA.y + v_k1.z, 0.0, 1.0);
    float dye = dt * dt * (3.0 - 2.0 * dt);

    vec3 silk = v_warp + v_dw * dye;
    vec3 weft = v_warp + v_dw;
    vec3 col = v_base
             + silk * (face * face * v_k1.w + 0.54 * shineAmt)
             + weft * (lip * v_k2.x * (0.60 + 0.40 * dye))
             + vec3(0.32, 0.37, 0.40) * shineAmt;
    col *= 1.03 - 0.24 * dot(v_uvc, v_uvc);
    col /= 0.89 + 0.43 * col;
    fragColor = vec4(col, 1.0);
}
