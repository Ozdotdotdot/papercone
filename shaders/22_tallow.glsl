#version 300 es
// TITLE: Tallow
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// A wide lava lamp. Seven lumps of wax rise, merge and sink; each swells with one band of the music.
precision highp float;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_blob[7];
flat in vec3 v_wax, v_hot, v_oil;
out vec4 fragColor;

void main() {
    float field = 0.0;
    vec2 grad = vec2(0.0);
    for (int i = 0; i < 7; i++) {
        vec2 d = v_p - v_blob[i].xy;
        float g = exp2(-dot(d, d) * v_blob[i].z);
        field += g;
        grad += d * (g * v_blob[i].z);
    }
    // Distance to the wax surface in screen heights, from the field and its slope.
    float slope = max(length(grad) * 1.386, 0.6);
    float d = (field - 0.5) / slope;

    float heat = clamp(0.5 - v_p.y, 0.0, 1.0);
    vec3 oil = v_oil * (0.55 + 0.90 * heat * heat);
    oil *= 1.0 - 0.30 * exp2(min(d, 0.0) * 30.0);
    vec3 wax = mix(v_wax, v_hot, heat * heat) * (0.86 + 0.14 * smoothstep(0.50, 1.0, field));
    vec3 col = mix(oil, wax, smoothstep(-0.0012, 0.0012, d));

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
