#version 300 es
// TITLE: Lacuna
// AUTHOR: GPT-6.2 Astra
precision highp float;

uniform sampler2D u_sincos;

in vec2 v_p;
flat in vec4 v_k0;
flat in vec4 v_k1;
flat in vec4 v_k2;
flat in vec3 v_glass;
flat in vec3 v_fire;
out vec4 fragColor;

void main() {
    float x = v_p.x + 0.23 * v_p.y + v_k0.x;
    float arc = texture(u_sincos, vec2(0.61274653 * x + v_k0.y, 0.5)).r;
    float y = (v_p.y - 0.24 * x + v_k0.z * arc) * v_k0.w;
    x = 1.17 * x + 0.16;
    float wall = x * x + y * y - 0.89;

    float upper = clamp(0.51 + 0.58 * y - 0.21 * x, 0.0, 1.0);
    float lower = 1.0 - upper;
    float shoulder = 1.80 * (wall - 0.53);
    float body = 1.0 / (1.0 + shoulder * shoulder);
    float depth = clamp(0.48 + 26.0 * wall, 0.0, 1.0);
    depth *= depth * (3.0 - 2.0 * depth);
    float edge = wall * v_k1.x;
    float rim = 1.0 / (1.0 + edge * edge);

    float lamp = 2.80 * (x - v_k1.y);
    float core = rim * rim;
    float glint = core * core * (lower / (1.0 + lamp * lamp)) * v_k1.z;

    float windowLight = clamp(1.8 * y + 0.94 * x + 0.4 * arc, 0.0, 1.0);
    float transmitted = (1.0 - depth) * windowLight * windowLight;

    float roll = body * depth * (v_k1.w + 0.73 * upper);
    float ember = rim * lower * v_k2.x * (0.38 + 0.62 * depth);
    vec3 col = vec3(0.012, 0.018, 0.033) + v_glass * (roll + 0.27 * transmitted) + v_fire * ember;
    col += vec3(0.50, 0.74, 0.78) * glint;
    fragColor = vec4(col, 1.0);
}
