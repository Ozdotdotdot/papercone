#version 300 es
// TITLE: Prismatic Glass Tides
// AUTHOR: Muse Wonder
// CALM
// RENDER_MODE: cb4
precision highp float;

uniform float u_bass, u_mid, u_high, u_energy, u_beat, u_flux;
uniform vec3 u_color1, u_color2;
uniform sampler2D u_sincos;

in vec2 v_uv;
in vec2 v_q0;
in vec2 v_pnd;
in vec2 v_p2b;
flat in vec4 v_l1;
flat in vec4 v_l2;
flat in vec4 v_b12;
out vec4 fragColor;

const float INV_2PI = 0.15915494309;
const mat2 R0 = mat2( 0.7109135, -0.7032794,  0.7032794,  0.7109135);
const mat2 R1 = mat2( 0.4356824, -0.9000999,  0.9000999,  0.4356824);
const mat2 R2 = mat2( 0.1105724, -0.9938681,  0.9938681,  0.1105724);
const mat2 M0 = R0;
const mat2 M1 = R1 * M0;
const mat2 M2 = R2 * M1;

void main() {
    float t = v_l2.w;
    float h = 0.0, caust = 0.0;
    vec2 grad = vec2(0.0);
    vec2 q = v_q0;

    // 3 exact rotated analytic waves using L1-cached u_sincos LUT
    {
        q = R0 * q;
        float sy = texture(u_sincos, vec2((q.y * 1.116 - t * 0.28) * INV_2PI, 0.5)).r;
        vec2 sc = texture(u_sincos, vec2((q.x * 1.55 + t * 0.42 + sy * 0.92) * INV_2PI, 0.5)).rg;
        float w = sc.x, cw = sc.y;
        h += 0.62 * w;
        float ridge = 1.0 - abs(w);
        float r2 = ridge * ridge;
        caust += r2 * ridge * 0.713;
        float dTot = (0.55 - 1.35 * r2 * (w >= 0.0 ? 1.0 : -1.0)) * cw * 0.961;
        grad += dTot * vec2(M0[0][0] - M0[0][1] * sy * 0.72, M0[1][0] - M0[1][1] * sy * 0.72);
        q += vec2(0.16 * w, -0.10 * cw);
    }
    {
        q = R1 * q;
        float sy = texture(u_sincos, vec2((q.y * 1.76328 - t * 0.33) * INV_2PI, 0.5)).r;
        vec2 sc = texture(u_sincos, vec2((q.x * 2.449 + t * 0.55 + sy * 0.92 + 1.37) * INV_2PI, 0.5)).rg;
        float w = sc.x, cw = sc.y;
        h += 0.3844 * w;
        float ridge = 1.0 - abs(w);
        float r2 = ridge * ridge;
        caust += r2 * ridge * 0.44206;
        float dTot = (0.55 - 1.35 * r2 * (w >= 0.0 ? 1.0 : -1.0)) * cw * 0.941396;
        grad += dTot * vec2(M1[0][0] - M1[0][1] * sy * 0.72, M1[1][0] - M1[1][1] * sy * 0.72);
        q += vec2(0.16 * w, -0.10 * cw);
    }
    {
        q = R2 * q;
        float sy = texture(u_sincos, vec2((q.y * 2.78598 - t * 0.38) * INV_2PI, 0.5)).r;
        vec2 sc = texture(u_sincos, vec2((q.x * 3.86942 + t * 0.68 + sy * 0.92 + 2.74) * INV_2PI, 0.5)).rg;
        float w = sc.x, cw = sc.y;
        h += 0.238328 * w;
        float ridge = 1.0 - abs(w);
        float r2 = ridge * ridge;
        caust += r2 * ridge * 0.27408;
        float dTot = (0.55 - 1.35 * r2 * (w >= 0.0 ? 1.0 : -1.0)) * cw * 0.922191;
        grad += dTot * vec2(M2[0][0] - M2[0][1] * sy * 0.72, M2[1][0] - M2[1][1] * sy * 0.72);
    }

    // Standing ripple
    float rP = max(length(v_pnd), 0.001);
    vec2 scRip = texture(u_sincos, vec2((rP * 6.8 - t * 1.35) * INV_2PI, 0.5)).rg;
    float ripEnv = exp2(rP * -1.65910) * 0.14;
    h += scRip.x * ripEnv * 3.0;
    grad += v_pnd * (6.8 * scRip.y * ripEnv / rP);

    float gLen2 = dot(grad, grad);
    vec3 n = vec3(-grad * 0.055, 1.0) * inversesqrt(gLen2 * 0.003025 + 1.0);
    float slope = min(sqrt(gLen2) * 0.14, 1.4);

    float dif1 = max(dot(n, v_l1.xyz), 0.0);
    float dif2 = max(dot(n, v_l2.xyz), 0.0);
    float omz = max(1.0 - n.z, 0.0);
    float fres = omz * omz;

    float r1 = max(2.0 * dif1 * n.z - v_l1.z, 0.0);
    float r2 = max(2.0 * dif2 * n.z - v_l2.z, 0.0);
    float spec1 = exp2((r1 - 1.0) * v_l1.w);
    float spec2 = exp2((r2 - 1.0) * (v_l1.w * 0.62));

    // Counter-drifting parallax caustic layer (2 crisp cross-diagonal LUT waves)
    vec2 p2 = v_p2b + n.xy * 0.55;
    float cwave = texture(u_sincos, vec2((p2.x * 3.1 + p2.y * 1.15 + t * 0.9) * INV_2PI, 0.5)).r
                + texture(u_sincos, vec2((p2.y * 3.6 - p2.x * 1.05 - t * 0.8) * INV_2PI, 0.5)).r;
    float ridge2 = clamp(1.0 - abs(cwave) * 0.52, 0.0, 1.0);
    float caust2 = ridge2 * ridge2; caust2 *= caust2;
    float caustic = min(caust * 0.72 + caust2 * 0.65, 1.6);

    vec2 uv = v_uv;
    float r = length(uv);
    float specC = u_bass * 0.6 + u_mid * 0.4;
    vec3 c1 = mix(vec3(0.05, 0.62, 0.72), u_color1, 0.62);
    vec3 c2 = mix(vec3(0.72, 0.28, 0.86), u_color2, 0.62);
    vec3 gold = mix(vec3(0.98, 0.62, 0.18), u_color2, 0.35);

    float film = h * 0.85 + fres * 1.7 + slope * 0.9 + u_mid * 0.85 + specC * 0.35;
    vec2 scF = texture(u_sincos, vec2(film * 0.42, 0.5)).rg;
    vec3 irid = 0.5 + 0.54 * vec3(scF.y, -0.5 * scF.y - 0.8660254 * scF.x, -0.5 * scF.y + 0.8660254 * scF.x);
    irid = mix(irid, mix(c1, c2, 0.5 + 0.5 * scF.x), 0.42);

    float bandPos = abs(fract(h * 1.15 + slope * 0.35 + t * 0.04) - 0.5);
    float band = clamp((0.44 - bandPos) * 11.765, 0.0, 1.0);
    float edge = clamp((0.49 - bandPos) * 28.571, 0.0, 1.0);

    float valley = clamp(0.5 - h * 0.55, 0.0, 1.0);
    float crest = 1.0 - valley;
    vec3 c12 = mix(c1, c2, crest);
    vec3 col = ((c1 + c2) * 0.0275 + vec3(0.006, 0.008, 0.018)) * (1.0 - valley * 0.45);
    col += c12 * ((dif1 * 0.30 + dif2 * 0.16) * (0.55 + 0.45 * u_energy));
    col += irid * (band * (0.20 + 0.30 * dif1 + 0.22 * u_energy + 0.12 * specC) * (0.65 + 0.35 * crest)
                 + edge * (0.38 * (0.5 + 0.6 * u_mid + 0.4 * u_beat))
                 + fres * (0.36 + 0.32 * u_energy) * (0.7 + 0.5 * dif2));
    col += mix(irid, gold, 0.28 + 0.30 * scF.x) * (caustic * (0.42 + 0.45 * u_bass + 0.30 * u_beat + 0.20 * specC) * (0.6 + 0.4 * dif1));

    float whiteSpec = spec1 * (0.30 + 0.75 * u_high + 0.55 * u_flux + 0.35 * u_beat)
                    + caust2 * caust2 * u_flux * (0.22 + 0.40 * u_high);
    col += vec3(0.93, 0.97, 1.0) * whiteSpec;
    col += (gold * 0.8 + 0.25) * (spec2 * (0.18 + 0.45 * u_flux + 0.30 * u_high));

    vec2 db1 = uv - v_b12.xy, db2 = uv - v_b12.zw;
    col += c1 * ((0.07 + 0.20 * u_bass + 0.16 * u_beat) / (1.0 + dot(db1, db1) * (3.4 - 1.0 * u_beat)));
    col += gold * ((0.04 + 0.10 * u_energy + 0.08 * specC) / (1.0 + dot(db2, db2) * 4.6));

    float vt = clamp((1.48 - r) * 0.79365, 0.0, 1.0);
    col *= 0.26 + 0.74 * (vt * vt * (3.0 - 2.0 * vt));
    col = col / (0.935 + col * 0.68);
    col *= 0.60; // dimmed for a dark room
    fragColor = vec4(col, 1.0);
}
