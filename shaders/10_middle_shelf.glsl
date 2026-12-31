#version 300 es
// TITLE: Middle Shelf
// AUTHOR: Claude Opus 5.6
// RENDER_MODE: cb4
// The TV hangs between two shelf units, so this fills in the missing shelves between them. Sound starts
// at the outer paper cones, next to the real speakers, and travels to the middle one.
//
// To stay fast on the Pi, each pixel works out which one piece of paper it is on, then draws only that.
precision highp float;

uniform float u_flow, u_head;
uniform sampler2D u_history;
uniform vec4 u_bands[2];
uniform vec2 u_resolution;

in vec2 v_p;
in vec2 v_px;
flat in vec3 v_ink[5];
flat in vec3 v_night;
out vec4 fragColor;

// Where the real shelves meet the TV, in screen heights from its middle. Measured from a photo of the
// room: change these if the shelves move.
const float UPPER = 0.10, LOWER = -0.29;
const float THICK = 0.026;

const float BOOK = 0.074;                               // width of a book's slot
const float CONE = 0.335, CONE_R = 0.149, RING = 0.033;
const float POT = 0.30;
const float VASE = 0.285;

float hash(float n) { return fract(sin(n * 127.1 + 3.7) * 43758.55); }
float band(float n) {
    int i = int(n + 40.0) & 7;
    return u_bands[i >> 2][i & 3];
}
float box(vec2 p, vec2 h) {
    vec2 q = abs(p) - h;
    return max(q.x, q.y);
}

// p is measured from the shelf. Leaves room for the vase, and for the one book that leans.
float book(vec2 p, float id) {
    float x = (id + 0.5) * BOOK, h = hash(id);
    if (abs(x) > 0.80 || abs(x - VASE) < 0.185 || abs(x + 0.32) < 0.08) return 1.0;
    float tall = 0.068 + 0.05 * h + 0.030 * band(id);
    return box(p - vec2(x, tall), vec2(BOOK * (0.36 + 0.13 * fract(h * 7.0)), tall));
}
float leaning(vec2 p) {
    p -= vec2(-0.304, 0.004);
    return box(vec2(0.946 * p.x + 0.326 * p.y, 0.946 * p.y - 0.326 * p.x - 0.092), vec2(0.028, 0.092));
}
float vase(vec2 p) {
    return max(min(length(p - vec2(0.0, 0.060)) - 0.064, box(p - vec2(0.0, 0.125), vec2(0.022, 0.03))), -p.y);
}
float leaf(vec2 p, vec2 dir, float len) {
    p = vec2(abs(dir.x * p.x - dir.y * p.y), dir.y * p.x + dir.x * p.y - len * 0.5);
    return length(p + vec2(len * 0.518, 0.0)) - len * 0.72;
}
// Two leaves and their mirror image; the plant sways by leaning.
float leaves(vec2 p, float sway) {
    p.y -= 0.145;
    p.x = abs(p.x + sway * p.y + 0.004);
    return min(leaf(p, vec2(0.640, 0.768), 0.17), leaf(p, vec2(0.955, 0.296), 0.20));
}

float shadow(float d) {
    float k = max(1.0 - max(d, 0.0) * 18.0, 0.0);
    return 1.0 - 0.55 * k * k * k;
}

void main() {
    vec2 p = v_p;
    float px = 2.4 / u_resolution.y;     // soft enough to hide the fringe cb4 leaves on moving edges

    // Shadows fall away from the two real lamps, so toward the middle of the screen.
    vec2 q = p + vec2(clamp(p.x * 4.0, -1.0, 1.0) * 0.028, 0.012);

    float d, shade;             // distance to this piece's edge, and to whatever shades the wall here
    float over = 1.0;          // distance to whatever shades this piece
    float tone = 0.8;
    float onPaper = 0.0;       // 1 when this piece lies on other paper, not on the wall
    int k;

    if (p.y > UPPER - THICK * 0.5) {
        p.y -= UPPER; q.y -= UPPER;
        float id = floor(p.x / BOOK), qid = floor(q.x / BOOK);
        d = book(p, id);
        shade = min(book(q, qid), book(q, qid + (p.x > 0.0 ? 1.0 : -1.0)));
        k = int(id * 2.0 + 40.0) % 5;
        k = k == 2 ? 0 : k;
        // Two bands printed on each spine, at a different height on every book.
        float y = p.y - 0.022 - 0.05 * hash(id + 5.0);
        tone = abs(y - 0.004) < 0.004 || abs(y - 0.017) < 0.002 ? 0.62 : 1.0;
        if (p.x < -0.2) {
            float l = leaning(p);
            shade = min(shade, leaning(q));
            if (l < 0.0) { d = l; k = 4; tone = 0.95; onPaper = 1.0; }
        } else if (abs(p.x - VASE) < 0.26) {
            p.x -= VASE; q.x -= VASE;
            float sway = 0.12 * sin(u_flow * 0.5);
            float v = vase(p), vq = vase(q), l = leaves(p, sway);
            shade = min(shade, min(vq, leaves(q, sway)));
            if (l < d) { d = l; k = 4; tone = 0.75; over = vq; }
            if (v < 0.0) { d = v; k = 1; tone = 1.0; over = 1.0; onPaper = 1.0; }
        }
    } else if (p.y > LOWER - THICK * 0.5) {
        p.y -= LOWER + CONE_R; q.y -= LOWER + CONE_R;
        float id = clamp(floor(p.x / CONE + 0.5), -2.0, 2.0);
        float r = length(vec2(p.x - id * CONE, p.y)), rs = length(vec2(q.x - id * CONE, q.y));
        shade = length(vec2(q.x - clamp(floor(q.x / CONE + 0.5), -2.0, 2.0) * CONE, q.y)) - CONE_R;

        vec4 h = texture(u_history, vec2(u_head - ((2.0 - abs(id)) * CONE + r) * 0.208, 0.5));
        float heard = mix(h.r, h.g, 0.5 + 0.25 * id) * 0.65 + h.b * 0.35;
        float push = 0.014 * heard;
        float ring = clamp(floor((r - push) / RING), 0.0, 4.0);
        d = r - (ring > 3.5 ? CONE_R : (ring + 1.0) * RING + push);
        over = ring > 0.5 ? rs - ring * RING - push : 1.0;
        onPaper = ring > 3.5 ? 0.0 : 1.0;
        k = ring > 3.5 ? 2 : int((3.0 - ring) * 3.0 + abs(id) * 2.0 + 1.0) % 5;
        tone = ring > 3.5 ? 1.5 : 0.72 + 0.42 * heard;
    } else {
        p.y += 0.535; q.y += 0.535;
        float id = floor(p.x / POT + 0.5);
        float size = 0.108 + 0.014 * hash(id + 3.0) + 0.022 * band(id);
        d = length(vec2(p.x - id * POT, p.y)) - size;
        shade = length(vec2(q.x - floor(q.x / POT + 0.5) * POT, q.y)) - 0.125;
        k = int(id * 3.0 + 30.0) % 5;
        k = k == 2 ? 0 : k;
        tone = abs(d + 0.045) < 0.012 ? 0.56 : 0.8;
    }

    float lit = max(1.0 + min(d, 0.0) * 60.0, 0.0);     // a bright lip just inside the edge
    vec3 col = v_ink[k] * (tone * (1.0 + 0.18 * lit * lit) * shadow(over));
    col = mix(col, mix(v_night * shadow(shade), col * 0.5, onPaper), smoothstep(-px, px * 0.4, d));

    // The shelves themselves, each shading what stands below it.
    float top = v_p.y > (UPPER + LOWER) * 0.5 ? UPPER : LOWER;
    float under = top - THICK - v_p.y;
    if (under > 0.0) col *= shadow(under);
    vec3 wood = v_ink[3] * (0.60 + 14.0 * clamp(-under, 0.0, THICK));
    col = mix(wood, col, smoothstep(-px, px, max(v_p.y - top, under)));

    // The two lamps, spilling in from either side.
    float lx = 2.77 * v_p.x * v_p.x;
    col *= 0.66 + 0.283 * (1.0 + lx * (0.5 + lx * 0.0417)) * vec3(1.0, 0.86, 0.62);

    col += (fract(52.9829189 * fract(dot(v_px, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
