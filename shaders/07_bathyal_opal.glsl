#version 300 es
// TITLE: Bathyal Opal
// AUTHOR: GPT-6.2 Astra
// RENDER_MODE: cb4
precision highp float;

uniform sampler2D u_sincos;

in vec3 v_psub;
in vec3 v_aUV;
in vec3 v_bUV;
in vec3 v_pUV;
flat in vec4 v_k0;
flat in vec4 v_k1;
flat in vec3 v_lagoon;
flat in vec3 v_violet;
flat in vec3 v_amber;
out vec4 fragColor;

vec3 applySheet(
    vec3 col, float aU, float bU, float pU,
    vec2 axis, vec2 bend, vec2 curl,
    float cutOff, float depth, float kInv2Pi
) {
    vec2 scA = texture(u_sincos, vec2(aU, 0.5)).rg;
    vec2 scB = texture(u_sincos, vec2(bU, 0.5)).rg;
    vec2 scP = texture(u_sincos, vec2(pU + 0.44563384 * scA.x + 0.33422538 * scB.x, 0.5)).rg;
    float roll = scP.x, crown = scP.y;

    float cut = crown - cutOff;
    if (cut > -0.35) {
        vec2 slope = axis + (2.8 * scA.y) * bend + (2.1 * scB.y) * curl;
        float sr2 = dot(slope, slope) * roll * roll;
        float dist = cut * inversesqrt(1.0 + sr2);
        float lip = 1.0 / (1.0 + abs(dist) * 145.0);
        float foil = lip * lip;

        col += v_lagoon * (foil * v_k0.w * depth);

        float cover = clamp(0.5 + dist * v_k0.x, 0.0, 1.0);
        if (cover > 0.001) {
            float nz = inversesqrt(1.0 + 0.0144 * sr2);
            vec2 nxy = (0.12 * roll * nz) * slope;

            float tilt = dot(nxy, vec2(-0.52, 0.71)) + 0.47 * nz;
            float band = clamp(1.0 - 1.9 * abs(tilt - 0.47), 0.0, 1.0);
            band *= band;
            float pearl = clamp(1.0 - 9.0 * abs(tilt - 0.61), 0.0, 1.0);
            float facet = clamp(0.52 + 0.75 * nxy.x - 0.38 * nxy.y, 0.0, 1.0);

            vec3 face = mix(v_violet, v_lagoon, facet) * (0.08 + band * v_k1.x);
            float seam = texture(u_sincos, vec2(v_psub.z + kInv2Pi + dot(nxy, vec2(0.44563384, 0.25464791)), 0.5)).r
                       + 0.64 * roll + 0.18 * nxy.y;
            float split = abs(abs(seam) - 0.095);

            float width = 0.052 + 0.54 * (abs(slope.x) + abs(slope.y)) * abs(crown) * v_k1.w;
            float caustic = 0.052 * width / (width * width + split * split);
            float focus = (1.0 - facet) * (0.26 + 0.74 * crown);

            face += mix(v_amber, v_lagoon, 0.26 + 0.34 * facet) * (caustic * focus * v_k0.z);
            face += vec3(0.55, 0.90, 0.92) * (pearl * pearl * band * v_k0.y * (0.22 + 0.55 * facet));
            face += mix(v_amber, v_lagoon, facet) * (foil * (0.42 + 0.82 * facet) * v_k0.z);
            face += vec3(0.97, 0.85, 0.63) * (foil * foil * v_k1.y);

            col = mix(col, col * (0.09 + 0.23 * facet) + depth * face, cover);
        }
    }
    return col;
}

void main() {
    vec3 col = vec3(0.009, 0.018, 0.038);
    col = applySheet(col, v_aUV.x, v_bUV.x, v_pUV.x,
                     vec2( 2.9125, 13.3275), vec2(6.685, 2.38), vec2(-2.6925, 5.183),
                     0.461, 0.54, 0.05570423);
    col = applySheet(col, v_aUV.y, v_bUV.y, v_pUV.y,
                     vec2( 0.1000, 11.6400), vec2(5.560, 3.38), vec2(-3.3800, 4.408),
                     0.536, 0.73, 0.25464791);
    col = applySheet(col, v_aUV.z, v_bUV.z, v_pUV.z,
                     vec2(-2.7125,  9.9525), vec2(4.435, 4.38), vec2(-4.0675, 3.633),
                     0.611, 0.92, 0.45359159);

    col *= v_k1.z / (1.0 + 0.35 * dot(v_psub.xy, v_psub.xy));
    fragColor = vec4(col / (0.86 + 0.32 * col), 1.0);
}
