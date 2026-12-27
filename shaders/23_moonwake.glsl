#version 300 es
// TITLE: Moonwake
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// A low moon over still water. The reflection is a spectrum: treble at the horizon, bass at your feet.
precision highp float;

uniform float u_flow;
uniform vec4 u_bands[2];
uniform vec2 u_resolution;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_moon, v_sky, v_sea;
out vec4 fragColor;

const float HORIZON = -0.05;
const float ROWS = 15.0;

void main() {
    float px = 1.2 / u_resolution.y;
    float h = v_p.y - HORIZON;

    vec3 sky = v_sky * (1.25 - 1.3 * h);
    float d = length(v_p - vec2(0.0, 0.155)) - 0.125;
    sky += v_moon * 0.07 * exp2(-max(d, 0.0) * 8.0);
    sky = mix(v_moon, sky, smoothstep(-px, px, d));

    // Rows of water get taller toward the viewer.
    float depth = clamp(-h / 0.45, 0.0, 1.0);
    float s = sqrt(depth) * ROWS;
    float row = floor(s);
    float near = (row + 0.5) / ROWS;
    float y0 = row / ROWS, y1 = (row + 1.0) / ROWS;
    float mid = 0.225 * (y0 * y0 + y1 * y1);
    float halfH = 0.225 * (y1 * y1 - y0 * y0) * 0.52;

    float pick = (1.0 - near) * 7.0;
    int lo = int(pick);
    int hi = min(lo + 1, 7);
    float a = lo < 4 ? u_bands[0][lo] : u_bands[1][lo - 4];
    float b = hi < 4 ? u_bands[0][hi] : u_bands[1][hi - 4];
    float band = mix(a, b, fract(pick));

    float sway = 0.030 * near * sin(u_flow * 0.23 + row * 1.9);
    float width = (0.055 + 0.10 * near) * (0.55 + 0.95 * band) * (0.80 + 0.20 * sin(u_flow * 0.17 + row * 2.7));
    vec2 q = vec2(max(abs(v_p.x - sway) - width, 0.0), -h - mid);
    float bar = length(q) - halfH;
    vec3 sea = v_sea * (1.15 - 0.75 * depth);
    sea = mix(v_moon * (0.82 - 0.42 * near), sea, smoothstep(-px, px, bar));

    vec3 col = h > 0.0 ? sky : sea;
    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
