#version 300 es
// TITLE: Nocturne Prism
// AUTHOR: Muse Wonder
// CALM
// RENDER_MODE: cb4
precision highp float;

uniform sampler2D u_sincos;

in vec2 v_uv;
in vec2 v_rp;
in vec3 v_a;
in vec3 v_l;
flat in vec4 v_c12;
flat in vec4 v_s0;
flat in vec4 v_s1;
flat in vec2 v_s2;
flat in vec3 v_c1;
flat in vec3 v_c2;
flat in vec3 v_gold;
flat in vec3 v_emer;
flat in vec3 v_deep;
flat in vec3 v_rimc;
flat in vec3 v_gridc;
out vec4 fragColor;

void main() {
    vec2 p = v_uv;
    float tT = v_s0.x;
    float r = length(p);

    float e1 = exp2(v_l.x * v_l.x * -0.40395);
    float b1 = exp2(v_a.x * v_a.x * -31.73929) * e1;
    float b2 = exp2(v_a.y * v_a.y * -43.28085 + v_l.y * v_l.y * -0.49052);
    float b3 = exp2(v_a.z * v_a.z * -60.59319 + v_l.z * v_l.z * -0.60593);
    float beams = b1 + b2 + b3;
    float fr1 = exp2((v_a.x - 0.055) * (v_a.x - 0.055) * -129.84255) * e1;
    float fr2 = exp2((v_a.x + 0.055) * (v_a.x + 0.055) * -129.84255) * e1;

    float d1 = length(p - v_c12.xy);
    float d2 = length(p - v_c12.zw);
    float s1 = 1.0 - abs(texture(u_sincos, vec2(d1 * 3.3422538 - tT * 1.05, 0.5)).r);
    float s2 = 1.0 - abs(texture(u_sincos, vec2(d2 * 2.5464791 - tT * 0.82 + 0.2069014, 0.5)).r);
    float ar1 = s1 * s1 * s1 / (1.0 + d1 * 1.15);
    float ar2 = s2 * s2 * s2 / (1.0 + d2 * 1.30);

    float wsy = texture(u_sincos, vec2(p.y * 0.6047888 - tT * 0.55, 0.5)).r;
    float wsx = texture(u_sincos, vec2(p.x * 0.5092958 + tT * 0.42, 0.5)).r;
    float wv = texture(u_sincos, vec2(p.x * 0.8435212 + wsy * 0.2228169 - tT * 0.65, 0.5)).r
             + texture(u_sincos, vec2(p.y * 0.9867606 + wsx * 0.2228169 - tT * 0.50, 0.5)).r;
    float wr = clamp(1.0 - abs(wv) * 0.42, 0.0, 1.0);
    float web = wr * wr * wr;

    float ph = d1 * 1.35 - d2 * 0.90 + wv * 0.38 + beams * 0.85 + v_s0.y;
    vec2 scI = texture(u_sincos, vec2(ph * 0.38, 0.5)).rg;
    vec3 irid = 0.5 + 0.5 * vec3(scI.y, -0.5 * scI.y - 0.8660254 * scI.x, -0.5 * scI.y + 0.8660254 * scI.x);
    irid = mix(irid, mix(v_c1, v_c2, 0.5 + 0.5 * scI.x), 0.45);

    float fd = max(abs(p.x) - 1.34, abs(p.y) - 0.76);
    float inP = clamp((0.018 - fd) * 33.3333, 0.0, 1.0);
    float rim = clamp(1.0 - abs(fd + 0.012) * 33.3333, 0.0, 1.0);

    float sx = clamp(1.0 - abs(fract(p.x * 2.15 + 0.5) - 0.5) * 10.444, 0.0, 1.0);
    float sy = clamp(1.0 - abs(fract(p.y * 2.60 + 0.5) - 0.5) * 8.444, 0.0, 1.0);

    float dia = abs(v_rp.x) + abs(v_rp.y);
    vec3 pcol = mix(mix(v_c1, v_emer, 0.45), mix(v_c2, v_gold, 0.45), clamp(0.5 + v_rp.x * 1.6, 0.0, 1.0));

    vec3 col = mix(vec3(0.038, 0.041, 0.058), v_deep, inP);
    col += v_gridc * (max(sx, sy) * inP);
    col += v_rimc * rim;
    col += (v_c1 * b1 * 1.15 + v_c2 * b2 * 1.05 + v_gold * b3) * (inP * v_s0.z);
    col += (v_gold * fr1 * 0.20 + v_emer * fr2 * 0.16) * (inP * v_s0.w);
    col += mix(irid, v_gold, 0.30 + 0.25 * scI.x) * ((ar1 * 0.55 + ar2 * 0.45) * inP * v_s1.x);
    col += irid * (web * inP * v_s1.y * (0.75 + 0.55 * beams));
    col += pcol * (exp2(-abs(dia - 0.34) * 37.51007) * inP * v_s1.z);
    float dc = 1.0 / (1.0 + dia * dia * 9.0);
    col += (pcol * 0.65 + 0.35) * (dc * inP * v_s1.w);
    col += vec3(0.93, 0.97, 1.0) * (inP * (ar1 * ar2 * v_s2.x + web * beams * ar1 * v_s2.y));

    float vt = clamp((1.55 - r) * 0.76923, 0.0, 1.0);
    col *= 0.24 + 0.76 * (vt * vt * (3.0 - 2.0 * vt));
    col = col / (0.945 + col * 0.65);
    col *= 0.70; // dimmed for a dark room
    fragColor = vec4(col, 1.0);
}
