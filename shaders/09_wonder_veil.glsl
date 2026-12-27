#version 300 es
// TITLE: Opalescent Veil
// AUTHOR: Muse Wonder
// CALM
// RENDER_MODE: cb4
precision highp float;

uniform sampler2D u_sincos;

in vec2 v_uv;
flat in vec4 v_h0;
flat in vec4 v_k0;
flat in vec4 v_k1;
flat in vec3 v_base;
flat in vec3 v_h1c;
flat in vec3 v_h2c;
flat in vec3 v_c1;
flat in vec3 v_c2;
flat in vec3 v_gold;
flat in vec3 v_blush;
out vec4 fragColor;

vec3 iridWarm(float f, vec3 a, vec3 b, vec3 gold, float w) {
    vec2 sc = texture(u_sincos, vec2(f, 0.5)).rg;
    float s = sc.x, c = sc.y;
    vec3 p = 0.55 + 0.45 * vec3(c, -0.5 * c - 0.8660254 * s, -0.5 * c + 0.8660254 * s);
    return mix(mix(p, mix(a, b, 0.5 + 0.5 * s), 0.46), gold, w);
}

void main() {
    vec2 uv = v_uv;
    float r2 = dot(uv, uv);
    float gH = v_k0.x, warm = v_k0.y, tT = v_k0.z;
    float gB = v_k1.x, gM = v_k1.y;

    // Obsidian base + 2 smooth Gaussian halos (native exp2 SFU)
    vec3 col = v_base + vec3(0.020, 0.012, 0.035) * exp2(r2 * -3.17393);
    vec2 dH = uv - v_h0.xy;
    col += v_h1c * exp2(dot(dH, dH) * -4.47235);
    dH = uv - v_h0.zw;
    col += v_h2c * exp2(dot(dH, dH) * -5.48224);

    // Smooth time-only silk warp
    vec2 p = uv;
    p.x += 0.12 * texture(u_sincos, vec2(p.y * 0.3342254 + tT * 0.46, 0.5)).r;
    p.y += 0.095 * texture(u_sincos, vec2(p.x * 0.2705634 - tT * 0.38, 0.5)).r;
    vec2 q = mat2(0.929, -0.371, 0.371, 0.929) * p;

    // Far silk veil
    float w1 = 0.18 * texture(u_sincos, vec2(q.x * 0.2307747 + tT * 0.42, 0.5)).r;
    float d1 = q.y + 0.34 - w1;
    float b1 = exp2(d1 * d1 * -9.37752);
    float e1 = d1 - 0.055;
    float ee1 = exp2(e1 * e1 * -375.1007) * (0.20 * gH);
    vec3 v1 = mix(mix(v_c1, v_c2, 0.5 + 0.5 * texture(u_sincos, vec2(q.x * 0.16 + w1 * 0.55 + v_k1.z, 0.5)).r), v_gold, warm * 0.6);
    col += v1 * (b1 * (0.15 * gM) + 0.55 * ee1) + vec3(0.45, 0.441, 0.414) * ee1;

    // Middle mother-of-pearl veil
    float w2 = 0.15 * texture(u_sincos, vec2(q.x * 0.3103521 - tT * 0.55 + 0.1273240, 0.5)).r
             + 0.06 * texture(u_sincos, vec2(q.x * 0.6525353 + tT * 0.36, 0.5)).r;
    float d2 = q.y + 0.02 - w2;
    float d2sq = d2 * d2;
    float b2 = exp2(d2sq * -12.98426);
    float c2m = exp2(d2sq * -69.24936) * (0.22 * gM);
    vec3 v2 = iridWarm(q.x * 0.22 - w2 * 0.70 + 0.35 + v_k1.w, v_c2, v_c1, v_gold, warm);
    float e2 = d2 + 0.045;
    col += v2 * (b2 * (0.20 * gB) + 0.65 * c2m)
         + vec3(0.35) * c2m
         + vec3(0.98, 0.96, 1.0) * (exp2(e2 * e2 * -490.5163) * (0.32 * gH));

    // Front veil (crispest edge + specular glints)
    float w3 = 0.13 * texture(u_sincos, vec2(q.x * 0.4058451 + tT * 0.68 + 0.3819719, 0.5)).r
             + 0.05 * texture(u_sincos, vec2(q.x * 0.8276057 - tT * 0.44 + 0.0954930, 0.5)).r;
    float d3 = q.y - 0.32 - w3;
    float d3sq = d3 * d3;
    float b3 = exp2(d3sq * -15.86965);
    float c3h = exp2(d3sq * -89.44709) * (0.26 * gH);
    vec3 v3 = iridWarm(q.x * 0.28 + w3 * 0.80 + 0.68 + 1.5 * v_k1.z, v_c1, v_blush, v_gold, warm * 0.8);
    float e3 = d3 - 0.038;
    float gl = 1.0 - abs(texture(u_sincos, vec2(q.x * 4.1380285 + q.y * 2.7056340 + w3 * 3.5014087 - tT * 0.6, 0.5)).r);
    gl *= gl; gl *= gl * gl;
    col += v3 * (b3 * (0.22 * gB) + 0.60 * c3h)
         + vec3(0.40, 0.396, 0.380) * c3h
         + vec3(exp2(e3 * e3 * -605.9319) * (0.38 * gH))
         + vec3(0.95, 0.98, 1.0) * (gl * b3 * v_k0.w);

    col *= 1.0 - 0.42 * min(r2 * 0.62, 1.0);
    col = (col * 1.12) / (1.0 + col * 0.68);
    col *= 0.68; // dimmed for a dark room
    fragColor = vec4(col, 1.0);
}
