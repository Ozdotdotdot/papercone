#version 300 es
// TITLE: Moonwake
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// A low moon over still water, between two lanterns. Music leaves the horizon as light on the water and
// drifts toward you; each lantern follows its own speaker, and the stars follow the treble.
precision highp float;

uniform float u_flow, u_head;
uniform sampler2D u_history;
uniform vec2 u_resolution;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_moon, v_sky, v_sea, v_cloud, v_lampL, v_lampR;
flat in vec4 v_halo;
out vec4 fragColor;

const float HORIZON = -0.07;
const float ROWS = 15.0;
const vec2 MOON = vec2(0.0, 0.165);
const vec2 LAMP = vec2(0.655, -0.012);

float hash(vec2 p) {
    p = fract(p * vec2(0.1031, 0.1130));
    p += dot(p, p.yx + 33.33);
    return fract((p.x + p.y) * p.x * 41.7);
}

// A long flat-bottomed cloud: x runs along it, h is height above its base.
float cloud(vec2 p, float len, float tall, float seed) {
    float u = p.x / len;
    float body = max(1.0 - u * u, 0.0);
    float puffs = abs(sin(p.x * 11.0 + seed)) * 0.55 + abs(sin(p.x * 6.3 + seed * 2.0)) * 0.45;
    float top = tall * body * (0.35 + 0.95 * puffs);
    return max(max(p.y - top, -p.y - 0.22 * tall * body), 0.02 * (abs(u) - 0.98));
}

// Lit dashes on the water below a light at x = centre
float dashes(float x, float width, float halfH, float up) {
    return length(vec2(max(abs(x) - width, 0.0), up)) - halfH;
}

void main() {
    float px = 1.2 / u_resolution.y;
    float h = v_p.y - HORIZON;
    vec3 col;

    if (h > 0.0) {
        col = v_sky * (1.22 - 1.3 * h);

        // Stars, sparser near the horizon
        vec2 g = v_p * 17.0;
        vec2 cell = floor(g);
        float n = hash(cell + 7.0);
        vec2 at = vec2(0.25 + 0.5 * hash(cell + 31.0), 0.25 + 0.5 * hash(cell + 53.0));
        float star = 1.0 - smoothstep(0.018, 0.045, length(g - cell - at));
        float twinkle = 0.55 + 0.45 * sin(u_flow * (0.7 + n) + n * 60.0);
        col += v_moon * star * step(0.70, n) * v_halo.w * twinkle * smoothstep(0.06, 0.30, h);

        // Moon with three flat rings of haze that widen with the bass
        float d = length(v_p - MOON) - 0.118;
        vec3 haze = v_moon * 0.050;
        col += haze * (1.0 - smoothstep(-px, px, d - v_halo.z));
        col += haze * (1.0 - smoothstep(-px, px, d - v_halo.y));
        col += haze * (1.0 - smoothstep(-px, px, d - v_halo.x));
        vec3 face = v_moon * (1.0 - 0.10 * smoothstep(-px, px, 0.052 - length(v_p - MOON - vec2(-0.040, 0.030)))
                                  - 0.08 * smoothstep(-px, px, 0.030 - length(v_p - MOON - vec2(0.045, -0.020))));
        col = mix(face, col, smoothstep(-px, px, d));

        // Three clouds that sway in place. Only the tip of one ever brushes the moon.
        float c1 = cloud(v_p - vec2(-0.470 + 0.045 * sin(u_flow * 0.045), 0.115), 0.36, 0.044, 1.0);
        float c2 = cloud(v_p - vec2( 0.560 + 0.060 * sin(u_flow * 0.032 + 2.0), 0.255), 0.27, 0.036, 4.0);
        float c3 = cloud(v_p - vec2( 0.640 + 0.075 * sin(u_flow * 0.038 + 4.0), 0.060), 0.46, 0.034, 2.5);
        col = mix(v_cloud * 0.80, col, smoothstep(-px, px, c2));
        col = mix(v_cloud, col, smoothstep(-px, px, c1));
        col = mix(v_cloud * 0.85, col, smoothstep(-px, px, c3));

        // Headlands, one each side, with a lantern on the nearer slope
        float ax = abs(v_p.x);
        float back = 0.150 * smoothstep(0.36, 1.00, ax) + 0.010 * sin(v_p.x * 17.0) * smoothstep(0.40, 0.60, ax);
        float front = 0.100 * smoothstep(0.50, 0.98, ax + 0.05 * sign(v_p.x)) + 0.006 * sin(v_p.x * 23.0 + 1.0) * smoothstep(0.55, 0.70, ax);
        col = mix(v_sky * 0.50, col, smoothstep(-px, px, h - back));
        col = mix(v_sky * 0.24, col, smoothstep(-px, px, h - front));

        vec3 lamp = v_p.x < 0.0 ? v_lampL : v_lampR;
        float ld = length(vec2(ax, v_p.y) - LAMP);
        col += lamp * (0.20 * exp2(-ld * 26.0) + 0.09 * exp2(-ld * 7.0));
        col = mix(lamp * 1.08, col, smoothstep(-px, px, ld - 0.0095));
    } else {
        // Rows of water, taller toward the viewer, gliding toward the viewer
        float depth = clamp(-h / 0.43, 0.0, 1.0);
        float glide = u_flow * 0.16;
        float s = sqrt(depth) * ROWS - glide;
        float row = floor(s);
        float y0 = max(row + glide, 0.0) / ROWS, y1 = (row + 1.0 + glide) / ROWS;
        float near = (y0 + y1) * 0.5;
        float up = -h - 0.215 * (y0 * y0 + y1 * y1);
        float halfH = 0.215 * (y1 * y1 - y0 * y0) * 0.50;

        // The row carries the sound from when it left the horizon.
        vec4 heard = texture(u_history, vec2(u_head - near * 0.40, 0.5));
        float wob = sin(row * 2.7 + u_flow * 0.17);

        col = v_sea * (1.20 - 0.70 * depth);
        // Faint swell across the whole bay
        float sx = v_p.x * (5.0 - 2.4 * near) + row * 1.73;
        float swell = smoothstep(0.35, 0.40, sin(sx) * sin(sx * 0.37 + row));
        col *= 1.0 + 0.30 * swell * (1.0 - smoothstep(-px, px, abs(up) - halfH * 0.55));

        float ax = abs(v_p.x);
        vec3 lamp = v_p.x < 0.0 ? v_lampL : v_lampR;
        float side = v_p.x < 0.0 ? heard.r : heard.g;
        float lb = dashes(ax - LAMP.x + 0.012 * wob, (0.010 + 0.040 * near) * (0.35 + 1.3 * side), halfH * 0.72, up);
        col = mix(lamp * (0.66 - 0.50 * near), col, smoothstep(-px, px, lb));

        float width = (0.050 + 0.125 * near) * (0.38 + 1.25 * (heard.b * 0.5 + max(heard.r, heard.g) * 0.5)) * (0.88 + 0.12 * wob);
        float mb = dashes(v_p.x - 0.022 * near * wob, width, halfH, up);
        col = mix(v_moon * (0.86 - 0.40 * near), col, smoothstep(-px, px, mb));
    }

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
