#version 300 es
// TITLE: Two Speakers
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// Paper rings spread from where the speakers stand. The left fan follows the left channel and the
// right fan the right, and each beat can be watched travelling outward.
precision highp float;

uniform float u_flow, u_head;
uniform sampler2D u_history;
uniform vec2 u_resolution;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_ink[5];
flat in vec3 v_night;
flat in float v_reach;
out vec4 fragColor;

const float RING = 0.118;   // ring width in screen heights
const float TRAVEL = 0.42;  // speed of sound, in screen heights per second

// Where the speakers stand, in screen heights from the middle of the TV (its edges are at x = 0.889).
// Measured from a photo of the room: change these if the speakers move.
const vec2 LEFT = vec2(-1.50, -0.115), RIGHT = vec2(1.33, -0.115);
const float EDGE = 0.889;

// "near" is where the rings reach the screen, so sound appears there the moment it plays.
vec3 fan(float r, float near, float side) {
    vec4 h = texture(u_history, vec2(u_head - max(r - near, 0.0) / TRAVEL * 0.125, 0.5));
    float heard = mix(h.r, h.g, side) * 0.65 + h.b * 0.35;
    float s = r / RING - u_flow * 0.075 - heard * 0.36;
    float ring = floor(s);
    float f = s - ring;
    int i = int(mod(ring * (side > 0.5 ? 2.0 : 3.0), 5.0));
    int below = int(mod((ring + 1.0) * (side > 0.5 ? 2.0 : 3.0), 5.0));
    vec3 ink = v_ink[i];
    // Each ring lies on the next one out: a soft shadow just past its edge, a lit lip just inside it.
    ink *= 1.0 - 0.42 * exp2(-f * 9.0);
    ink *= 1.0 + 0.16 * exp2((f - 1.0) * 14.0);
    float aa = clamp(fwidth(s) * 1.4, 0.004, 0.08);
    ink = mix(ink, v_ink[below] * 0.58, smoothstep(1.0 - aa, 1.0, f));
    return ink * (0.74 + 0.40 * heard);
}

void main() {
    float px = 1.6 / u_resolution.y;
    float rl = length(v_p - LEFT);
    float rr = length(v_p - RIGHT);

    float edgeR = RIGHT.x + 0.08 + v_reach, edgeL = -LEFT.x - 0.07 + v_reach;
    float dr = rr - edgeR, dl = rl - edgeL;
    vec3 col = v_night * (1.0 - 0.45 * exp2(-max(dr, 0.0) * 22.0));
    col = mix(fan(rr, RIGHT.x - EDGE, 1.0), col, smoothstep(-px, 0.0, dr));
    col *= 1.0 - 0.55 * exp2(-max(dl, 0.0) * 20.0);
    col = mix(fan(rl, -LEFT.x - EDGE, 0.0), col, smoothstep(-px, 0.0, dl));

    // The room's two lamps, spilling in from either side.
    float lampL = exp2(-(v_p.x + 0.889) * 5.0), lampR = exp2((v_p.x - 0.889) * 5.0);
    col *= 0.80 + 0.42 * (lampL + lampR) * vec3(1.0, 0.86, 0.62);

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
