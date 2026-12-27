#version 300 es
// TITLE: Paper Dusk
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// FIXED_COLORS
// Six sheets of cut paper in front of a low sun. Each sheet rises with its own part of the music.
precision highp float;

uniform float u_flow;
uniform vec2 u_resolution;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_sky, v_sun, v_sheet[6];
flat in vec4 v_liftA;
flat in vec2 v_liftB;
flat in vec3 v_disc;
flat in vec3 v_cloud;
flat in vec3 v_puff[3];
out vec4 fragColor;

vec3 sheet(vec3 behind, vec3 paper, float base, float lift, float freq, float phase, float drift) {
    float x = v_p.x * freq + phase + u_flow * drift;
    float swell = sin(x);
    float edge = base + 0.052 * swell + 0.024 * sin(x * 2.17 + phase * 1.7) + lift * (0.066 + 0.045 * swell);
    float d = v_p.y - edge;
    // Above the edge: shadow on whatever is behind. Below it: this sheet, lit along its top.
    float over = clamp(d * u_resolution.y * 0.42 + 0.5, 0.0, 1.0);
    float near = exp2(-abs(d) * (d > 0.0 ? 46.0 : 16.0));
    return mix(paper * (1.0 + 0.22 * near), behind * (1.0 - 0.42 * near), over);
}

// A cut-paper cloud: a long low base with three shallow puffs on it.
vec3 cloud(vec3 behind, vec3 puff, float flip, float px) {
    vec2 q = (v_p - puff.xy) / puff.z;
    q.x *= flip;
    float d = length(vec2(max(abs(q.x) - 1.05, 0.0), q.y)) - 0.115;
    d = min(d, length(q - vec2(-0.22, -0.02)) - 0.42);
    d = min(d, length(q - vec2(0.36, -0.05)) - 0.32);
    d = min(d, length(q - vec2(-0.72, -0.04)) - 0.23);
    d = max(d, -q.y - 0.115);
    d *= puff.z;
    vec3 shaded = behind * (1.0 - 0.42 * exp2(-max(d, 0.0) * 46.0));
    return mix(v_cloud * (0.84 + 0.42 * clamp(q.y + 0.1, 0.0, 0.5)), shaded, smoothstep(-px, px, d));
}

void main() {
    float px = 1.2 / u_resolution.y;
    vec3 col = v_sky * (0.80 - 0.55 * v_p.y);
    float d = length(v_p - v_disc.xy) - v_disc.z;
    col += v_sun * 0.10 * exp2(-max(d, 0.0) * 9.0);
    col = mix(v_sun, col, smoothstep(-px, px, d));

    if (v_p.y > 0.20) {
        col = cloud(col, v_puff[1], -1.0, px);
        col = cloud(col, v_puff[0], 1.0, px);
        col = cloud(col, v_puff[2], -1.0, px);
    }

    col = sheet(col, v_sheet[0],  0.055, v_liftA.x, 2.3, 0.4,  0.010);
    if (v_p.y < 0.30) { // the nearer sheets never reach higher than this
        col = sheet(col, v_sheet[1], -0.045, v_liftA.y, 2.9, 2.1, -0.013);
        col = sheet(col, v_sheet[2], -0.145, v_liftA.z, 2.1, 4.4,  0.017);
        col = sheet(col, v_sheet[3], -0.245, v_liftA.w, 2.6, 0.9, -0.021);
        col = sheet(col, v_sheet[4], -0.350, v_liftB.x, 1.9, 3.3,  0.026);
        col = sheet(col, v_sheet[5], -0.465, v_liftB.y, 1.6, 5.2, -0.032);
    }

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
