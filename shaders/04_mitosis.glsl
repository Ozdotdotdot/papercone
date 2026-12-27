#version 300 es
// TITLE: Mitosis
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// Six cells of layered paper drift, touch, fuse and part. When two meet, their bands join and run around
// both. Every beat starts at the lit nucleus of each cell and rolls outward; each side hears its own speaker.
precision highp float;

uniform float u_flow, u_head;
uniform sampler2D u_history;
uniform vec2 u_resolution;

in vec4 v_pos;
flat in vec4 v_cell[3];
flat in vec3 v_ink[5];
flat in vec3 v_night, v_core;
flat in float v_reach;
out vec4 fragColor;

const float BAND = 0.052;  // width of one band in screen heights
const float SOFT = 17.0;   // how readily cells fuse: lower fuses from farther away
const float TRAVEL = 0.26; // speed of sound, in screen heights per second

void main() {
    vec2 p = v_pos.xy, v_px = v_pos.zw;
    float px = 1.5 / u_resolution.y;
    vec2 q = p + 0.020 * sin(p.yx * vec2(8.0, 6.5) + vec2(u_flow * 0.10, 1.7 - u_flow * 0.08));

    // Distance to the nearest nucleus, blended where cells are close so their outlines melt together
    float sum = 0.0;
    for (int i = 0; i < 3; i++) {
        vec4 d = q.xyxy - v_cell[i];
        vec2 r = sqrt(vec2(dot(d.xy, d.xy), dot(d.zw, d.zw)));
        vec2 w = exp2(-r * SOFT);
        sum += w.x + w.y;
    }
    float r = -log2(sum) / SOFT;

    vec4 h = texture(u_history, vec2(u_head - max(r, 0.0) / TRAVEL * 0.125, 0.5));
    float heard = 0.65 * mix(h.r, h.g, smoothstep(-0.30, 0.30, p.x)) + 0.35 * h.b;

    float s = r / BAND - u_flow * 0.055 - heard * 0.50;
    float ring = floor(s);
    float f = s - ring;
    vec3 ink = v_ink[int(mod(ring, 5.0))];
    vec3 next = v_ink[int(mod(ring + 1.0, 5.0))];
    float aa = clamp(fwidth(s) * 1.4, 0.004, 0.15);
    ink *= 1.0 - 0.44 * exp2(-f * 6.5);
    ink *= 1.0 + 0.16 * exp2((f - 1.0) * 9.0);
    ink = mix(ink, next * 0.56, smoothstep(1.0 - aa, 1.0, f));
    ink *= 0.76 + 0.42 * heard;

    // Lamplit nucleus on top, dark table underneath
    float nucleus = r - (0.030 + 0.022 * heard);
    ink *= 1.0 - 0.50 * exp2(-max(nucleus, 0.0) * 90.0);
    ink = mix(v_core * (0.80 + 0.35 * heard), ink, smoothstep(-px, px, nucleus));

    float edge = r - v_reach;
    vec3 col = v_night * (1.0 - 0.60 * exp2(-max(edge, 0.0) * 26.0));
    col = mix(ink, col, smoothstep(-px, px, edge));

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
