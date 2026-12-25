/// A mountain lake made only of maths, traced one ray per sample. Nothing in it is a photo or a downloaded asset.
/// The world has y up and -z north, in metres, like VantageKit.
let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct Camera {
    float3 position, right, up, back, sun;
    float2 tangents;
    float2 centre; // Where the photographer roughly stood. Fixed in the world, so moving a step gives real parallax.
    float seed, exposure, grain, clouds;
};

static float hash(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
static float2 hash2(float2 p) { return float2(hash(p), hash(p + 71.7)); }
static float noise(float2 p) {
    float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6 - 15) + 10);
    return mix(mix(hash(i), hash(i + float2(1, 0)), u.x), mix(hash(i + float2(0, 1)), hash(i + 1), u.x), u.y);
}
static float fbm(float2 p, int octaves) {
    float a = 0.5, s = 0; float2x2 m = float2x2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < octaves; i++) { s += a * noise(p); p = m * p * 2.03 + 17.3; a *= 0.5; }
    return s;
}
static float ridged(float2 p, int octaves) {
    float a = 0.5, s = 0, w = 1; float2x2 m = float2x2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < octaves; i++) {
        float n = 1 - abs(2 * noise(p) - 1); n *= n * w; w = saturate(n * 1.8);
        s += a * n; p = m * p * 2.07 + 11.9; a *= 0.48;
    }
    return s;
}

// The lake lies towards the sun, so the viewer stands on its shore.
static float2 lakeCentre(constant Camera &c) { return normalize(c.sun.xz) * 330; }

static float terrain(float2 p, constant Camera &c, int detail) {
    float2 q = p + c.seed * 1931.7;
    float2 toLake = p - lakeCentre(c);
    float shore = length(toLake * float2(1, 1.15)) - 315 - 90 * (fbm(q * 0.006, 3) - 0.45) ;
    float bank = shore > 0 ? 7 * (1 - exp(-shore / 26)) + shore * 0.012 : shore * 0.12;
    float away = length(toLake);
    float rise = smoothstep(420, 2700, away);
    float peaks = ridged(q * 0.00062 + 3.1, detail) * 1500 * rise * rise * (0.55 + 0.9 * noise(q * 0.0004 + 9));
    float hills = fbm(q * 0.0035, min(detail, 5)) * 95 * smoothstep(380, 1100, away);
    float bumps = (fbm(q * 0.045, 3) - 0.45) * 2.2 * smoothstep(0, 40, shore);
    // Level ground where people stand.
    return bank + peaks + hills + bumps * smoothstep(4, 30, length(p));
}

static float forest(float2 p, constant Camera &c) {
    return smoothstep(0.40, 0.52, fbm((p + c.seed * 777.7) * 0.011, 3));
}

// Conifers, one to a cell. Returns the distance and a tree number for its colour.
static float2 trees(float3 p, constant Camera &c, float ground) {
    const float cell = 8.5;
    float2 base = floor(p.xz / cell); float2 best = float2(1e5, 0);
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 id = base + float2(x, y);
        float2 r = hash2(id + c.seed * 13.7);
        float2 at = (id + 0.5 + (r - 0.5) * 0.7) * cell;
        if (length(at) < 24 || r.x > 0.86) continue;
        float g = ground; // Close enough: the ground is almost flat across a few cells.
        if (g < 2.4 || g > 520) continue;
        if (forest(at, c) < 0.35 + 0.3 * r.y) continue;
        float h = 8 + 11 * hash(id + 5.5);
        float3 q = p - float3(at.x, g, at.y);
        float t = saturate(q.y / h);
        float layers = 1 - fract(q.y * (0.95 + 0.5 * t) + r.x * 6);
        float angle = atan2(q.z, q.x);
        float width = (1 - t) * h * 0.2 * (0.62 + 0.42 * layers) * (0.84 + 0.13 * sin(angle * 9 + floor(q.y) * 2.4 + r.y * 9) + 0.09 * sin(angle * 23 + q.y * 5));
        float d = (length(q.xz) - width) * 0.5;
        d = max(d, max(q.y - h, 0.9 - q.y));
        d = min(d, max(length(q.xz) - 0.17, q.y - h * 0.5));
        if (d < best.x) best = float2(d, r.x + r.y * 7);
    }
    return best;
}

static float box(float3 p, float3 b) { float3 q = abs(p) - b; return length(max(q, 0)) + min(max(q.x, max(q.y, q.z)), 0.0); }

struct House { float3 centre; float2 axis; };
static House house(constant Camera &c) {
    float2 s = normalize(c.sun.xz), side = float2(-s.y, s.x);
    House h; float2 at = side * 27 - s * 7; h.centre = float3(at.x, 0, at.y); h.axis = normalize(-at); return h;
}
static float3 toHouse(float3 p, House h, float ground) {
    float3 q = p - float3(h.centre.x, ground, h.centre.z);
    return float3(dot(q.xz, float2(-h.axis.y, h.axis.x)), q.y, dot(q.xz, h.axis));
}
static float2 cabin(float3 q) {
    float walls = box(q - float3(0, 1.6, 0), float3(4.2, 1.9, 3));
    float2 r = float2(abs(q.z), q.y - 5.5); // The ridge runs along x.
    float roof = max(abs(dot(r, normalize(float2(0.72, 1)))) - 0.13, abs(q.x) - 4.8);
    roof = max(roof, abs(q.z) - 3.7);
    float gable = max(max(dot(r, normalize(float2(0.72, 1))), abs(q.x) - 4.2), max(3.2 - q.y, abs(q.z) - 3));
    float chimney = box(q - float3(2.6, 5, -1), float3(0.45, 1.7, 0.45));
    float porch = min(box(q - float3(0, 0.25, 4.2), float3(4.2, 0.12, 1.3)),
                      length(float2(abs(abs(q.x) - 2) - 2, q.z - 5.2)) - 0.1);
    porch = max(porch, q.y - 2.9);
    float2 d = float2(min(walls, gable), 3);
    if (roof < d.x) d = float2(roof, 4);
    if (chimney < d.x) d = float2(chimney, 5);
    if (porch < d.x) d = float2(porch, 4.5);
    return d;
}
// A jetty from the shore out over the water, a little to the right of the sun.
static float jetty(float3 p, constant Camera &c) {
    float2 s = normalize(c.sun.xz), side = float2(-s.y, s.x), at = p.xz - side * 9;
    float3 q = float3(dot(at, side), p.y - 1.15, dot(at, s) - 31);
    float deck = box(q, float3(1.1, 0.07, 26));
    float3 post = float3(abs(q.x) - 1.0, q.y + 0.5, q.z - 4 * clamp(round(q.z / 4), -6.0, 6.0));
    return min(deck, max(length(post.xz) - 0.11, abs(post.y) - 1.2));
}

struct Hit { float t; int kind; float tag; };

static Hit trace(float3 o, float3 d, constant Camera &c, float maxT, int steps, bool fine) {
    House h = house(c); float hg = terrain(h.centre.xz, c, 4);
    float t = 0.05; Hit hit = {maxT, 0, 0};
    for (int i = 0; i < steps && t < maxT; i++) {
        float3 p = o + d * t;
        if (p.y > 1700 && d.y > 0) break;
        float g = terrain(p.xz, c, t < 900 ? 7 : 6);
        float dist = (p.y - g) * (t < 200 ? 0.55 : 0.24); int kind = 1; float tag = 0;
        if (t < 1100 && p.y - g < 24) {
            float2 tr = trees(p, c, g);
            if (tr.x < dist) { dist = tr.x; kind = 2; tag = tr.y; }
        }
        if (fine && t < 160) {
            float3 q = toHouse(p, h, hg);
            float2 k = length(q) < 14 ? cabin(q) : float2(length(q) - 11, 0);
            if (k.x < dist) { dist = k.x; kind = 3; tag = k.y; }
            float j = jetty(p, c);
            if (j < dist) { dist = j; kind = 4; tag = 0; }
        }
        if (dist < 0.0007 * t + 0.002) { hit.t = t; hit.kind = kind; hit.tag = tag; return hit; }
        t += max(dist, 0.0006 * t + 0.004);
    }
    return hit;
}

static float shadow(float3 o, float3 d, constant Camera &c) {
    float t = 0.4, s = 1; House h = house(c); float hg = terrain(h.centre.xz, c, 4);
    for (int i = 0; i < 110 && t < 2600; i++) {
        float3 p = o + d * t; float g = terrain(p.xz, c, 5);
        float dist = (p.y - g) * 0.6;
        if (t < 300 && p.y - g < 22) dist = min(dist, trees(p, c, g).x);
        if (t < 60) { float3 q = toHouse(p, h, hg); dist = min(dist, length(q) < 14 ? cabin(q).x : length(q) - 11); }
        s = min(s, 9 * dist / t + 0.02);
        if (s < 0.01) return 0;
        t += clamp(dist, 0.25 + t * 0.012, 60.0) * (0.85 + 0.3 * hash(o.xz * 3.1 + t));
    }
    return saturate(s);
}

static float3 sunColour(constant Camera &c) { return mix(float3(1.9, 0.62, 0.22), float3(1.7, 1.45, 1.15), smoothstep(0.03, 0.5, c.sun.y)) * 2.4; }

static float3 sky(float3 d, constant Camera &c, bool disc) {
    float low = 1 - smoothstep(0.05, 0.45, c.sun.y), s = max(dot(d, c.sun), 0.0), y = max(d.y, 0.0);
    float3 zenith = mix(float3(0.13, 0.31, 0.68), float3(0.10, 0.17, 0.42), low);
    float3 horizon = mix(float3(0.62, 0.76, 0.92), mix(float3(0.66, 0.50, 0.56), float3(1.45, 0.72, 0.30), pow(0.5 + 0.5 * dot(normalize(d.xz + 1e-4), normalize(c.sun.xz)), 2.0)), low);
    float3 col = mix(horizon, zenith, 1 - exp(-y * 4.2));
    col += sunColour(c) * (0.13 * pow(s, 5.0) + 0.30 * pow(s, 40.0) + 1.1 * pow(s, 700.0));
    if (disc) col += sunColour(c) * 9 * smoothstep(0.99975, 0.99985, s);
    if (d.y > 0.015) {
        float2 p = d.xz / (d.y + 0.06) * 1.35 + c.seed * 91.3;
        float shape = fbm(p + 0.45 * fbm(p * 1.7, 3), 6);
        float cover = smoothstep(0.62 - c.clouds * 0.26, 0.86 - c.clouds * 0.2, shape);
        float thick = smoothstep(0.02, 0.24, fbm(p + normalize(c.sun.xz) * 0.10 + 0.45 * fbm(p * 1.7, 3), 6) - 0.36);
        float3 lit = mix(float3(1.0), float3(1.5, 0.72, 0.44), low) * (0.85 + 1.3 * pow(s, 8.0));
        float3 dark = mix(float3(0.62, 0.67, 0.78), float3(0.36, 0.28, 0.42), low);
        float3 cloud = mix(lit, dark, thick * 0.75);
        col = mix(col, cloud, cover * 0.9 * smoothstep(0.015, 0.16, d.y));
    }
    return col;
}

static float3 normalAt(float3 p, float t, constant Camera &c) {
    float e = max(0.02, t * 0.0011); int detail = t < 1500 ? 9 : 8;
    float h = terrain(p.xz, c, detail);
    return normalize(float3(h - terrain(p.xz + float2(e, 0), c, detail), e, h - terrain(p.xz + float2(0, e), c, detail)));
}

static float3 fog(float3 col, float t, float3 d, constant Camera &c) {
    float low = 1 - smoothstep(0.05, 0.45, c.sun.y), a = 1 - exp(-t * mix(0.00009, 0.00014, low));
    float s = max(dot(d, c.sun), 0.0);
    float3 haze = mix(mix(float3(0.55, 0.68, 0.86), float3(0.47, 0.44, 0.62), low), mix(float3(0.9), float3(1.5, 0.74, 0.36), low), pow(s, 4.0));
    return mix(col, haze, a);
}

static float3 surface(float3 o, float3 d, Hit hit, constant Camera &c) {
    float3 p = o + d * hit.t, n, base; float low = 1 - smoothstep(0.05, 0.45, c.sun.y), glow = 0;
    float2 q = p.xz + c.seed * 1931.7;
    if (hit.kind == 2) {
        float g = terrain(p.xz, c, 5), e = 0.05 + hit.t * 0.0012, m = trees(p, c, g).x;
        n = normalize(float3(trees(p + float3(e, 0, 0), c, g).x - m, trees(p + float3(0, e, 0), c, g).x - m, trees(p + float3(0, 0, e), c, g).x - m) + 1e-6);
        base = mix(float3(0.045, 0.085, 0.035), float3(0.10, 0.13, 0.04), fract(hit.tag)) * (0.55 + 0.9 * noise(p.xz * 6 + p.y * 9));
    } else if (hit.kind == 3) {
        House h = house(c); float hg = terrain(h.centre.xz, c, 4); float3 k = toHouse(p, h, hg); float e = 0.01;
        float m = cabin(k).x;
        float3 nl = normalize(float3(cabin(k + float3(e, 0, 0)).x - m, cabin(k + float3(0, e, 0)).x - m, cabin(k + float3(0, 0, e)).x - m) + 1e-6);
        n = normalize(float3(nl.x * -h.axis.y + nl.z * h.axis.x, nl.y, nl.x * h.axis.x + nl.z * h.axis.y));
        if (hit.tag == 3) {
            float log = abs(sin(k.y * 9.5)); base = mix(float3(0.13, 0.065, 0.03), float3(0.36, 0.19, 0.09), log) * (0.8 + 0.4 * noise(float2(k.x + k.z, k.y * 5) * 4));
            if (nl.z > 0.7) {
                float2 w = float2(abs(k.x) - 2.5, k.y - 2.0), bars = abs(fract(w * 1.25 + 0.5) - 0.5);
                if (abs(w.x) < 0.8 && abs(w.y) < 0.62) { base = float3(0.03); glow = min(bars.x, bars.y) < 0.045 ? 0 : 1; }
                if (abs(k.x) < 0.62 && k.y < 2.75) base = float3(0.10, 0.17, 0.16) * (0.8 + 0.3 * step(0.06, abs(fract(k.x * 3) - 0.5)));
            }
        } else if (hit.tag == 4) base = float3(0.09, 0.10, 0.105) * (0.7 + 0.6 * noise(float2(k.x * 3, k.y * 14)));
        else if (hit.tag == 5) base = float3(0.32, 0.29, 0.27) * (0.6 + 0.7 * noise(float2(k.x + k.z, k.y) * 7));
        else base = float3(0.24, 0.15, 0.09);
    } else if (hit.kind == 4) {
        float2 s = normalize(c.sun.xz); float along = dot(p.xz, s);
        n = float3(0, 1, 0); base = float3(0.30, 0.23, 0.17) * (0.55 + 0.6 * hash(float2(floor(along * 5), 3))) * (abs(fract(along * 5) - 0.5) > 0.44 ? 0.25 : 1.0);
    } else {
        n = normalAt(p, hit.t, c);
        float slope = n.y, patch = fbm(q * 0.05, 4), fineNoise = fbm(q * 2.6, 4);
        float3 grass = mix(float3(0.085, 0.13, 0.03), float3(0.24, 0.21, 0.07), smoothstep(0.32, 0.62, patch)) * (0.45 + 1.1 * fineNoise);
        // Blades: noise stretched away from the viewer, so near grass looks upright instead of painted on.
        float2 polar = float2(atan2(p.x - c.centre.x, p.z - c.centre.y) * 150, log(length(p.xz - c.centre) + 0.1) * 9);
        float near = smoothstep(45.0, 3.0, hit.t);
        grass *= mix(1.0, 0.35 + 1.3 * noise(polar) * (0.6 + 0.8 * noise(polar * float2(2.7, 1.3) + 7)), near);
        float2 cellAt = q * 5.5, cellID = floor(cellAt); float2 jitter = 0.2 + 0.6 * hash2(cellID);
        float petal = smoothstep(0.19, 0.12, length(fract(cellAt) - jitter)) * step(0.80, hash(cellID + 3.3));
        petal *= smoothstep(0.38, 0.62, noise(q * 0.16)) * smoothstep(60.0, 25.0, hit.t);
        grass = mix(grass, hash(cellID) > 0.55 ? float3(0.85, 0.72, 0.20) : (hash(cellID + 9) > 0.5 ? float3(0.62, 0.42, 0.85) : float3(0.9, 0.88, 0.85)), petal);
        float wild = forest(p.xz, c) * smoothstep(500.0, 900.0, hit.t) * smoothstep(560.0, 420.0, p.y);
        grass = mix(grass, float3(0.035, 0.065, 0.03) * (0.5 + noise(q * 0.17) + noise(q * 0.4)), wild);
        float3 rock = mix(float3(0.20, 0.17, 0.15), float3(0.36, 0.33, 0.31), fbm(float2(q.x * 0.02, p.y * 0.05 + q.y * 0.01), 5)) * (0.6 + 0.8 * fbm(q * 0.12, 4));
        base = mix(rock, grass, smoothstep(0.62, 0.82, slope + 0.1 * (patch - 0.5)) * smoothstep(760.0, 480.0, p.y + 160 * patch));
        float snow = smoothstep(470.0, 680.0, p.y + 190 * (fbm(q * 0.008, 4) - 0.5)) * smoothstep(0.48, 0.72, slope);
        base = mix(base, float3(0.82, 0.86, 0.93), snow);
        base = mix(float3(0.27, 0.235, 0.19) * (0.5 + 0.9 * fineNoise), base, smoothstep(0.35, 1.5, p.y + 1.4 * (patch - 0.45)));
        if (hit.t < 60) n = normalize(n + 0.55 * float3(noise(q * 7) - 0.5, 0, noise(q * 7 + 41) - 0.5) * smoothstep(60.0, 0.0, hit.t));
    }
    float sun = max(dot(n, c.sun), 0.0), sh = sun > 0 ? shadow(p + n * (0.05 + hit.t * 0.001), c.sun, c) : 0;
    float3 ambient = mix(float3(0.42, 0.56, 0.80), float3(0.46, 0.44, 0.66), low) * (0.55 + 0.45 * n.y);
    float3 bounce = sunColour(c) * 0.05 * max(dot(n, normalize(float3(-c.sun.x, 0.1, -c.sun.z))), 0.0);
    float occlusion = hit.kind == 2 ? 0.55 : 1;
    float3 col = base * (sunColour(c) * sun * sh * 1.25 + (ambient + bounce) * 1.15 * occlusion);
    if (hit.kind == 2) col += base * sunColour(c) * 0.5 * pow(max(dot(d, c.sun), 0.0), 5.0); // Light through the needles.
    col += glow * float3(2.6, 1.25, 0.42) * mix(0.25, 1.0, low);
    return fog(col, hit.t, d, c);
}

static float3 render(float3 o, float3 d, constant Camera &c) {
    float water = d.y < 0 ? -o.y / d.y : 1e6;
    Hit hit = trace(o, d, c, min(water, 9000.0), 700, true);
    if (hit.kind != 0) return surface(o, d, hit, c);
    if (water > 9000) return sky(d, c, true);
    float3 p = o + d * water; float2 q = p.xz; float calm = 1 / (1 + water * 0.012);
    float2 w = float2(noise(q * 1.3 + 3) + 0.5 * noise(q * 3.1) - 0.75, noise(q * 1.3 + 53) + 0.5 * noise(q * 3.1 + 31) - 0.75);
    float2 swell = float2(noise(q * 0.21) - 0.5, noise(q * 0.21 + 19) - 0.5);
    float3 n = normalize(float3((w.x * 0.055 + swell.x * 0.03) * calm, 1, (w.y * 0.055 + swell.y * 0.03) * calm));
    float3 r = reflect(d, n); r.y = abs(r.y);
    Hit up = trace(p + float3(0, 0.02, 0), r, c, 7000, 170, true);
    float3 mirror = up.kind != 0 ? surface(p, r, up, c) : sky(r, c, true);
    float fresnel = 0.03 + 0.97 * pow(1 - max(dot(-d, n), 0.0), 5.0);
    float depth = saturate(-terrain(p.xz, c, 4) / 5);
    float3 body = mix(float3(0.16, 0.19, 0.13), float3(0.015, 0.06, 0.085), depth);
    float3 col = mix(body, min(mirror, 6.0), saturate(fresnel * 1.15 + 0.05));
    return fog(col, water, d, c);
}

static float3 film(float3 x) { return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)); }

kernel void photo(constant Camera &c [[buffer(0)]], constant uint2 &origin [[buffer(1)]],
                  texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
    uint2 pixel = id + origin; float2 size = float2(out.get_width(), out.get_height());
    if (pixel.x >= out.get_width() || pixel.y >= out.get_height()) return;
    float3 sum = 0;
    for (int s = 0; s < 4; s++) {
        float2 jitter = float2((s & 1) ? 0.75 : 0.25, (s & 2) ? 0.7 : 0.2);
        float2 uv = (float2(pixel) + jitter) / size * 2 - 1;
        float3 d = normalize(c.right * uv.x * c.tangents.x - c.up * uv.y * c.tangents.y - c.back);
        sum += film(render(c.position, d, c) * c.exposure * 0.62);
    }
    float2 e = float2(pixel) / size - 0.5;
    float3 col = pow(sum / 4, 1 / 2.2) * (1 - 0.22 * dot(e, e));
    col += (hash(float2(pixel) + c.seed) - 0.5) * c.grain;
    out.write(float4(saturate(col), 1), pixel);
}

kernel void ground(constant Camera &c [[buffer(0)]], device float &out [[buffer(1)]]) { out = terrain(c.position.xz, c, 7); }
"""#
