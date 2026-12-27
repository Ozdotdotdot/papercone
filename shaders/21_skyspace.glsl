#version 300 es
// TITLE: Skyspace
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// Nested windows of light, after James Turrell. Bass lights the outer room, treble the far opening.
precision highp float;

uniform vec2 u_resolution;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_wall[6];
flat in float v_open;
out vec4 fragColor;

void main() {
    // One rounded-rectangle distance, reused at every depth.
    vec2 q = v_p * vec2(0.62, 1.0);
    q *= q;
    float r = sqrt(sqrt(dot(q, q))) / v_open;
    float px = 1.2 / u_resolution.y;

    vec3 col = vec3(0.0);
    for (int i = 0; i < 6; i++) {
        float edge = 0.450 - 0.068 * float(i);
        // Each wall is lit by the opening inside it, so it is brightest at its inner lip.
        float fall = i == 5 ? 1.0 : exp2(-max(r - edge + 0.068, 0.0) * 15.0);
        float inside = i == 0 ? 1.0 : 1.0 - smoothstep(-px, px, r - edge);
        col = mix(col, v_wall[i] * (0.36 + 0.64 * fall), inside);
    }
    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
