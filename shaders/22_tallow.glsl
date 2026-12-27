#version 300 es
// TITLE: Tallow
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// A wide lava lamp cut from layered paper. Beats start in the hot heart of the wax and push outward
// through its layers; beads break off and climb.
precision highp float;

uniform float u_head;
uniform sampler2D u_history;
uniform vec2 u_resolution;

in vec4 v_pos;
flat in vec4 v_wax[4];
flat in vec4 v_size[2];
flat in vec4 v_far[2];
flat in vec4 v_farSize;
flat in vec3 v_oil, v_skin, v_flesh, v_core, v_heart;
out vec4 fragColor;

void main() {
    vec2 p = v_pos.xy, v_px = v_pos.zw;
    float field = 0.0;
    vec2 grad = vec2(0.0);
    for (int i = 0; i < 4; i++) {
        vec4 d = p.xyxy - v_wax[i];
        vec2 k = i < 2 ? (i == 0 ? v_size[0].xy : v_size[0].zw) : (i == 2 ? v_size[1].xy : v_size[1].zw);
        vec2 g = exp2(-vec2(dot(d.xy, d.xy), dot(d.zw, d.zw)) * k);
        field += g.x + g.y;
        g *= k;
        grad += d.xy * g.x + d.zw * g.y;
    }
    // Work in log space, where the layers of one lump are evenly spaced.
    float level = log2(max(field, 1e-4));
    float perUnit = 2.0 * length(grad) / max(field, 1e-4);
    float px = perUnit * 1.4 / u_resolution.y + 1e-4;

    float heat = clamp(0.5 - p.y, 0.0, 1.0);

    // Behind: big dim lumps, one flat tone each side of their edge
    vec4 f1 = p.xyxy - v_far[0], f2 = p.xyxy - v_far[1];
    vec4 far = exp2(-vec4(dot(f1.xy, f1.xy), dot(f1.zw, f1.zw), dot(f2.xy, f2.xy), dot(f2.zw, f2.zw)) * v_farSize);
    float farField = far.x + far.y + far.z + far.w;
    vec3 col = v_oil * (0.55 + 0.75 * heat);
    col = mix(col, mix(v_oil, v_skin, 0.22) * (0.95 + 0.55 * heat), smoothstep(0.560, 0.566, farField));
    col = mix(col, mix(v_oil, v_skin, 0.42) * (0.95 + 0.55 * heat), smoothstep(0.820, 0.826, farField));

    // Sound reaches the outer layers later than the heart.
    float wait = clamp(0.35 - level * 0.45, 0.0, 1.2);
    vec4 h = texture(u_history, vec2(u_head - wait * 0.125, 0.5));
    float push = 0.24 * (h.b * 0.6 + max(h.r, h.g) * 0.4) - 0.10;

    float skin = level + 1.00 + push * 0.5;
    float flesh = level + 0.62 + push;
    float core = level + 0.30 + push;
    float heart = level + 0.06 + push;
    float warm = 0.80 + 0.42 * heat;
    col *= 1.0 - 0.45 * exp2(min(skin, 0.0) * 3.2);
    col = mix(col, v_skin * warm, smoothstep(-px, px, skin));
    col = mix(col, v_flesh * warm * (1.0 - 0.18 * exp2(-max(flesh, 0.0) * 16.0)), smoothstep(-px, px, flesh));
    col = mix(col, v_core * warm * (1.0 - 0.18 * exp2(-max(core, 0.0) * 16.0)), smoothstep(-px, px, core));
    col = mix(col, v_heart * warm * (1.0 - 0.14 * exp2(-max(heart, 0.0) * 16.0)), smoothstep(-px, px, heart));

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
