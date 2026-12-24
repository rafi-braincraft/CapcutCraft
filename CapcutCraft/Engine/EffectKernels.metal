#include <CoreImage/CoreImage.h>
using namespace metal;

// Every effect is one function with the same inputs:
//   s     the picture                 box   its rectangle in pixels
//   p     seconds since the effect began, amount 0...1, short side in pixels, one number of its own
//   way   direction in radians, focus point (in q), length of the effect in seconds
//   a, b  two colours
// Inside, `u` runs 0...1 across the picture and `q` is centred with a short side of 1. y points up.
// Sizes are always relative to the picture, so a list tile, the preview and a 4K export look the same.

typedef coreimage::sampler Pic;
constant float TAU = 6.2831853;

#define FX(NAME) extern "C" float4 NAME(Pic s, float4 box, float4 p, float4 way, float4 a, float4 b, coreimage::destination d) { \
    const float t = p.x, k = p.y, v = p.w; \
    const float2 asp = box.zw / p.z, u = (d.coord() - box.xy) / box.zw, q = (u - 0.5) * asp, mid = way.yz; \
    const float aim = way.x; \
    (void)t; (void)k; (void)v; (void)q; (void)mid; (void)aim; (void)a; (void)b;
// Most effects come round every three seconds. CYCLE(n) is an angle that turns n times in that time, BEAT(n) counts n steps.
#define CYCLE(N) (t * 2.0943951f * (N))
#define BEAT(N) (t / 3 * (N))
#define PIC(Q) at(s, box, (Q) / asp + 0.5)
#define MIR(Q) mirrored(s, box, (Q) / asp + 0.5)

// MARK: Helpers

static float sq(float x) { return x * x; }
static float lum(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }
static float2 turn(float2 p, float w) { const float c = cos(w), s = sin(w); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }
static float3 hue(float h) { return clamp(abs(fract(h + float3(0, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1, 0.0, 1.0); }
static float3 screened(float3 x, float3 y) { return 1 - (1 - saturate(x)) * (1 - saturate(y)); }

static float hash(float n) { return fract(sin(n * 127.1 + 311.7) * 43758.5453); }
static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float2 hash2(float2 p) { const float n = hash(p); return float2(n, hash(p + n * 7.31 + 3.7)); }
static float noise(float2 p) {
    const float2 i = floor(p), f = p - i, w = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), w.x), mix(hash(i + float2(0, 1)), hash(i + 1), w.x), w.y);
}
static float clouds(float2 p) {
    float sum = 0, w = 0.5;
    for (int n = 0; n < 5; n++) { sum += w * noise(p); p = float2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + 7.3; w *= 0.5; }
    return sum;
}

/// The picture at u, with its last pixels repeated outside.
static float4 at(Pic s, float4 box, float2 u) {
    const float2 e = 0.5 / box.zw;
    return s.sample(s.transform(box.xy + clamp(u, e, 1 - e) * box.zw));
}
static float4 mirrored(Pic s, float4 box, float2 u) { return at(s, box, 1 - abs(1 - fract(u * 0.5) * 2)); }

/// A cheap blur for backdrops; r is relative to the short side.
static float3 soft(Pic s, float4 box, float2 asp, float2 q, float r) {
    float3 c = 0;
    const float spin = hash(q * 517.0) * TAU;
    for (int n = 0; n < 18; n++) {
        const float w = n * 2.39996 + spin, m = sqrt((n + 0.5) / 18) * r;
        c += MIR(q + m * float2(cos(w), sin(w))).rgb;
    }
    return c / 18;
}

/// How strongly brightness changes at q; direction in xy, strength in z.
static float3 edge(Pic s, float4 box, float2 asp, float2 q, float r) {
    const float n = lum(PIC(q + float2(0, r)).rgb), z = lum(PIC(q - float2(0, r)).rgb), e = lum(PIC(q + float2(r, 0)).rgb), w = lum(PIC(q - float2(r, 0)).rgb);
    const float ne = lum(PIC(q + r * 0.7).rgb), sw = lum(PIC(q - r * 0.7).rgb), nw = lum(PIC(q + float2(-r, r) * 0.7).rgb), se = lum(PIC(q + float2(r, -r) * 0.7).rgb);
    const float2 g = float2((e - w) * 2 + ne + se - nw - sw, (n - z) * 2 + ne + nw - se - sw);
    return float3(g, length(g));
}

/// Irregular cells. Returns the distance to the nearest border; `id` names the cell and `mid` points to its centre.
static float cells(float2 x, float t, thread float2 &id, thread float2 &mid) {
    const float2 i = floor(x), f = x - i;
    float best = 9, border = 9;
    float2 g0 = 0;
    for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
        const float2 g = float2(z, y), o = g + 0.5 + 0.4 * sin(t + TAU * hash2(i + g)) - f;
        if (dot(o, o) < best) { best = dot(o, o); mid = o; g0 = g; id = i + g; }
    }
    for (int y = -2; y <= 2; y++) for (int z = -2; z <= 2; z++) {
        const float2 g = g0 + float2(z, y), o = g + 0.5 + 0.4 * sin(t + TAU * hash2(i + g)) - f, w = o - mid;
        if (dot(w, w) > 0.0001) border = min(border, dot(0.5 * (mid + o), normalize(w)));
    }
    return border;
}

static float roundBox(float2 p, float2 h, float r) { const float2 e = abs(p) - h + r; return length(max(e, 0.0)) + min(max(e.x, e.y), 0.0) - r; }
static float heart(float2 p, float r) { p /= r; return (length(float2(p.x, p.y * 1.15 + 0.22 - 0.62 * sqrt(abs(p.x)))) - 1) * r; }
static float star(float2 p, float r) {
    const float w = TAU / 5, g = abs(fract(atan2(p.x, p.y) / w + 0.5) - 0.5) * w;
    const float2 m = length(p) * float2(sin(g), cos(g)), tip = float2(0, r), notch = 0.46 * r * float2(sin(w / 2), cos(w / 2)), e = notch - tip;
    return dot(m - tip, normalize(float2(-e.y, e.x)));
}
static float shape(float2 p, float kind, float r) {
    return kind < 0.5 ? length(p) - r : kind < 1.5 ? heart(p, r * 0.86) : kind < 2.5 ? star(p, r * 1.25) : kind < 3.5 ? (abs(p.x) + abs(p.y)) * 0.72 - r * 0.86 : roundBox(p, r * 0.9, r * 0.12);
}

/// Where the line of sight through q meets a flat sheet turned by `w` (around y, x, z). z tells how much it faces us.
static float3 sheet(float2 q, float3 w, float far) {
    const float cy = cos(w.x), sy = sin(w.x), cx = cos(w.y), sx = sin(w.y);
    const float3 right = float3(cy, 0, sy), up = float3(-sy * sx, cx, cy * sx), out = cross(right, up), dir = float3(q, far);
    const float facing = dot(dir, out), hit = far * out.z / facing;
    if (hit < 0 || abs(facing) < 0.0001) return float3(99, 99, 0);
    const float3 m = float3(0, 0, -far) + dir * hit;
    return float3(turn(float2(dot(m, right), dot(m, up)), w.z), facing / length(dir));
}

// MARK: Motion

FX(fxQuake)
    const float n = floor(BEAT(66)), f = fract(BEAT(66));
    const float2 o = (mix(hash2(float2(n, 1)), hash2(float2(n + 1, 1)), f) - 0.5) * 0.13 * k;
    const float2 c = turn(q, (hash(n + 80) - 0.5) * 0.10 * k) / (1 + 0.14 * k) + o, e = o * 0.3;
    return float4(PIC(c + e).r, PIC(c).g, PIC(c - e).b, 1);
}
FX(fxThump)
    const float f = fract(BEAT(3)), z = exp(-sq((f - 0.12) * 11)) + 0.6 * exp(-sq((f - 0.36) * 11));
    float3 c = 0;
    for (int n = 0; n < 8; n++) c += PIC(mid + (q - mid) / (1 + k * z * (0.16 + 0.02 * n))).rgb;
    return float4(c / 8 * (1 + 0.15 * z * k), 1);
}
FX(fxBounce)
    const float f = abs(sin(CYCLE(2))), low = pow(1 - f, 5);
    float2 c = q;
    c.y = (c.y - f * 0.17 * k + 0.5 * asp.y) * (1 + 0.16 * k * low) - 0.5 * asp.y;
    c.x /= 1 + 0.12 * k * low;
    return float4(MIR(c).rgb, 1);
}
FX(fxSpin)
    const float f = fract(BEAT(2)), e = f * f * (3 - 2 * f), w = 4 * f * (1 - f);
    float3 c = 0;
    for (int n = 0; n < 12; n++) c += MIR(turn(q, TAU * e + (n - 5.5) * 0.03 * w * k) / (1 + 0.4 * w)).rgb;
    return float4(c / 12, 1);
}
FX(fxQuarterTurns)
    const float f = fract(BEAT(3)), n = floor(BEAT(3)), e = 1 - exp(-f * 9) * cos(f * 14);
    return float4(MIR(turn(q, (n + e) * TAU / 4) / (1 + 0.5 * exp(-f * 5) * k)).rgb, 1);
}
FX(fxFlipCard)
    const float e = smoothstep(0.1, 0.9, fract(BEAT(1)));
    const float3 c = sheet(q * (1 + 0.3 * sin(e * TAU / 2)), float3(TAU * e, 0, 0), 1.7);
    const float2 h = float2(c.z < 0 ? -c.x : c.x, c.y);
    const float3 back = soft(s, box, asp, q * 0.8, 0.1) * 0.28;
    return float4(abs(h.x) < asp.x / 2 && abs(h.y) < asp.y / 2 ? PIC(h).rgb * (0.55 + 0.45 * abs(c.z)) : back, 1);
}
FX(fxTumble)
    const float e = smoothstep(0.1, 0.9, fract(BEAT(1)));
    const float3 c = sheet(q * (1 + 0.3 * sin(e * TAU / 2)), float3(0, TAU * e, 0), 1.7);
    const float2 h = float2(c.x, c.z < 0 ? -c.y : c.y);
    const float3 back = soft(s, box, asp, q * 0.8, 0.1) * 0.28;
    return float4(abs(h.x) < asp.x / 2 && abs(h.y) < asp.y / 2 ? PIC(h).rgb * (0.55 + 0.45 * abs(c.z)) : back, 1);
}
FX(fxTilt)
    const float3 c = sheet(q * (1 - 0.16 * k), float3(sin(CYCLE(1)) * 0.55, cos(CYCLE(1)) * 0.3, 0) * k, 1.6);
    return float4(MIR(c.xy).rgb, 1);
}
FX(fxFloatCard)
    const float3 w = float3(sin(CYCLE(1)) * 0.6, cos(CYCLE(1)) * 0.3, sin(CYCLE(1)) * 0.06) * k;
    const float2 h = asp / 2, c = sheet(q * 1.32, w, 1.7).xy, m = sheet(q * 1.32 + float2(0.02, 0.05), w, 1.7).xy;
    const float in = smoothstep(0.004, -0.004, roundBox(c, h, 0.05)), dark = smoothstep(0.12, -0.08, roundBox(m, h, 0.05));
    const float3 back = soft(s, box, asp, q * 0.7, 0.14) * 0.6 * (1 - 0.65 * dark);
    return float4(mix(back, PIC(c).rgb * (1 + 0.25 * k * sin(CYCLE(1) + c.x * 2)), in), 1);
}
FX(fxCube)
    // It rolls the way the direction points: sideways, or over the top.
    const bool over = abs(sin(aim)) > 0.7; const float back = cos(aim) + sin(aim) < 0 ? -1 : 1, tall = over ? asp.x : asp.y;
    const float f = smoothstep(0.2, 0.8, fract(BEAT(2))), e = f * TAU / 4 * back, h = (over ? asp.y : asp.x) / 2, focus = 1.5;
    const float3 from = float3(0, 0, -(focus + h) - 0.55 * sin(f * TAU / 2)), dir = float3(over ? q.yx : q, focus);
    float3 c = soft(s, box, asp, q, 0.1) * 0.2;
    for (int n = 0; n < 2; n++) {
        const float g = e - n * TAU / 4 * back;
        const float3 out = float3(sin(g), 0, -cos(g)), right = float3(cos(g), 0, sin(g));
        const float facing = dot(dir, out);
        if (facing >= 0) continue;
        const float3 hit = from + dir * ((h - dot(from, out)) / facing);
        const float2 m = float2(dot(hit, right), hit.y);
        if (abs(m.x) <= h && abs(m.y) <= tall / 2) c = PIC(over ? m.yx : m).rgb * (0.3 + 0.7 * cos(g));
    }
    return float4(c, 1);
}
FX(fxFold)
    const float open = k * (0.55 + 0.45 * sin(CYCLE(1))), x = ((u.x - 0.5) / (1 - 0.4 * open) + 0.5) * 6, i = floor(x), f = x - i;
    const bool odd = fmod(abs(i), 2.0) > 0.5;
    const float up = odd ? 1 - f : f, y = (u.y - 0.5) * (1 + 0.22 * open * up) + 0.5;
    if (x < 0 || x > 6 || y < 0 || y > 1) return float4(soft(s, box, asp, q, 0.1) * 0.22, 1);
    return float4(at(s, box, float2(x / 6, y)).rgb * (1 - open * (odd ? 0.55 : 0.1) * (0.6 + 0.4 * up)), 1);
}
FX(fxRibbon)
    const float w = cos(k * 3.4 * sin(CYCLE(1)) * (u.y - 0.5) * 2 + 0.6 * sin(CYCLE(1)) * k), x = q.x / (abs(w) < 0.02 ? 0.02 : w);
    if (abs(x) > asp.x / 2) return float4(soft(s, box, asp, q, 0.1) * 0.22, 1);
    return float4(PIC(float2(x, q.y)).rgb * (0.4 + 0.6 * abs(w)), 1);
}
FX(fxFilmRoll)
    const float f = clamp((fract(BEAT(4)) - 0.35) / 0.65, 0.0, 1.0), e = f * f * (3 - 2 * f), w = sin(f * TAU / 2) * k;
    float3 c = 0;
    for (int n = 0; n < 10; n++) {
        const float y = fract(u.y - e + (n - 4.5) * 0.018 * w) * 1.08 - 0.04;
        c += y < 0 || y > 1 ? float3(0.02) : at(s, box, float2(u.x, y)).rgb;
    }
    return float4(c / 10, 1);
}
FX(fxWhipLoop)
    const float f = clamp((fract(BEAT(3)) - 0.3) / 0.7, 0.0, 1.0), e = f * f * (3 - 2 * f), w = sin(f * TAU / 2);
    const float2 dir = float2(cos(aim), sin(aim));
    float3 c = 0;
    const float j = hash(q * 431.0);
    for (int n = 0; n < 22; n++) c += mirrored(s, box, u + dir * (e * 2 + (n + j - 11) * 0.021 * w * (0.4 + k))).rgb;
    return float4(c / 22, 1);
}
FX(fxVertigo)
    const float2 z = q - mid;
    return float4(PIC(mid + z * (1 - k * (0.5 - 0.5 * cos(CYCLE(1))) * 0.8 * smoothstep(0.08, 1.0, length(z)))).rgb, 1);
}
FX(fxStomp)
    const float f = fract(BEAT(6)), e = exp(-f * 7) * k;
    const float2 o = float2(sin(f * 47), cos(f * 61)) * 0.035 * e;
    float3 c = 0;
    for (int n = 0; n < 8; n++) c += PIC(q / (1 + e * (0.22 + 0.03 * n)) + o).rgb;
    return float4(c / 8, 1);
}
FX(fxZoomSteps)
    const float f = fract(BEAT(2)) * 4, n = floor(f), z = mix(n < 0.5 ? 3.0 : n - 1, n, 1 - exp(-(f - n) * 9));
    return float4(PIC(q / (1 + 0.34 * k * z)).rgb, 1);
}
FX(fxCrashZoom)
    const float f = fract(BEAT(2)), e = 1 - exp(-f * 8), w = exp(-f * 7);
    float3 c = 0;
    for (int n = 0; n < 12; n++) c += PIC(mid + (q - mid) / (1 + k * (0.9 * e + 0.05 * n * w))).rgb;
    return float4(c / 12 + 0.3 * w * w, 1);
}
FX(fxOrbit)
    return float4(MIR(q * (1 - 0.14 * k) + 0.07 * k * float2(cos(CYCLE(2)), sin(CYCLE(2)))).rgb, 1);
}
FX(fxRollingShutter)
    return float4(MIR(float2(q.x * (1 - 0.08 * k) + sin(CYCLE(5) + u.y * 5) * 0.06 * k, q.y)).rgb, 1);
}
FX(fxElastic)
    const float f = fract(BEAT(3)), w = exp(-f * 4.5) * cos(f * 24) * k;
    return float4(MIR(q * float2(1 - 0.24 * w, 1 + 0.18 * w)).rgb, 1);
}
FX(fxSway)
    return float4(MIR(turn(q * (1 - 0.2 * k) + float2(0, 0.6), sin(CYCLE(1)) * 0.16 * k) - float2(0, 0.6)).rgb, 1);
}
FX(fxBreathe)
    const float z = 0.5 - 0.5 * cos(CYCLE(1));
    return float4(PIC(q / (1 + 0.28 * k * z)).rgb * (1 + 0.1 * z * k), 1);
}
FX(fxDoubleVision)
    const float2 o = float2(sin(CYCLE(1)), cos(CYCLE(1)) * 0.4) * 0.075 * k;
    return float4((PIC(q + o).rgb + PIC(turn(q, 0.05 * k * sin(CYCLE(1))) - o).rgb) / 2, 1);
}
FX(fxShiver)
    float3 c = 0;
    const float n = floor(BEAT(60));
    for (int m = 0; m < 4; m++) c += PIC(q * 0.97 + (hash2(float2(n, m)) - 0.5) * 0.05 * k).rgb * hue(m / 3.0 + 0.02);
    return float4(mix(c / 1.33, PIC(q).rgb, 0.35), 1);
}
FX(fxTimeWarp)
    // Rows arrive one after another, like a slow scanner.
    const float w = sin(CYCLE(1) - u.y * 7) * 0.5 + sin(CYCLE(1) + u.y * 4) * 0.5;
    return float4(MIR(turn(q, w * 0.22 * k) * (1 - 0.12 * k)).rgb, 1);
}

// MARK: Distortion

FX(fxRipple)
    const float2 z = q - mid;
    const float r = length(z), w = sin(r * 46 - CYCLE(4)) * exp(-r * 1.4);
    return float4(PIC(q + z / max(r, 0.001) * w * 0.022 * k).rgb + w * 0.08 * k, 1);
}
FX(fxDropRings)
    float2 o = 0;
    float shine = 0;
    for (int n = 0; n < 5; n++) {
        const float f = fract(BEAT(2) + n * 0.2), i = floor(BEAT(2) + n * 0.2);
        const float2 e = q - (hash2(float2(n + 1, i)) - 0.5) * asp * 0.9;
        const float r = length(e), x = (r - f * 0.7) * 26, w = sin(x) * exp(-x * x * 0.1) * (1 - f);
        o += e / max(r, 0.001) * w;
        shine += w;
    }
    return float4(PIC(q + o * 0.055 * k).rgb + shine * 0.2 * k, 1);
}
FX(fxWater)
    const float2 g = q * 5;
    const float n = noise(g + float2(t * 0.8, t * 0.4)), m = noise(g * 1.9 - float2(t * 0.6, -t * 0.7)), l = noise(g * 1.3 + 9 + t * 0.5);
    return float4(PIC(q + float2(n - m, l - m) * 0.09 * k).rgb + sq(sq(saturate(n * m * 1.9))) * 0.35 * k, 1);
}
FX(fxPoolLight)
    float2 id, to;
    const float2 w = float2(noise(q * 3 + t * 0.4), noise(q * 3 + 7 - t * 0.35)) * 0.35;
    const float l = exp(-11 * cells((q + w) * 4.2, t * 1.1, id, to)) + 0.55 * exp(-10 * cells((q - w) * 6.5 + 4, t * 1.4, id, to));
    const float3 c = PIC(q + (w - 0.17) * 0.14 * k).rgb;
    return float4(mix(c, c * a.rgb * 1.5, 0.6 * k) + l * 0.4 * k * float3(0.8, 1, 0.95), 1);
}
FX(fxPinch)
    const float2 z = q - mid;
    return float4(PIC(mid + z * (1 + k * 1.7 * exp(-dot(z, z) * 9) * (0.75 + 0.25 * sin(CYCLE(1))))).rgb, 1);
}
FX(fxBulgePulse)
    const float2 z = q - mid;
    return float4(PIC(mid + z * (1 - k * 0.85 * exp(-dot(z, z) * 9) * (0.5 + 0.5 * sin(CYCLE(2))))).rgb, 1);
}
FX(fxVortex)
    const float2 z = q - mid;
    const float r = length(z);
    return float4(PIC(mid + turn(z, k * 7 * exp(-r * 4) * sin(CYCLE(1)))).rgb, 1);
}
FX(fxBlackHole)
    const float2 z = q - mid;
    const float r = length(z), w = atan2(z.y, z.x);
    const float3 c = PIC(mid + turn(z, 0.5 * k / (r * 6 + 0.4)) * (1 - 0.055 * k / (r * r + 0.03))).rgb;
    const float ring = exp(-sq((r - 0.17) * 26)) * (0.55 + 0.45 * noise(float2(w * 2.5 + t * 3, r * 30))) + 0.35 * exp(-sq((r - 0.2) * 9));
    return float4(c * smoothstep(0.09, 0.2, r) + ring * mix(a.rgb, b.rgb, 0.5 + 0.5 * sin(w + CYCLE(1))) * 1.4 * k * smoothstep(0.1, 0.14, r), 1);
}
FX(fxPlanet)
    const float2 c = turn(q, t * 0.35);
    const float r = length(c), w = atan2(c.y, c.x) / TAU + 0.5;
    return float4(at(s, box, float2(abs(w * 2 - 1), pow(r * mix(1.7, 1.15, k), 0.75))).rgb, 1);
}
FX(fxTunnel)
    const float r = length(q), w = atan2(q.y, q.x) / TAU + 0.5;
    const float2 c = float2(abs(fract(w * 2 + t * 0.06) * 2 - 1), log2(r + 0.0001) * 0.55 - t * (0.3 + 0.5 * k));
    return float4(mirrored(s, box, c).rgb * smoothstep(0.02, 0.32, r) * 1.1, 1);
}
FX(fxEndlessZoom)
    const float z = exp2(fract(t * (0.25 + 0.35 * k)));
    const float2 m = abs(q) / asp * 2;
    const float e = max(max(m.x, m.y) / z, 0.0001), n = floor(-log2(e)), f = e * exp2(n);
    return float4(mix(PIC(q / z * exp2(n)).rgb, a.rgb, smoothstep(0.965, 0.98, f)), 1);
}
FX(fxGlassBlocks)
    const float2 g = q * 6.5, i = floor(g), f = g - i - 0.5;
    const float e = max(abs(f.x), abs(f.y)), r2 = dot(f, f);
    const float3 c = PIC((i + 0.5 + f * (1 + k * 3.4 * r2)) / 6.5 + f * 0.05 * k).rgb;
    const float light = smoothstep(0.28, 0.5, e) * (f.y - f.x) * 0.9;
    return float4(c * (1 - 0.55 * k * smoothstep(0.455, 0.495, e)) + light * 0.45 * k, 1);
}
FX(fxRibbedGlass)
    const float x = turn(q, -aim).x * 22, f = fract(x) - 0.5;
    const float2 dir = turn(float2(1, 0), aim);
    float3 c = 0;
    for (int n = 0; n < 5; n++) c += PIC(q + dir * (f * 0.13 * k + (n - 2) * 0.004 * k)).rgb;
    return float4(c / 5 * (1 + 0.32 * k * f) + 0.16 * k * smoothstep(0.42, 0.5, abs(f)), 1);
}
FX(fxFrosted)
    float3 c = 0;
    const float2 grain = floor(q * 260);
    for (int n = 0; n < 12; n++) c += MIR(q + (hash2(grain + n * 3.7) - 0.5) * 0.11 * k).rgb;
    return float4(mix(c / 12, float3(1), 0.10 * k) + (hash(grain) - 0.5) * 0.05 * k, 1);
}
FX(fxShattered)
    float2 id, to;
    const float e = cells(q * 4.2 + 3, 0, id, to), h = hash(id), beat = 0.7 + 0.3 * sin(CYCLE(1));
    const float2 c = turn(q, (h - 0.5) * 0.5 * k * beat) + (hash2(id + 5) - 0.5) * 0.17 * k * beat;
    const float3 col = MIR(c).rgb * (0.82 + 0.36 * h);
    return float4(mix(col, float3(1), 0.8 * k * smoothstep(0.03, 0.004, e)) + 0.12 * k * smoothstep(0.12, 0.0, e) * (h - 0.3), 1);
}
FX(fxRainGlass)
    // Still beads, and drops that run down leaving a clear track.
    float2 o = 0;
    float wet = 0, track = 0;
    for (int n = 0; n < 2; n++) {
        const float2 g = q * (n == 0 ? 13 : 24) + n * 5.3, i = floor(g), h = hash2(i + n * 9), f = g - i - 0.5 - (h - 0.5) * 0.6;
        const float r = (0.12 + 0.2 * h.x) * smoothstep(0.0, 0.25, fract(h.y + t * 0.08)) * step(0.35, hash(i + 31)), m = smoothstep(r, r * 0.75, length(f));
        o = mix(o, -f / max(r, 0.01), m); wet = max(wet, m);
    }
    for (int n = 0; n < 2; n++) {
        const float z = n == 0 ? 7 : 11, x = q.x * z + n * 3.1, i = floor(x), h = hash(i + n * 40);
        const float y = q.y * 0.9 + t * (0.18 + 0.3 * h) + h * 9, j = floor(y), g = fract(y);
        const float2 r2 = hash2(float2(i, j) + n * 17);
        if (r2.x < 0.35) continue;
        const float cx = fract(x) - 0.5 - (r2.y - 0.5) * 0.5 - 0.07 * sin(q.y * 22 + h * 20);
        const float2 m = float2(cx / z, (g - 0.2) / 0.9);
        const float size = 0.021 + 0.014 * r2.x, w = length(m * float2(1, m.y > 0 ? 0.62 : 1)), on = smoothstep(size, size * 0.75, w);
        o = mix(o, -m / size, on); wet = max(wet, on);
        track = max(track, smoothstep(size * 0.8, size * 0.35, abs(m.x)) * step(0.0, m.y) * smoothstep(0.62, 0.0, m.y));
    }
    const float3 foggy = soft(s, box, asp, q, 0.075 * k) * mix(float3(1), float3(0.86, 0.93, 1), k) + 0.03, clear = PIC(q + o * 0.16).rgb;
    const float shine = smoothstep(0.55, 0.95, dot(o, normalize(float2(0.6, -0.8)))) * wet;
    return float4(mix(mix(foggy, PIC(q).rgb, 0.7 * track), clear * (1 - 0.25 * dot(o, o)) + 0.5 * shine, wet), 1);
}
FX(fxStretch)
    const float2 c = turn(q, -aim);
    const float e = asp.x * (0.12 + 0.22 * (0.5 + 0.5 * sin(CYCLE(1))) + 0.2 * (1 - k));
    return float4(PIC(turn(float2(clamp(c.x, -e, e), c.y), aim)).rgb, 1);
}
FX(fxLiquid)
    const float2 g = q * 2.2, w = float2(clouds(g + t * 0.3), clouds(g + 5.2 - t * 0.24)) - 0.5;
    const float2 z = float2(clouds(g + 3 * w + 1.7 + t * 0.15), clouds(g + 3 * w + 8.3)) - 0.5;
    return float4(MIR(q + z * 0.75 * k).rgb * (1 + 0.5 * k * z.x), 1);
}
FX(fxFlag)
    const float x = q.x * 7 - t * 5 + q.y * 1.5, w = sin(x) + 0.5 * sin(x * 1.7 + q.y * 4), slope = cos(x) + 0.85 * cos(x * 1.7 + q.y * 4);
    return float4(MIR(q * (1 - 0.06 * k) + float2(0.012 * slope, 0.035 * w) * k).rgb * (1 + 0.24 * k * slope), 1);
}
FX(fxZigzag)
    const float w = abs(fract(q.y * 8 + BEAT(2)) - 0.5) * 2 - 0.5;
    return float4(MIR(float2(q.x + w * 0.09 * k, q.y)).rgb * (1 + 0.16 * k * sign(fract(q.y * 8 + BEAT(2)) - 0.5)), 1);
}
FX(fxMagnifier)
    const float2 m = asp * float2(0.27 * cos(CYCLE(1)), 0.27 * sin(CYCLE(1))), h = q - m;
    const float r = length(h), size = 0.2, in = smoothstep(size, size - 0.006, r);
    float3 c = PIC(q).rgb * (1 - 0.45 * smoothstep(size * 1.35, size * 0.95, length(h + float2(-0.01, 0.025))));
    c = mix(c, PIC(m + h / (1 + 1.4 * k) * (1 + 0.5 * sq(r / size))).rgb * 1.05, in);
    return float4(mix(c, float3(0.93), smoothstep(0.012, 0.006, abs(r - size)) ) + 0.18 * in * smoothstep(0.1, 0.0, length(h - float2(-0.08, 0.09))), 1);
}
FX(fxCrystalBall)
    const float size = 0.38, r = length(q) / size;
    const float3 back = soft(s, box, asp, q, 0.12) * 0.55;
    if (r > 1.02) return float4(back, 1);
    const float z = sqrt(max(1 - r * r, 0.0));
    const float2 c = -q * (2.0 - 0.9 * z) * (0.6 + 0.6 * k) + float2(0.05 * sin(CYCLE(1)), 0);
    const float3 ball = MIR(c).rgb * (0.55 + 0.5 * z) + 0.4 * pow(1 - z, 3) + 0.7 * smoothstep(0.16, 0.0, length(q / size - float2(-0.4, 0.5)));
    return float4(mix(ball, back, smoothstep(0.98, 1.02, r)), 1);
}
FX(fxFacets)
    const float2 g = turn(q, 0.3) * 7, i = floor(g), f = g - i;
    const float2 id = i * 2 + (fmod(abs(i.x + i.y), 2.0) < 0.5 ? step(f.x, f.y) : step(1 - f.x, f.y));
    const float2 h = hash2(id) - 0.5;
    return float4(MIR(q + h * 0.2 * k * (0.75 + 0.25 * sin(CYCLE(1) + h.x * 20))).rgb * (1 + 0.45 * k * (hash(id + 3) - 0.5)), 1);
}
FX(fxPrism)
    float3 c = 0;
    for (int n = 0; n < 6; n++) c += PIC(q + 0.075 * k * float2(cos(n * TAU / 6 + CYCLE(1)), sin(n * TAU / 6 + CYCLE(1)))).rgb * hue(n / 6.0);
    return float4(mix(PIC(q).rgb, c / 3, 0.85), 1);
}
FX(fxWobble)
    const float2 z = q - mid;
    const float w = atan2(z.y, z.x);
    return float4(MIR(mid + z * (1 + 0.16 * k * sin(w * 5 + CYCLE(3)) * smoothstep(0.0, 0.4, length(z)))).rgb, 1);
}
FX(fxPassingWave)
    const float x0 = (fract(BEAT(2)) * 1.6 - 0.8) * asp.x, dx = q.x - x0, w = exp(-dx * dx * 34);
    return float4(PIC(float2(q.x - dx * w * 0.95 * k, q.y * (1 - 0.18 * w * k))).rgb + 0.12 * w * k, 1);
}
FX(fxWoodGrain)
    // Rings that bend the picture like the lines in cut wood.
    const float r = length(q * float2(1, 0.45) + 0.12 * (clouds(q * 2) - 0.5)) * 22 - t * 1.2;
    return float4(PIC(q + normalize(q + 0.0001) * sin(r * 1.0) * 0.03 * k).rgb * (1 + 0.18 * k * cos(r)), 1);
}
FX(fxMirrorBall)
    const float size = 0.4, r = length(q);
    const float2 g = turn(q, t * 0.25) * 7, i = floor(g);
    float3 c = soft(s, box, asp, q, 0.1) * 0.35 + step(0.55, hash(i)) * smoothstep(0.24, 0.08, length(g - i - 0.5)) * mix(a.rgb, hue(hash(i + 3)), 0.6) * 0.75 * k;
    if (r < size) {
        const float z = sqrt(size * size - r * r), y = asin(q.y / size), x = atan2(q.x, z) + t * 0.5;
        const float2 m = float2(x * floor(1 + 13 * cos(y)) / 1.5, y * 8.5), j = floor(m), f = m - j - 0.5;
        const float h = hash(j), glint = pow(0.5 + 0.5 * sin(CYCLE(round(1 + 2 * h)) + h * 50), 12);
        c = MIR((hash2(j + 2) - 0.5) * asp + q * 0.3).rgb * (0.3 + 0.8 * h) * (0.45 + 0.55 * z / size) + glint * 0.9;
        c *= 1 - 0.85 * smoothstep(0.40, 0.49, max(abs(f.x), abs(f.y)));
    }
    return float4(c, 1);
}

// MARK: Split and mirror

FX(fxTwoRows)
    const bool top = u.y > 0.5;
    const float2 c = float2(u.x + (top ? 1 : -1) * 0.1 * k * sin(CYCLE(1)), 0.25 + fract(u.y * 2) * 0.5);
    const float3 col = mirrored(s, box, (c - 0.5) / (1 + (top ? 0.0 : 0.25 * k)) + 0.5).rgb;
    return float4(mix(col, a.rgb, smoothstep(0.006, 0.004, abs(u.y - 0.5))), 1);
}
FX(fxThreeStrips)
    const float i = floor(u.x * 3), f = fract(u.x * 3), z = 1.0 + 0.25 * k * (0.5 + 0.5 * sin(CYCLE(1) + i * 2.1));
    const float2 c = float2((f - 0.5) / 3 / z + 0.5 + (i - 1) * 0.33 * (1 - k * 0.7), (u.y - 0.5) / z + 0.5 + 0.12 * k * sin(CYCLE(1) + i * 1.4));
    return float4(mix(mirrored(s, box, c).rgb, a.rgb, smoothstep(0.018, 0.012, min(f, 1 - f)) * step(0.001, i * f + (2 - i) * (1 - f))), 1);
}
FX(fxDiagonalSplit)
    const float w = dot(q, normalize(float2(1, 0.55))) + 0.12 * sin(CYCLE(1)) * k;
    const float3 one = PIC(q / 1.05 - float2(0.04, 0)).rgb, two = PIC(q / (1 + 0.6 * k) + float2(0.03, 0)).rgb;
    return float4(mix(w < 0 ? one : mix(two, float3(lum(two)), 0.85), a.rgb, smoothstep(0.009, 0.006, abs(w))), 1);
}
FX(fxLake)
    const float line = -0.12 * asp.y;
    if (q.y > line) return PIC(q);
    const float deep = line - q.y, w = sin(deep * 90 / (1 + deep * 6) - CYCLE(2)) + 0.6 * sin(deep * 60 + q.x * 9 + CYCLE(1));
    const float3 c = PIC(float2(q.x + w * 0.012 * (0.4 + deep * 4) * k, line + deep * 1.15)).rgb;
    return float4(mix(c, a.rgb, 0.22 * k) * (0.86 - 0.7 * deep) + 0.05 * w * k * smoothstep(0.0, 0.1, deep), 1);
}
FX(fxQuadMirror)
    return float4(MIR(abs(turn(q, 0.35 * k * sin(CYCLE(0.5)))) - 0.12 * k).rgb, 1);
}
FX(fxMirrorWalk)
    const float w = asp.x * 0.32 * k * sin(CYCLE(1));
    const float2 c = turn(q, -aim), z = float2(w - abs(c.x - w), c.y);
    return float4(MIR(turn(z, aim)).rgb, 1);
}
FX(fxKaleido)
    // v mirrors around the focus point.
    const float2 z = turn(q - mid, t * 0.25);
    const float spin = 1.15 + 0.5 * sin(CYCLE(0.5));
    const float wedge = TAU / max(v, 2.0), w = abs(fract(atan2(z.y, z.x) / wedge + 0.5) - 0.5) * wedge;
    return float4(MIR(turn(length(z) * float2(cos(w), sin(w)) * (1.7 - 0.7 * k), spin) + float2(0.05 * sin(CYCLE(0.5)), 0.02)).rgb, 1);
}
FX(fxHexagons)
    const float2 g = q * 4.6, h1 = float2(1, 1.7320508), i1 = (fract(g / h1) - 0.5) * h1, i2 = (fract(g / h1 + 0.5) - 0.5) * h1, f = dot(i1, i1) < dot(i2, i2) ? i1 : i2, id = g - f;
    const float2 e = abs(f);
    const float rim = max(e.x, dot(e, float2(0.5, 0.8660254))), w = sin(CYCLE(1) - length(id) * 1.4) * k;
    const float3 c = MIR(id / 4.6 + f / 4.6 * (1 - 0.8 * w)).rgb * (1 + 0.25 * w);
    return float4(mix(c, a.rgb, smoothstep(0.455, 0.48, rim)), 1);
}
FX(fxRings)
    const float2 z = q - mid;
    const float i = floor(length(z) * 9), w = (fmod(i, 2.0) < 0.5 ? 1 : -1) * k * 1.1 * sin(CYCLE(1) + i * 0.35);
    return float4(MIR(mid + turn(z, w)).rgb * (1 - 0.25 * k * smoothstep(0.88, 1.0, fract(length(z) * 9))), 1);
}
FX(fxFlipTiles)
    const float2 g = q * 5, i = floor(g), f = g - i - 0.5;
    const float w = clamp(sin(CYCLE(1) - (i.x + i.y) * 0.45) * 2.2 + 0.9, -1.0, 1.0), x = f.x / max(abs(w), 0.02);
    if (abs(x) > 0.5) return float4(0.03, 0.03, 0.04, 1);
    const float3 c = MIR((i + 0.5 + float2(x, f.y)) / 5).rgb;
    return float4(mix(c, mix(a.rgb, b.rgb, lum(c)), w < 0 ? k : 0) * (0.55 + 0.45 * abs(w)), 1);
}
FX(fxBlinds)
    const float2 c = turn(q, -aim);
    const float x = c.y * 9, i = floor(x), f = x - i, open = 0.5 + 0.5 * sin(CYCLE(1) - i * 0.35);
    return float4(abs(f - 0.5) < mix(0.5, open * 0.5, k) ? PIC(q).rgb : MIR(q / 1.8 + 0.05).rgb * 0.55 * (0.6 + f), 1);
}
FX(fxPhotoBooth)
    const float2 i = floor(u * 2), f = fract(u * 2);
    const float n = i.x + 2 * (1 - i.y), beat = floor(BEAT(9)), on = fmod(beat, 4.0) == n ? 1 : 0, z = 1 + 0.25 * k * on * exp(-fract(BEAT(9)) * 3);
    const float3 c = at(s, box, (f - 0.5) / z + 0.5).rgb, tint = mix(hue(n * 0.27 + 0.92) * 0.25, 0.6 + 0.4 * hue(n * 0.27 + 0.05), lum(c) * 1.1);
    return float4(mix(tint, c, on) * step(0.012, min(min(f.x, f.y), min(1 - f.x, 1 - f.y))), 1);
}
FX(fxPhotoMosaic)
    const float2 g = q * (34 - 14 * k), i = floor(g), f = g - i;
    const float3 big = MIR((i + 0.5) / (34 - 14 * k)).rgb, small = at(s, box, f).rgb;
    return float4(big * (0.45 + 0.95 * lum(small)) * step(0.03, min(f.x, f.y)), 1);
}
FX(fxSlices)
    const float2 c = turn(q, -aim - 0.45);
    const float i = floor(c.y * 6.5), w = sin(CYCLE(1) + i * 1.9);
    return float4(MIR(turn(c + float2(w * 0.12 * k, 0), aim + 0.45)).rgb * (1 - 0.35 * k * smoothstep(0.9, 1.0, fract(c.y * 6.5))), 1);
}
FX(fxPanes)
    const float2 g = u * 3, i = floor(g), f = g - i;
    const float n = floor(BEAT(4)), e = smoothstep(0.0, 0.35, fract(BEAT(4)));
    const float2 o = mix(hash2(i + n * 7), hash2(i + n * 7 + 7), e) - 0.5;
    const float z = 1 + 0.9 * k * mix(hash(i + n), hash(i + n + 1), e);
    return float4(mirrored(s, box, ((i + f) / 3 - 0.5) / z + 0.5 + o * 0.22 * k).rgb * step(0.02, min(min(f.x, f.y), min(1 - f.x, 1 - f.y))), 1);
}
FX(fxShapeWindow)
    // v: circle, heart, star, diamond, square.
    const float r = 0.37 * (1 + 0.05 * sin(CYCLE(2))), e = shape(q - mid, v, r);
    const float3 back = mix(soft(s, box, asp, q / 1.5, 0.12), a.rgb, 0.45 * k) * (1 - 0.35 * smoothstep(0.12, 0.0, shape(q - mid + float2(-0.01, 0.025), v, r)));
    return float4(mix(mix(back, PIC(q).rgb, smoothstep(0.003, -0.003, e)), b.rgb, smoothstep(0.012, 0.008, abs(e))), 1);
}
FX(fxComicPanels)
    const float one = q.y - 0.16 * asp.y - q.x * 0.22, two = q.x + 0.03 - q.y * 0.18;
    const int n = one > 0 ? 0 : two < 0 ? 1 : 2;
    const float beat = floor(BEAT(4)), on = fmod(beat, 3.0) == n ? 1 - 0.6 * fract(BEAT(4)) : 0;
    const float2 c = n == 0 ? (q - float2(0, 0.33 * asp.y)) / 1.15 + float2(0, 0.2 * asp.y) : n == 1 ? (q + float2(0.25, 0.2)) / 1.9 + float2(0, 0.12) : (q - float2(0.24, -0.2)) / 1.4 - float2(0, 0.05);
    const float gap = min(abs(one), one > 0 ? 9.0 : abs(two)), rim = min(asp.x / 2 - abs(q.x), asp.y / 2 - abs(q.y));
    const float3 col = MIR(c / (1 + 0.15 * k * on)).rgb;
    return float4(mix(mix(col, a.rgb, smoothstep(0.022, 0.018, min(gap, rim))), float3(0.05), smoothstep(0.018, 0.021, min(gap, rim)) * smoothstep(0.029, 0.026, min(gap, rim))), 1);
}
FX(fxNested)
    float3 c = PIC(q).rgb * 0.85;
    for (int n = 1; n < 6; n++) {
        const float z = pow(0.8, n);
        const float2 h = turn(q - mid * n * 0.2, 0.16 * n * k * sin(CYCLE(1) - n * 0.35)) / z;
        const float e = roundBox(h, asp / 2, 0.03);
        c = mix(c * (1 - 0.35 * smoothstep(0.09, 0.0, e)), PIC(h).rgb, smoothstep(0.003, -0.003, e));
    }
    return float4(c, 1);
}
FX(fxVideoWall)
    const float2 c = sheet(q * 1.15, float3(0.5 * k, -0.28 * k, 0.12 * k), 1.5).xy * 2.6;
    const float col = floor(c.x / asp.x + 0.5), y = c.y / asp.y + (fmod(abs(col), 2.0) < 0.5 ? 1 : -1) * t * 0.32 + col * 0.37;
    const float2 f = float2(fract(c.x / asp.x + 0.5), fract(y));
    const float in = smoothstep(0.004, -0.004, roundBox((f - 0.5) * asp, asp / 2 - 0.022, 0.05));
    return float4(mix(float3(0.03, 0.03, 0.05), at(s, box, f).rgb, in) * (1.08 - 0.45 * length(q)), 1);
}

// MARK: Lighting

FX(fxAnamorphic)
    float3 add = 0;
    for (int n = -16; n <= 16; n++) {
        const float3 c = PIC(q + float2(n * 0.024, 0)).rgb;
        add += sq(smoothstep(0.68, 1.0, lum(c))) * exp(-abs(n) * 0.14);
    }
    return float4(screened(PIC(q).rgb, add * a.rgb * 0.34 * k * (0.9 + 0.1 * sin(CYCLE(3)))), 1);
}
FX(fxStarGlint)
    float3 add = 0;
    for (int w = 0; w < 6; w++) {
        const float2 dir = float2(cos(w * TAU / 6 + 0.26 + 0.15 * sin(CYCLE(1))), sin(w * TAU / 6 + 0.26 + 0.15 * sin(CYCLE(1))));
        for (int n = 1; n < 9; n++) add += PIC(q + dir * n * 0.014).rgb * sq(smoothstep(0.76, 1.0, lum(PIC(q + dir * n * 0.014).rgb))) * exp(-n * 0.32);
    }
    return float4(screened(PIC(q).rgb, add * a.rgb * 0.5 * k * (0.8 + 0.2 * sin(CYCLE(4) + q.x * 20))), 1);
}
FX(fxGodRays)
    const float2 sun = mid + float2(0.28 * sin(CYCLE(0.5)), 0.42 * asp.y);
    float3 add = 0;
    const float j = hash(q * 719.0);
    for (int n = 0; n < 30; n++) { const float3 c = PIC(mix(q, sun, (n + j) / 30 * 0.8)).rgb; add += c * smoothstep(0.45, 0.95, lum(c)) * exp(-n * 0.05); }
    return float4(screened(PIC(q).rgb * (1 - 0.2 * k), add * a.rgb * 0.13 * k + a.rgb * 0.18 * k * exp(-length(q - sun) * 2.6)), 1);
}
FX(fxLensFlare)
    const float2 sun = mid + asp * float2(0.36 * cos(CYCLE(0.5) + 2.2), 0.3 + 0.04 * sin(CYCLE(1))), z = q - sun;
    float3 c = PIC(q).rgb, add = a.rgb * (0.022 / (length(z) + 0.02) + 0.35 * exp(-length(z) * 7) + 0.6 * exp(-abs(z.y) * 130) * exp(-abs(z.x) * 3.2));
    const float w = atan2(z.y, z.x);
    add += a.rgb * 0.16 * pow(0.5 + 0.5 * sin(w * 9 + sin(w * 4) * 2), 4) * exp(-length(z) * 6);
    for (int n = 1; n < 8; n++) {
        const float2 h = q - sun * (1 - n * 0.33); const float r = 0.025 + 0.05 * hash(n * 1.7), e = length(h);
        add += (0.35 + 0.65 * hue(n * 0.17 + 0.05)) * (0.22 * smoothstep(r, r * 0.86, e) + 0.2 * smoothstep(0.012, 0.0, abs(e - r))) * (n % 2 == 0 ? 1.0 : 0.6);
    }
    add += hue(length(z) * 3.4 - 1.1) * 0.12 * smoothstep(0.03, 0.0, abs(length(z) - 0.42));
    return float4(screened(c, add * k * 1.35), 1);
}
FX(fxRainbowLight)
    const float x = dot(q, float2(cos(aim + 0.6), sin(aim + 0.6))) + 0.12 * (noise(q * 2.4 + t * 0.3) - 0.5) - 0.26 * sin(CYCLE(0.5));
    return float4(screened(PIC(q).rgb, hue(0.5 - x * 2.1) * exp(-x * x * 16) * (0.55 + 0.45 * noise(q * 3 - t * 0.5)) * k * 0.95), 1);
}
FX(fxFilmBurn)
    const float n = clouds(q * 1.7 + float2(t * 0.55, -t * 0.3)), side = abs(q.x * 0.95 + 0.2 * sin(CYCLE(1))) / asp.x, h = saturate(n * 1.25 + side * 1.15 - 0.98 + 0.28 * sin(CYCLE(1)) + 0.35 * k);
    const float3 fire = float3(smoothstep(0.0, 0.4, h), sq(smoothstep(0.12, 0.85, h)), sq(sq(smoothstep(0.35, 1.0, h))));
    return float4(screened(PIC(q).rgb, fire * mix(float3(1), a.rgb, 0.35) * (0.5 + 0.6 * k)), 1);
}
FX(fxAurora)
    const float x = q.x * 2.2, n = clouds(float2(x + t * 0.14, t * 0.09)), y = q.y - 0.02 - 0.5 * (n - 0.42), rays = 0.35 + 0.65 * pow(noise(float2(x * 9 + n * 9, t * 0.8)), 1.6);
    const float h = smoothstep(-0.03, 0.04, y) * exp(-max(y, 0.0) * 5.2) * rays;
    return float4(screened(PIC(q).rgb * (1 - 0.3 * k), mix(a.rgb, b.rgb, smoothstep(0.02, 0.36, y)) * h * 2.3 * k), 1);
}
FX(fxSirens)
    const float f = fract(BEAT(5)), beat = step(0.35, fract(f * 6)), left = f < 0.5 ? beat : 0, right = f < 0.5 ? 0 : beat;
    const float3 add = a.rgb * left * exp(-length(q - float2(-0.62, 0.2) * asp) * 1.9) + b.rgb * right * exp(-length(q - float2(0.62, 0.2) * asp) * 1.9);
    const float3 c = PIC(q).rgb * (1 - 0.45 * k);
    return float4(screened(c * (1 + add * 1.6), add * 0.85 * k), 1);
}
FX(fxDisco)
    float3 light = 0;
    for (int n = 0; n < 8; n++) {
        const float2 h = asp * 0.5 * float2(sin(CYCLE(0.5 + 0.5 * fmod(float(n), 2.0f)) + n * 1.9), cos(CYCLE(0.5 + 0.5 * fmod(n + 1.0f, 2.0f)) + n * 2.7));
        light += hue(n * 0.37 + t * 0.08) * smoothstep(0.2, 0.05, length(q - h));
    }
    const float3 c = PIC(q).rgb;
    return float4(c * (1 - 0.55 * k) + c * light * 1.3 * k + light * 0.16 * k, 1);
}
FX(fxLasers)
    float3 add = 0;
    for (int n = 0; n < 9; n++) {
        const float2 o = float2((n % 3 - 1) * 0.42 * asp.x, 0.56 * asp.y);
        const float w = -TAU / 4 + 0.85 * sin(CYCLE(0.5 + 0.5 * fmod(float(n), 2.0f)) + n * 1.31), side = abs((q.x - o.x) * sin(w) - (q.y - o.y) * cos(w));
        add += mix(mix(a.rgb, b.rgb, n / 8.0), hue(n * 0.21 + t * 0.1), 0.5) * (0.0032 / (side + 0.0014) + 0.22 * exp(-side * 24));
    }
    return float4(screened(PIC(q).rgb * (1 - 0.45 * k), add * (0.6 + 0.4 * noise(q * 5 + t)) * k), 1);
}
FX(fxNeonFrame)
    const float e = abs(roundBox(q, asp / 2 - 0.075, 0.06)), w = atan2(q.y, q.x) / TAU, on = 0.82 + 0.18 * step(0.25, noise(float2(t * 11, 2)));
    const float3 c = mix(a.rgb, b.rgb, 0.5 + 0.5 * sin((w - t * 0.35) * TAU));
    return float4(screened(PIC(q).rgb * (1 - 0.3 * k), (c * (0.007 / (e + 0.004) + 0.3 * exp(-e * 13)) + smoothstep(0.006, 0.002, e)) * on * k), 1);
}
FX(fxCandle)
    const float n = noise(float2(t * 5, 1)) * 0.6 + noise(float2(t * 13, 7)) * 0.4;
    const float2 h = float2(0.06 * (noise(float2(t * 3, 4)) - 0.5), -0.42 * asp.y);
    const float l = exp(-length(q - h) * (1.7 - 0.5 * n)) * (1.1 + 0.6 * n);
    return float4(PIC(q).rgb * mix(float3(1), float3(1.25, 0.86, 0.5) * l * 1.9 + 0.05, k) + a.rgb * 0.1 * k * l, 1);
}
FX(fxColourStrobe)
    const float n = floor(BEAT(18)), f = fract(BEAT(18));
    const float3 c = PIC(q).rgb;
    return float4(mix(c, (lum(c) * 0.55 + c * 0.6) * (0.35 + 1.5 * hue(hash(n))) * (f < 0.6 ? 1.0 : 0.35), k), 1);
}
FX(fxWindowLight)
    const float2 c = turn(q - float2(0.05 * sin(CYCLE(0.5)), 0), 0.28) * float2(1, 1.1);
    const float pane = smoothstep(0.012, -0.012, roundBox(c, float2(0.36, 0.44), 0.01)), bars = smoothstep(0.0, 0.25, sin(c.y * 46 + 0.6 * sin(CYCLE(0.5))) + 0.45), cross = smoothstep(0.012, 0.02, abs(c.x));
    const float l = pane * bars * cross;
    return float4(PIC(q).rgb * mix(1.0, 0.42 + 1.0 * l, k) * mix(float3(1), mix(float3(0.8, 0.87, 1), a.rgb * 1.12, l), k), 1);
}
FX(fxLeafShadows)
    const float2 g = q * 2.6 + float2(0.12 * sin(CYCLE(1)), 0.08 * sin(CYCLE(1)));
    const float n = clouds(g + 0.6 * float2(noise(g * 2.2), noise(g * 2.2 + 9)) + 0.05 * sin(CYCLE(1))), l = smoothstep(0.42, 0.58, n);
    return float4(PIC(q).rgb * mix(float3(1), mix(float3(0.36, 0.42, 0.5), a.rgb * 1.22, l), k), 1);
}
FX(fxSpotlight)
    const float2 h = mid + asp * float2(0.26 * sin(CYCLE(1)), 0.2 * sin(CYCLE(1) + 1));
    const float r = length(q - h), l = smoothstep(0.33, 0.2, r);
    const float2 o = float2(h.x * 0.3, 0.62 * asp.y), dir = normalize(h - o), z = q - o;
    const float along = dot(z, dir), beam = smoothstep(1.0, 0.0, abs(z.x * dir.y - z.y * dir.x) / max(along * 0.38, 0.001)) * step(0, along) * step(along, length(h - o));
    return float4(PIC(q).rgb * mix(1.0, 0.13 + 1.15 * l, k) + a.rgb * 0.14 * k * beam, 1);
}
FX(fxHalo)
    const float2 z = q - mid;
    const float r = length(z), w = atan2(z.y, z.x), e = abs(r - 0.34 - 0.008 * sin(w * 6 + CYCLE(2)));
    const float3 c = mix(a.rgb, b.rgb, 0.5 + 0.5 * sin(w + CYCLE(1)));
    return float4(screened(PIC(q).rgb, (c * (0.0065 / (e + 0.004)) + 0.6 * smoothstep(0.006, 0.0, e)) * (0.45 + 0.55 * pow(0.5 + 0.5 * sin(w * 2 - CYCLE(2)), 2)) * k * 1.3), 1);
}
FX(fxLightning)
    const float n = floor(BEAT(4)), f = fract(BEAT(4)), on = step(0.3, hash(n + 3)), flash = on * exp(-f * 7) * (0.6 + 0.4 * step(0.5, fract(f * 11)));
    float3 add = 0;
    for (int i = 0; i < 3; i++) {
        const float x = (hash(n * 3 + i) - 0.5) * asp.x * 0.8 + 0.5 * (noise(float2(q.y * 2.5 + i * 7, n)) - 0.5) + 0.12 * (noise(float2(q.y * 11 + i * 3, n + 5)) - 0.5) + 0.03 * (noise(float2(q.y * 40, n + 9)) - 0.5);
        add += a.rgb * (0.0032 / (abs(q.x - x) + 0.0014) + 0.12 * exp(-abs(q.x - x) * 14)) * smoothstep(-0.5 + 0.5 * hash(n + i * 5), -0.3 + 0.5 * hash(n + i * 5), q.y / asp.y) * (i == 0 ? 1.0 : 0.45);
    }
    return float4(screened(PIC(q).rgb * mix(float3(1), float3(0.42, 0.48, 0.66), k) * (1 + 0.9 * flash * k), add * flash * 1.6 * k), 1);
}
FX(fxPaparazzi)
    float3 add = 0; float all = 0;
    for (int n = 0; n < 7; n++) {
        const float x = t * 2.1 + n * 0.143, i = floor(x), f = fract(x), l = exp(-f * 9) * step(0.35, hash(float2(n, i)));
        const float2 h = (hash2(float2(n + 9, i)) - 0.5) * asp * float2(0.95, 0.8), z = q - h;
        add += l * (0.026 / (length(z) + 0.012) + exp(-abs(z.x) * 120) * exp(-abs(z.y) * 5.5) + exp(-abs(z.y) * 120) * exp(-abs(z.x) * 5.5));
        all += l;
    }
    return float4(screened(PIC(q).rgb * (1 + 0.22 * all * k), add * a.rgb * k * 1.3), 1);
}
FX(fxLightRibbons)
    float3 add = 0;
    for (int n = 0; n < 6; n++) {
        const float y = 0.26 * sin(q.x * (1.6 + 0.3 * n) + CYCLE(1) + n * 0.9) + 0.09 * sin(q.x * 5 - CYCLE(1) + n * 2), e = abs(q.y - y * asp.y);
        add += mix(a.rgb, b.rgb, 0.5 + 0.5 * sin(n * 1.2 + q.x * 3 + CYCLE(1))) * (0.0024 / (e + 0.0016) + 0.08 * exp(-e * 22)) * (0.35 + 0.65 * pow(0.5 + 0.5 * sin(q.x * 3 - CYCLE(1) + n * 1.7), 2));
    }
    return float4(screened(PIC(q).rgb * (1 - 0.3 * k), add * k * 1.4), 1);
}
FX(fxNeonOutline)
    const float3 e = edge(s, box, asp, q, 0.004), wide = edge(s, box, asp, q, 0.011);
    const float3 c = mix(mix(a.rgb, b.rgb, 0.5 + 0.5 * sin(atan2(e.y, e.x) + CYCLE(1))), hue(atan2(e.y, e.x) / TAU + t * 0.15), v);
    return float4(screened(PIC(q).rgb * (1 - 0.86 * k), (c * smoothstep(0.25, 1.4, e.z) * 1.3 + c * 0.5 * smoothstep(0.3, 2.2, wide.z) + 0.45 * smoothstep(1.2, 2.6, e.z)) * k * 1.2), 1);
}
FX(fxSunCorner)
    const float2 h = float2(0.52 * asp.x, 0.5 * asp.y);
    const float r = length(q - h), n = 0.9 + 0.1 * noise(float2(t * 3, 0));
    const float3 c = PIC(q).rgb;
    return float4(mix(c, screened(c, a.rgb * exp(-r * 1.5) * 1.25 * n) * mix(float3(1), float3(1.06, 1, 0.9), exp(-r)), k) + 0.05 * k * exp(-r * 0.8), 1);
}

// MARK: Sparkle

FX(fxGlitter)
    float3 c = PIC(q).rgb; float add = 0;
    for (int n = 0; n < 2; n++) {
        const float z = n == 0 ? 17 : 29; const float2 g = q * z + n * 13.7, i = floor(g), h = hash2(i), o = (h - 0.5) * 0.7, f = g - i - 0.5 - o;
        const float on = smoothstep(0.28, 0.72, lum(PIC((i + 0.5 + o - n * 13.7) / z).rgb)), w = pow(0.5 + 0.5 * sin(CYCLE(round(1 + 2.5 * h.x)) + h.y * 40), 6);
        add += on * w * (exp(-dot(f, f) * 70) + 0.85 * (exp(-abs(f.x) * 34) * exp(-abs(f.y) * 6.5) + exp(-abs(f.y) * 34) * exp(-abs(f.x) * 6.5)));
    }
    return float4(screened(c, a.rgb * add * 1.5 * k), 1);
}
// Stars that open, turn a little and close again. They like bright places best. v = 1 gives every star its own colour.
FX(fxSparkle)
    float3 add = 0;
    for (int n = 0; n < 2; n++) {
        const float z = n == 0 ? 3.4 : 6.1; const float2 g = q * z + n * 5.3, home = floor(g);
        // A star reaches into the cells around it.
        for (int y = -1; y < 2; y++) for (int x = -1; x < 2; x++) {
            const float2 i = home + float2(x, y);
            const float own = hash(i + n * 17.0), beat = BEAT(3) + own, turnNo = floor(beat) - 3 * floor(floor(beat) / 3), life = fract(beat);
            const float2 h = hash2(i + turnNo * 31.7 + n * 9.1), o = (h - 0.5) * 0.8, f = turn(g - i - 0.5 - o, 0.5 * (life - 0.5) + 0.25 * (h.x - 0.5));
            const float bright = smoothstep(0.3, 0.85, lum(PIC((i + 0.5 + o - n * 5.3) / z).rgb));
            if (hash(i + turnNo * 7.3 + 3.1) > 0.28 + 0.62 * bright) continue;
            const float open = sin(life * TAU / 2), size = (0.13 + 0.22 * h.y * h.y) * open * (0.75 + 0.45 * k);
            const float2 e = abs(f) / max(size, 1e-3);
            const float core = exp(-dot(e, e) * 7), rays = exp(-e.x * 13 - e.y * 2.1) + exp(-e.y * 13 - e.x * 2.1), glow = 0.16 * exp(-length(e) * 1.7);
            const float3 tone = v > 0.5 ? 0.25 + 0.75 * hue(own + turnNo * 0.37) : a.rgb;
            add += open * (0.45 + 0.55 * bright) * (tone * (rays + glow + core) + core * 0.8);
        }
    }
    return float4(screened(PIC(q).rgb, add * (0.55 + 0.75 * k)), 1);
}
// Far flakes are small and sharp, near ones large, quick and out of focus.
FX(fxSoftSnow)
    float add = 0;
    for (int n = 0; n < 6; n++) {
        const float near = n / 5.0, z = mix(17.0, 3.2, sqrt(near));
        const float2 g = q * z + float2(t * 0.10 * z * (0.3 + near), t * z * (0.13 + 0.24 * near)) + n * 11.3, i = floor(g), h = hash2(i + n * 19.0);
        if (h.x < 0.38) continue;
        const float2 o = (hash2(i + 5.7 + n) - 0.5) * 0.42 + float2(0.09 * sin(CYCLE(1) * (0.5 + h.y) + h.x * 40), 0);
        const float r = 0.075 + 0.085 * h.y, e = length(g - i - 0.5 - o);
        add += smoothstep(r, r * mix(0.45, 0.0, near), e) * mix(0.95, 0.42, near) * (0.55 + 0.45 * h.y);
    }
    return float4(screened(PIC(q).rgb, a.rgb * saturate(add) * (0.45 + 0.75 * k)), 1);
}
FX(fxFireflies)
    float3 add = 0;
    for (int n = 0; n < 26; n++) {
        const float2 h = hash2(float2(n, 3)), o = (h - 0.5) * asp * 1.05 + 0.09 * float2(sin(CYCLE(0.5 + 0.5 * step(0.5, h.x)) + n), cos(CYCLE(0.5 + 0.5 * step(0.5, h.y)) + n * 2)), z = q - o;
        add += a.rgb * pow(0.5 + 0.5 * sin(CYCLE(1) + n * 2.4), 2) * (0.0005 / (dot(z, z) + 0.00016) + 0.24 * exp(-length(z) * 20));
    }
    return float4(screened(PIC(q).rgb * (1 - 0.35 * k), add * k * 0.75), 1);
}
FX(fxFireworks)
    float3 add = 0;
    for (int n = 0; n < 5; n++) {
        const float x = t * 0.75 + n * 0.2, i = floor(x), f = fract(x);
        const float2 o = (hash2(float2(n + 2, i)) - 0.5) * asp * float2(0.85, 0.5) + float2(0, 0.14 * asp.y);
        float2 z = q - o; z.y += f * f * 0.13;
        const float w = (atan2(z.y, z.x) / TAU + 0.5) * 30, j = fmod(floor(w + 0.5), 30.0), h = hash(float2(j, n * 31 + i * 7)), r = length(z), far = (1 - exp(-f * 4.5)) * 0.34 * (0.5 + 0.5 * h);
        const float across = (w - floor(w + 0.5)) / 30 * TAU * r, fade = pow(1 - f, 1.4) * smoothstep(0.0, 0.03, f);
        add += mix(hue(hash(n + i * 3.0)), hue(hash(n + i * 5.0 + 1)), step(0.5, h)) * fade * (0.00012 / (sq(r - far) + across * across + 0.00003) + step(r, far) * 0.55 * exp(-(far - r) * 13) * exp(-across * across * 26000));
        add += fade * 0.5 * exp(-f * 16) * exp(-r * 9);
    }
    return float4(screened(PIC(q).rgb * (1 - 0.4 * k), add * k * 1.3), 1);
}
FX(fxMeteors)
    float3 add = 0;
    for (int n = 0; n < 10; n++) {
        const float x = t * (0.45 + 0.05 * n) + n * 0.31, i = floor(x), f = fract(x) * 1.5;
        const float2 dir = normalize(float2(-0.8, -0.5)), o = float2((hash(float2(n, i)) * 1.5 - 0.35) * asp.x, 0.55 * asp.y + 0.25 * hash(float2(i, n))) + dir * f * 1.6, z = q - o;
        const float along = dot(z, -dir), across = z.x * dir.y - z.y * dir.x;
        add += (step(0, along) * exp(-along * 6.5) * exp(-across * across * 26000 * (1 + along * 4)) + 0.00012 / (dot(z, z) + 0.00006)) * mix(a.rgb, float3(1), 0.4);
    }
    return float4(screened(PIC(q).rgb * (1 - 0.3 * k), add * k * 1.3), 1);
}
FX(fxMagicSwirl)
    float3 add = 0;
    const float2 z = q - mid;
    for (int n = 0; n < 34; n++) {
        const float f = fract(n * 0.0294 + BEAT(1)), w = f * 9 + t * 1.4 + (n % 2) * TAU / 2, r = 0.05 + 0.44 * f;
        const float2 e = z - float2(cos(w) * r, sin(w) * r * 1.15) - (hash2(float2(n, 8)) - 0.5) * 0.05;
        add += mix(a.rgb, b.rgb, f) * (1 - f) * smoothstep(0.0, 0.1, f) * (0.00011 / (dot(e, e) + 0.00003) + 0.35 * exp(-abs(e.x) * 220) * exp(-abs(e.y) * 40) + 0.35 * exp(-abs(e.y) * 220) * exp(-abs(e.x) * 40));
    }
    return float4(screened(PIC(q).rgb, add * k * 1.1), 1);
}
FX(fxStarTravel)
    float3 add = 0;
    const float2 z = q - mid, dir = normalize(z + 0.0001);
    for (int n = 0; n < 8; n++) {
        const float f = fract(n / 8.0 + t * (0.25 + 0.3 * k)); const float2 g = turn(z, n * 1.3) * mix(15, 0.8, f) + n * 17, i = floor(g), h = hash2(i), e = turn(g - i - 0.5 - (h - 0.5) * 0.6, -n * 1.3);
        const float along = dot(e, dir), across = e.x * dir.y - e.y * dir.x;
        add += mix(a.rgb, float3(1), h.x) * step(0.5, hash(i + 5)) * f * smoothstep(1.0, 0.85, f) * exp(-(sq(along * 0.28) + across * across) * 700);
    }
    return float4(screened(PIC(q).rgb * (1 - 0.35 * k), add * k * 1.8), 1);
}
FX(fxSnowCrystals)
    float add = 0;
    for (int n = 0; n < 4; n++) {
        const float z = 3.0 + n * 1.5; const float2 g = q * z + float2(0.25 * sin(CYCLE(0.5) + n), t * (0.35 + 0.12 * n)) + n * 7.7, i = floor(g), h = hash2(i);
        if (h.x < 0.35) continue;
        float2 f = turn(g - i - 0.5 - (h - 0.5) * 0.35, t * (h.y - 0.5) * 1.6 + h.x * 9); const float size = 0.17 + 0.10 * h.y;
        const float w = abs(fract(atan2(f.y, f.x) / TAU * 6 + 0.5) - 0.5) * TAU / 6, r = length(f) / size;
        const float2 e = r * float2(cos(w), sin(w));
        float line = abs(e.y) + step(1.0, r) * 9;
        for (int j = 1; j < 4; j++) { const float2 o = e - float2(0.24 * j + 0.1, 0); const float x = dot(o, float2(0.5, 0.866)); line = min(line, abs(o.x * 0.866 - o.y * 0.5) + step(0.34 - 0.07 * j, x) * 9 + step(x, 0) * 9); }
        add += smoothstep(0.075, 0.03, line) * (0.95 - 0.13 * n);
    }
    return float4(screened(PIC(q).rgb, a.rgb * saturate(add) * (0.4 + 0.75 * k)), 1);
}

// MARK: Nature

FX(fxFog)
    const float n = clouds(float2(q.x * 1.4 + t * 0.16, q.y * 2.4)), z = clouds(float2(q.x * 2.3 - t * 0.12 + 4, q.y * 3.6 + n));
    return float4(mix(PIC(q).rgb, a.rgb, saturate(smoothstep(0.28, 0.78, n * 0.6 + z * 0.5) * (1.15 - 0.5 * u.y) * k)), 1);
}
FX(fxSmoke)
    const float2 g = q * 2.1 - float2(0.12 * sin(CYCLE(0.5)), t * 0.42);
    const float n = clouds(g + 1.4 * float2(clouds(g * 1.4 + 3), clouds(g * 1.4 + 8) - 0.3)), h = smoothstep(0.34, 0.74, n) * smoothstep(1.2, 0.1, u.y);
    return float4(mix(PIC(q).rgb, a.rgb * (0.65 + 0.7 * n), saturate(h * 1.35 * k)), 1);
}
FX(fxCloudShadow)
    const float n = clouds(q * 1.5 + float2(t * 0.3, t * 0.1));
    return float4(PIC(q).rgb * mix(1.12, 1 - 0.68 * k, smoothstep(0.42, 0.62, n)), 1);
}
FX(fxFire)
    const float2 g = float2(q.x * 3.6, q.y * 2.0 - t * 1.5);
    const float n = clouds(g + 0.7 * float2(clouds(g * 1.7 - float2(0, t * 0.9)), 0)), h = saturate(n * 1.5 + 0.18 - u.y * (2.7 - 1.7 * k));
    const float3 fire = float3(smoothstep(0.02, 0.4, h), sq(smoothstep(0.1, 0.8, h)) * 0.95, sq(sq(smoothstep(0.35, 1.0, h))) * 0.8);
    return float4(screened(PIC(q).rgb * (1 - 0.25 * k), fire * mix(float3(1), a.rgb, v)), 1);
}
FX(fxStorm)
    float rain = 0;
    for (int n = 0; n < 3; n++) { const float z = 34 + n * 26; const float2 g = float2(q.x * z + q.y * z * 0.18, q.y * (1.5 + n) + t * (6 + 2 * n)); rain += smoothstep(0.86, 0.98, noise(float2(floor(g.x) * 3.1 + n * 9, g.y))) * smoothstep(0.5, 0.2, abs(fract(g.x) - 0.5)) * (0.5 - 0.12 * n); }
    const float x = t * 0.9, flash = step(0.45, hash(floor(x))) * exp(-fract(x) * 8) * (0.5 + 0.5 * step(0.5, fract(fract(x) * 9)));
    return float4(PIC(q + float2(0, 0)).rgb * mix(float3(1), float3(0.5, 0.58, 0.72), k) * (1 + 1.6 * flash * k) + rain * k * float3(0.72, 0.82, 1) * 0.75, 1);
}
FX(fxSandWind)
    const float n = noise(float2(q.x * 3 - t * 5, q.y * 26)) * 0.5 + noise(float2(q.x * 7 - t * 9, q.y * 60)) * 0.5, z = clouds(float2(q.x * 1.2 - t * 0.9, q.y * 2.2));
    return float4(mix(PIC(q + float2(0.006 * (n - 0.5), 0) * k).rgb, a.rgb, saturate((0.25 + 0.55 * smoothstep(0.35, 0.8, z) + 0.4 * smoothstep(0.6, 0.95, n)) * k)), 1);
}
FX(fxUnderwater)
    float2 id, h;
    const float2 w = float2(sin(q.y * 9 + CYCLE(1)), cos(q.x * 8 + CYCLE(1))) * 0.012 * k;
    const float net = exp(-9 * cells((q + w * 6) * float2(4.2, 5.6), t * 0.9, id, h)) * (0.25 + 0.75 * u.y), rays = pow(noise(float2(q.x * 7 + q.y * 2.4 + t * 0.35, t * 0.25)), 2) * smoothstep(0.1, 1.0, u.y);
    float3 c = PIC(q + w).rgb;
    c = mix(c, c * float3(0.45, 0.95, 1.12) + float3(0, 0.08, 0.13), k) * mix(1.0, 0.62 + 0.55 * u.y, k) + (net * 0.3 + rays * 0.42) * k * float3(0.6, 0.95, 1);
    for (int n = 0; n < 9; n++) { const float2 r = hash2(float2(n, 5)), o = float2((r.x - 0.5) * asp.x + 0.02 * sin(CYCLE(1) + n), (fract(r.y + t * (0.12 + 0.1 * r.x)) * 1.2 - 0.6) * asp.y); const float size = 0.008 + 0.014 * r.y, e = length(q - o); c += k * (0.35 * smoothstep(0.004, 0.0, abs(e - size)) + 0.3 * smoothstep(0.005, 0.0, length(q - o + float2(size, -size) * 0.35))); }
    return float4(c, 1);
}
FX(fxRainbow)
    const float x = (length(q - float2(0.05 * asp.x, -0.75 * asp.y)) - 0.92 * asp.y - 0.03 * sin(CYCLE(0.5))) / 0.12;
    const float3 c = hue(0.79 - 0.79 * saturate(x * 0.5 + 0.5)) * smoothstep(1.05, 0.7, abs(x));
    return float4(screened(PIC(q).rgb, c * 0.62 * k * smoothstep(-0.2, 0.15, u.y - 0.1) * (0.85 + 0.15 * noise(q * 4 + t * 0.4))), 1);
}
FX(fxFrost)
    float2 id, h;
    const float n = clouds(q * 5), rim = max(abs(u.x - 0.5), abs(u.y - 0.5)) * 2, ice = smoothstep(0.98 - 0.55 * k * (0.85 + 0.15 * sin(CYCLE(1))), 1.0, rim + 0.42 * (n - 0.5));
    const float lines = exp(-20 * cells(q * 13 + n * 3, 0, id, h)) + 0.6 * exp(-20 * cells(q * 27 + n * 5, 0, id, h));
    return float4(mix(PIC(q + (h * 0.018) * ice).rgb, float3(0.86, 0.94, 1), saturate(ice * (0.45 + 0.6 * lines))), 1);
}
FX(fxHeatShimmer)
    const float2 g = float2(q.x * 9, q.y * 15 - t * 3.4);
    const float2 o = float2(noise(g), noise(g + 5.7)) - 0.5;
    return float4(PIC(q + o * float2(0.05, 0.03) * k * (1.25 - 0.8 * u.y)).rgb * mix(float3(1), float3(1.05, 1, 0.94), k), 1);
}
FX(fxWindLines)
    float add = 0;
    for (int n = 0; n < 7; n++) {
        const float f = fract(t * (0.6 + 0.05 * n) + hash(n * 1.0)), y = (hash(n + floor(t * (0.6 + 0.05 * n) + hash(n * 1.0)) * 7) - 0.5) * asp.y, e = q.y - y - 0.03 * sin(q.x * 6 + n), x = q.x / asp.x + 0.5;
        add += smoothstep(0.004, 0.0008, abs(e)) * smoothstep(f * 1.6 - 0.6, f * 1.6 - 0.1, x) * step(x, f * 1.6);
    }
    return float4(PIC(q + float2(0.004 * sin(q.y * 30 + CYCLE(4)) * k, 0)).rgb + add * 0.75 * k * a.rgb, 1);
}

// MARK: Glitch and digital

FX(fxBlockGlitch)
    const float n = floor(BEAT(27));
    float2 c = q; float3 mixer = float3(1, 0, 0);
    for (int m = 0; m < 3; m++) {
        const float2 g = float2(3 + 4 * m, 7 + 6 * m), h = hash2(floor(u * g + hash(n + m) * 5) + n * 3.1 + m * 17);
        if (h.x > 1 - 0.32 * k) { c += (h - float2(1, 0.5)) * float2(0.9, 0.10) + float2(0.1, 0); mixer = h.y > 0.6 ? float3(0, 0, 1) : mixer; }
    }
    const float3 col = MIR(c).rgb;
    return float4(mixer.z > 0.5 ? col.brg : col, 1);
}
FX(fxPixelDrip)
    // Colours run down from where each column lets go.
    const float x = floor(u.x * 150) / 150, from = 0.18 + 0.72 * noise(float2(x * 11, 3 + floor(BEAT(4)) * 0)) - 0.22 * k * (0.5 + 0.5 * sin(CYCLE(1) + x * 9)), y = from + 0.12 * (noise(float2(x * 60, 9)) - 0.5);
    if (u.y > y) return PIC(q);
    const float3 c = at(s, box, float2(x, y + 0.01 * sin((y - u.y) * 30))).rgb;
    return float4(mix(PIC(q).rgb, c * (1 - 0.35 * (y - u.y)), step(0.25 - 0.3 * k, hash(x * 91))), 1);
}
FX(fxVerticalRoll)
    const float roll = t * (0.35 + 0.9 * k), y = fract(u.y + roll) * 1.08, x = u.x + 0.012 * sin(u.y * 9 + CYCLE(3)) * k;
    if (y > 1) return float4(float3(0.04 + 0.3 * step(0.8, hash(float2(floor(u.x * 90), floor(BEAT(72)) + floor(y * 200))))), 1);
    return float4(at(s, box, float2(x, y)).rgb * (0.86 + 0.14 * sin(u.y * box.w / p.z * 700)) + 0.06 * (hash(floor(u * 300) + floor(BEAT(72))) - 0.5), 1);
}
FX(fxCodeRain)
    const float z = 26; const float2 g = float2(q.x * z, q.y * z * 0.72), i = floor(g), f = fract(g);
    const float h = hash(i.x + 3), fall = fract(-i.y * 0.045 - t * (0.35 + 0.5 * h) - h * 7), tail = pow(1 - fall, 3), head = smoothstep(0.045, 0.0, fall);
    const float2 dots = floor(f * float2(5, 6)); const float bit = dots.x < 4 && dots.y < 5 ? step(0.48, hash(dots + i * 7.7 + floor(t * (2 + 6 * hash(i))) * 1.3)) : 0;
    const float3 c = PIC(q).rgb;
    return float4(mix(c, lum(c) * a.rgb * 0.5, k * 0.85) + bit * (a.rgb * tail * 1.1 + head * 0.8) * (0.35 + 0.8 * k), 1);
}
FX(fxStatic)
    const float n = hash(floor(d.coord() / max(p.z / 360, 1.0)) + floor(BEAT(90)) * 1.37), burst = 0.45 + 0.55 * noise(float2(t * 5, 3));
    const float bar = step(0.93, noise(float2(u.y * 26, floor(BEAT(42)))));
    return float4(mix(PIC(q + float2(0.02 * bar * k, 0)).rgb, float3(n), saturate(k * (0.3 + 0.35 * burst) + 0.3 * bar * k)), 1);
}
FX(fxInterlace)
    const float line = fmod(floor(u.y * 150), 2.0) < 0.5 ? 1 : -1, w = 0.03 * k * (sin(CYCLE(2)) + 0.4 * sin(CYCLE(6)));
    return float4(PIC(q + float2(line * w, 0)).rgb * (1 - 0.18 * k * step(0, line)), 1);
}
FX(fxTubeScreen)
    const float2 c = q * (1 + 0.24 * k * dot(q, q) / dot(asp / 2, asp / 2)), h = abs(c) / asp * 2;
    if (max(h.x, h.y) > 1) return float4(0.015, 0.015, 0.02, 1);
    const float cell = max(p.z / 330, 2.0) , x = fmod(d.coord().x / cell, 3.0);
    const float3 dots = mix(float3(1), float3(x < 1 ? 1.5 : 0.65, x >= 1 && x < 2 ? 1.5 : 0.65, x >= 2 ? 1.5 : 0.65), 0.6 * k);
    const float3 col = (PIC(c).rgb * 0.8 + 0.2 * PIC(c + float2(0.006, 0)).rgb + 0.1 * PIC(c - float2(0.008, 0)).rgb) * dots;
    const float scan = 1 - 0.32 * k * (0.5 + 0.5 * sin(d.coord().y / cell * TAU / 2)), band = 1 + 0.10 * k * smoothstep(0.12, 0.0, abs(fract(u.y + BEAT(1)) - 0.5));
    return float4(col * scan * band * (1.12 - 0.5 * k * pow(max(h.x, h.y), 5)), 1);
}
FX(fxLedWall)
    const float z = 62 - 22 * k; const float2 g = q * z, i = floor(g), f = g - i - 0.5;
    return float4(pow(PIC((i + 0.5) / z).rgb, 1.15) * 1.7 * smoothstep(0.47, 0.30, length(f)) + 0.015, 1);
}
FX(fxLetters)
    // Characters from light to heavy, drawn from 4 x 5 dot patterns.
    const float z = 46 - 14 * k; const float2 g = float2(q.x * z, q.y * z * 0.8), i = floor(g), f = floor(fract(g) * float2(5, 6)); const float3 c = PIC((i + 0.5) / float2(z, z * 0.8)).rgb;
    const int marks[8] = {0x00000, 0x00020, 0x00404, 0x04E40, 0x09690, 0x6F996, 0x9F9F9, 0xFDBF7}; const int level = int(saturate(lum(c) * 1.15) * 7.99);
    const float on = f.x < 4 && f.y < 5 ? float((marks[level] >> int(f.x + f.y * 4)) & 1) : 0;
    return float4(on * mix(a.rgb, c * 1.6 / max(max(c.r, max(c.g, c.b)), 0.35), v) + 0.02, 1);
}
FX(fxDither)
    // v is the number of shades.
    const float z = 190 - 90 * k; const float2 i = floor(q * z); const float3 c = PIC((i + 0.5) / z).rgb;
    const float2 g = fmod(abs(i), 4.0); const int order[16] = {0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5};
    const float n = max(v, 2.0) - 1, l = floor(saturate(lum(c) * 1.08) * n + (order[int(g.x) + int(g.y) * 4] + 0.5) / 16) / n;
    return float4(mix(a.rgb, b.rgb, saturate(l)), 1);
}
FX(fxBlockColours)
    // Few colours and big pixels, like an early console.
    const float z = 120 - 60 * k; const float2 i = floor(q * z), g = fmod(abs(i), 2.0); const float3 c = PIC((i + 0.5) / z).rgb;
    return float4(floor(saturate(c * 1.05) * 4 + (g.x + 2 * g.y) / 4 * 0.8 + 0.1) / 4, 1);
}
FX(fxScanner)
    const float f = abs(fract(BEAT(1)) * 2 - 1), y = u.y - f; const float3 e = edge(s, box, asp, q, 0.004), c = PIC(q).rgb;
    const float2 g = abs(fract(q * 14) - 0.5);
    const float3 grid = a.rgb * (0.10 + 0.35 * smoothstep(0.47, 0.49, max(g.x, g.y)) + 1.1 * smoothstep(0.2, 1.3, e.z)) + c * 0.16;
    return float4(mix(c, grid, smoothstep(0.0, 0.004, y) * k * 1.2) + a.rgb * (0.006 / (abs(y) + 0.004) + 0.25 * exp(-abs(y) * 22)) * k, 1);
}
FX(fxBadCable)
    const float n = floor(BEAT(48)), w = noise(float2(u.y * 7, n * 0.7)) - 0.5, tear = step(0.72, noise(float2(u.y * 3 + n, 5))), o = (w * w * w * 1.7 + tear * (hash(floor(u.y * 38) + n) - 0.5) * 0.24) * k;
    const float3 c = float3(PIC(q + float2(o + 0.012 * k, 0)).r, PIC(q + float2(o, 0)).g, PIC(q + float2(o - 0.012 * k, 0)).b);
    return float4(mix(c, float3(lum(c)), 0.6 * tear * k) * (1 + 0.3 * k * (noise(float2(t * 21, 1)) - 0.5)) + 0.14 * k * (hash(floor(u * 260) + n) - 0.5), 1);
}
FX(fxColumns)
    const float i = floor(u.x * 26), n = floor(BEAT(9)), e = smoothstep(0.0, 0.3, fract(BEAT(9))), w = mix(hash(float2(i, n)), hash(float2(i, n + 1)), e) - 0.5;
    return float4(MIR(q + float2(0, w * 0.4 * k * step(0.35, hash(i + 5)))).rgb * (1 + 0.25 * k * w), 1);
}
FX(fxHologram)
    const float n = floor(BEAT(36)), jump = step(0.86, hash(float2(floor(u.y * 14), n))) * (hash(n + 4) - 0.5) * 0.12 * k; const float2 c = q + float2(jump, 0);
    const float3 e = edge(s, box, asp, c, 0.005), col = PIC(c).rgb;
    const float l = lum(col), rows = 0.62 + 0.38 * sin(u.y * 420 - CYCLE(3)), on = 0.86 + 0.14 * step(0.3, noise(float2(t * 17, 3)));
    return float4(mix(col, (a.rgb * (0.1 + l * 0.95) + a.rgb * smoothstep(0.2, 1.6, e.z) * 0.9 + 0.2 * smoothstep(0.03, 0.0, abs(fract(u.y - BEAT(1)) - 0.5))) * rows * on, saturate(k * 1.25)), 1);
}
FX(fxLockOn)
    const float x = t * 0.8, n = floor(x), e = smoothstep(0.0, 0.45, fract(x)); const float2 h = mix(hash2(float2(n, 2)), hash2(float2(n + 1, 2)), e) - 0.5, z = q - h * asp * 0.55; const float size = 0.17 - 0.05 * e, r = length(z), w = atan2(z.y, z.x);
    const float2 g = abs(z); float on = smoothstep(0.004, 0.0015, abs(max(g.x, g.y) - size)) * step(size * 0.55, min(g.x, g.y));
    on += smoothstep(0.004, 0.001, abs(r - size * 0.62)) * step(0, sin(w * 6 + CYCLE(2))) + smoothstep(0.003, 0.0008, min(g.x, g.y)) * step(size * 0.12, max(g.x, g.y)) * step(max(g.x, g.y), size * 0.4);
    on += 0.5 * smoothstep(0.0022, 0.0006, min(abs(z.x), abs(z.y))) * step(size * 1.15, max(g.x, g.y));
    const float2 net = abs(fract(q * 8) - 0.5); const float3 c = PIC(q).rgb;
    return float4(mix(c, c * (0.45 + 0.75 * a.rgb), 0.7 * k) + a.rgb * (on + 0.12 * smoothstep(0.485, 0.495, max(net.x, net.y))) * (0.4 + k), 1);
}
FX(fxInfrared)
    const float3 c = PIC(q).rgb; const float leaf = saturate((c.g - max(c.r, c.b) * 0.86) * 5), l = lum(c);
    const float3 far = float3(c.g * 0.9 + 0.25 * c.r, c.b * 0.75 + 0.2 * c.r, c.b * 0.5 + c.g * 0.6);
    return float4(mix(c, mix(far, mix(a.rgb, float3(1), l) * (0.5 + 0.9 * l), leaf), k) + 0.05 * k * (hash(floor(u * 400) + floor(BEAT(54))) - 0.5), 1);
}
FX(fxGlitchZoom)
    const float n = floor(BEAT(21)), on = step(0.4, hash(n + 2)), z = 1 + 0.5 * k * hash(n) * on; const float2 o = (hash2(float2(n, 6)) - 0.5) * 0.12 * k * on, c = q / z + o;
    return float4(PIC(c * (1 - 0.035 * k * on)).r, PIC(c).g, PIC(c * (1 + 0.035 * k * on)).b, 1);
}
FX(fxPixelPop)
    const float2 i = floor(q * 6); const float n = floor(BEAT(12) + hash(i) * 4), h = hash(i + n * 3.3);
    if (h > 0.62 * k) return PIC(q);
    const float z = h < 0.2 * k ? 18 : 42;
    return float4(PIC((floor(q * z) + 0.5) / z).rgb, 1);
}
FX(fxRadarSweep)
    const float2 z = q - mid; const float r = length(z), w = fract(atan2(z.x, z.y) / TAU - BEAT(1)), l = lum(PIC(q).rgb);
    const float ring = smoothstep(0.005, 0.001, abs(fract(r * 5) / 5 - 0.1)) + smoothstep(0.003, 0.001, min(abs(z.x), abs(z.y)));
    const float sweep = pow(w, 6) * smoothstep(0.75, 0.7, r);
    return float4(mix(PIC(q).rgb, a.rgb * (0.10 + 0.5 * l + ring * 0.35 + sweep * (0.45 + 0.9 * l)), saturate(k * 1.3)), 1);
}
FX(fxColourBars)
    const float n = floor(BEAT(15)), on = step(0.62, hash(n)); const int i = int(u.x * 7); const int code[7] = {7, 6, 3, 2, 5, 4, 1};
    const float3 bar = float3((code[i] >> 2) & 1, (code[i] >> 1) & 1, code[i] & 1) * 0.8; const float shift = on * (noise(float2(u.y * 30, n)) - 0.5) * 0.2 * k;
    return float4(mix(PIC(q + float2(shift, 0)).rgb, bar, on * k * step(0.35, noise(float2(u.y * 5 + n, 2))) * 0.9), 1);
}

// MARK: Painting and print

FX(fxOilPaint)
    const float r = 0.0022 + 0.0030 * k; float3 best = 0; float low = 9;
    for (int m = 0; m < 4; m++) {
        const float2 dir = float2(m & 1 ? 1 : -1, m & 2 ? 1 : -1) * r; float3 sum = 0, sqr = 0;
        for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) { const float3 c = PIC(q + dir * float2(x, y)).rgb; sum += c; sqr += c * c; }
        sum /= 16; const float3 spread = abs(sqr / 16 - sum * sum); const float w = spread.r + spread.g + spread.b;
        if (w < low) { low = w; best = sum; }
    }
    const float brush = noise(turn(q, best.r * 5) * float2(260, 42)) - 0.5;
    return float4((best - lum(best)) * (1 + 0.35 * k) + lum(best) + brush * 0.13 * k, 1);
}
FX(fxCrossHatch)
    const float l = lum(soft(s, box, asp, q, 0.008)) + 0.05 * (noise(q * 130) - 0.5); float ink = 0;
    for (int n = 0; n < 4; n++) {
        const float2 c = turn(q, n == 0 ? 0.78 : n == 1 ? -0.78 : n == 2 ? 0.15 : 1.4) + 0.002 * noise(q * 40 + n);
        ink = max(ink, smoothstep(0.26, 0.12, abs(fract(c.y * 74) - 0.5)) * smoothstep(0.80 - 0.19 * n, 0.66 - 0.19 * n, l));
    }
    return float4(mix(PIC(q).rgb, mix(b.rgb, a.rgb, saturate(ink)), saturate(k * 1.4)), 1);
}
FX(fxStainedGlass)
    float2 id, to; const float z = 15 - 5 * k, e = cells(q * z, 0.6 * sin(CYCLE(0.5)), id, to), h = hash(id);
    const float3 c = PIC(q + to / z).rgb, rich = saturate((c - lum(c)) * 1.7 + lum(c));
    return float4(rich * (0.82 + 0.4 * h + 0.35 * (noise(q * 24) - 0.5) + 0.15 * sin(CYCLE(1) + h * 20)) * smoothstep(0.035, 0.075, e) + 0.02, 1);
}
FX(fxPointillism)
    float3 col = b.rgb * (0.95 + 0.05 * noise(q * 200));
    for (int n = 0; n < 4; n++) {
        const float z = 46 - 16 * k + n * 13; const float2 g = turn(q, n * 0.7) * z + n * 5.1, i = floor(g);
        for (int m = 0; m < 4; m++) { const float2 j = i + float2(m & 1, m >> 1) - step(fract(g), 0.5), h = hash2(j + n * 31), f = g - j - 0.5 - (h - 0.5) * 0.7; const float3 c = PIC(turn((g - f - n * 5.1) / z, -n * 0.7)).rgb;
            col = mix(col, saturate((c - lum(c)) * 1.55 + lum(c) + (hash(j + 9) - 0.5) * 0.16), smoothstep(0.46, 0.40, length(f)) * 0.95); }
    }
    return float4(col, 1);
}
FX(fxLowPoly)
    const float z = 17 - 8 * k; const float2 g = float2(q.x * z + 0.5 * fmod(floor(q.y * z), 2.0), q.y * z), i = floor(g), f = g - i; const bool up = f.y > abs(f.x - 0.5) * 2; const float side = f.x < 0.5 ? -0.5 : 0.5;
    const float2 mid3 = up ? i + float2(0.5, 0.66) : i + float2(0.5 + side, 0.33); const float2 c = float2((mid3.x - 0.5 * fmod(i.y, 2.0)) / z, mid3.y / z);
    return float4(PIC(c).rgb * (0.88 + 0.26 * hash(mid3 * 3.1 + 7)), 1);
}
FX(fxKnitted)
    const float z = 44 - 14 * k; const float2 g = float2(q.x * z, q.y * z * 1.15); const float x = fract(g.x) - 0.5, y = g.y + abs(x) * 0.95; const float2 i = float2(floor(g.x), floor(y)), f = float2(abs(x) * 2, fract(y));
    const float3 c = PIC(float2(i.x + 0.5, i.y + 0.1) / float2(z, z * 1.15)).rgb; const float yarn = 1 - sq(f.y * 2 - 1) * 0.75, twist = 0.88 + 0.12 * sin((f.x * 1.5 + f.y) * 14), gap = smoothstep(0.0, 0.16, f.x) * smoothstep(1.0, 0.86, f.x);
    return float4(c * (0.42 + 0.72 * yarn * twist) * (0.5 + 0.5 * gap), 1);
}
FX(fxToyBricks)
    const float z = 36 - 14 * k; const float2 g = q * z, i = floor(g), f = g - i - 0.5; float3 c = PIC((i + 0.5) / z).rgb; c = floor(c * 7 + 0.5) / 7;
    const float r = length(f), light = dot(f / max(r, 0.001), normalize(float2(-1, 1))), rim = smoothstep(0.06, 0.0, abs(r - 0.31)), shade = smoothstep(0.42, 0.31, length(f + float2(-0.06, 0.07))) * step(0.31, r);
    const float2 e = abs(f);
    return float4(saturate(c * (1 + 0.38 * light * rim - 0.26 * shade) + 0.05 * step(r, 0.31)) * (1 - 0.4 * smoothstep(0.46, 0.5, max(e.x, e.y))), 1);
}
FX(fxCrossStitch)
    const float z = 50 - 16 * k; const float2 g = q * z, i = floor(g), f = g - i - 0.5; const float3 c = PIC((i + 0.5) / z).rgb;
    const float one = abs(f.x - f.y), two = abs(f.x + f.y), in = step(max(abs(f.x), abs(f.y)), 0.44); const float3 cloth = b.rgb * (0.88 + 0.12 * step(0.1, length(fract(g + 0.5) - 0.5)));
    float3 col = mix(cloth, c * (0.72 + 0.28 * sin(two * 26)), smoothstep(0.24, 0.16, two) * in);
    return float4(mix(col, c * (0.82 + 0.3 * sin(one * 26)), smoothstep(0.24, 0.16, one) * in), 1);
}
FX(fxBlueprint)
    const float3 e = edge(s, box, asp, q, 0.0035); const float2 g = abs(fract(q * 9) - 0.5), h = abs(fract(q * 45) - 0.5);
    const float net = 0.22 * smoothstep(0.480, 0.492, max(g.x, g.y)) + 0.09 * smoothstep(0.44, 0.47, max(h.x, h.y));
    return float4(mix(PIC(q).rgb, a.rgb * (0.85 + 0.3 * noise(q * 5)) + net + 0.95 * smoothstep(0.18, 0.9, e.z) * (0.75 + 0.25 * noise(q * 160)), saturate(k * 1.5)), 1);
}
FX(fxChalk)
    const float n = floor(BEAT(21)); const float2 c = q + (float2(noise(q * 20 + n), noise(q * 20 + n + 9)) - 0.5) * 0.006; const float3 e = edge(s, box, asp, c, 0.005), col = PIC(c).rgb;
    const float dust = 0.45 + 0.75 * noise(q * 210 + n), fill = 0.3 * noise(turn(q, 0.8) * float2(300, 26)) * smoothstep(0.3, 0.9, lum(col));
    return float4(mix(col, a.rgb * (0.9 + 0.25 * clouds(q * 3)) + (mix(float3(0.95), col * 1.4, 0.45)) * saturate(smoothstep(0.18, 1.0, e.z) * dust + fill), saturate(k * 1.4)), 1);
}
FX(fxEmboss)
    const float2 o = 0.005 * float2(cos(aim + 2.3), sin(aim + 2.3)); const float3 c = PIC(q).rgb; const float h = (lum(PIC(q + o).rgb) - lum(PIC(q - o).rgb)) * 2.4;
    return float4(mix(c, mix(float3(0.52), c, v) + h, k * 1.2), 1);
}
FX(fxAcid)
    const float l = lum(soft(s, box, asp, q, 0.006)); const float3 c = 0.5 + 0.5 * cos(TAU * (l * (1.1 + v) + t * 0.22 + float3(0, 0.33, 0.67)));
    return float4(mix(PIC(q).rgb, c, k), 1);
}
FX(fxCartoon)
    const float3 c = soft(s, box, asp, q, 0.006), e = edge(s, box, asp, q, 0.0035); const float l = lum(c), n = 5, flat = (floor(l * n) + smoothstep(0.35, 0.65, fract(l * n))) / n;
    const float3 rich = saturate((c - l) * (1 + 0.9 * k) + flat * 1.04 + 0.03);
    return float4(mix(PIC(q).rgb, rich * (1 - smoothstep(0.55, 1.1, e.z) * 0.92), saturate(k * 1.5)), 1);
}
FX(fxPaperCut)
    const float l = lum(soft(s, box, asp, q, 0.022)), up = lum(soft(s, box, asp, q + float2(-0.010, 0.014), 0.026)), n = 5, i = floor(saturate(l * 1.05) * n), j = floor(saturate(up * 1.05) * n);
    const float3 c = mix(a.rgb, b.rgb, saturate(i / (n - 1))) * (0.96 + 0.08 * noise(q * 190));
    return float4(mix(PIC(q).rgb, c * (j > i ? 0.72 : 1.0) + (floor(saturate(lum(soft(s, box, asp, q + float2(0.004, -0.005), 0.022)) * 1.05) * n) < i ? 0.07 : 0.0), saturate(k * 1.5)), 1);
}
FX(fxContours)
    const float r = 0.004, l = lum(soft(s, box, asp, q, 0.03)) * 11 + t * 0.35, x = lum(soft(s, box, asp, q + float2(r, 0), 0.03)) * 11 + t * 0.35, y = lum(soft(s, box, asp, q + float2(0, r), 0.03)) * 11 + t * 0.35;
    const float g = max(length(float2(x - l, y - l)) / r, 6.0), line = smoothstep(0.0032, 0.0012, (0.5 - abs(fract(l) - 0.5)) / g);
    return float4(mix(PIC(q).rgb, mix(b.rgb * (0.94 + 0.1 * lum(PIC(q).rgb)), a.rgb, line), saturate(k * 1.4)), 1);
}
FX(fxWoodcut)
    const float l = lum(soft(s, box, asp, q, 0.007)), y = q.y + 0.012 * sin(q.x * 13 + 2 * noise(q * 3)) + 0.02 * noise(q * 6), w = abs(fract(y * 58) - 0.5) * 2;
    return float4(mix(PIC(q).rgb, mix(b.rgb, a.rgb, smoothstep(-0.12, 0.12, (1 - l * 1.12) - w)), saturate(k * 1.5)), 1);
}
FX(fxMosaicTiles)
    const float z = 32 - 14 * k; const float2 g = q * z, i = floor(g), f = turn(g - i - 0.5, (hash(i) - 0.5) * 0.14), e = abs(f); const float3 c = PIC((i + 0.5) / z).rgb * (0.86 + 0.28 * hash(i + 4));
    const float m = max(e.x, e.y), bevel = smoothstep(0.30, 0.44, m) * (e.x > e.y ? -sign(f.x) : sign(f.y)) * 0.3;
    return float4(mix(float3(0.16, 0.15, 0.16), c * (1 + bevel) + 0.06 * smoothstep(0.3, 0.0, length(f - float2(-0.2, 0.2))), smoothstep(0.465, 0.43, m)), 1);
}
FX(fxMovingSketch)
    const float n = floor(BEAT(21)); const float2 o = (float2(noise(q * 11 + n * 7), noise(q * 11 + n * 7 + 30)) - 0.5) * 0.014 * k; const float3 e = edge(s, box, asp, q + o, 0.0035), c = PIC(q + o * 0.6).rgb;
    const float shade = smoothstep(0.55, 0.15, lum(c)) * smoothstep(0.3, 0.15, abs(fract(turn(q + o, 0.8).y * 62) - 0.5)), line = smoothstep(0.22, 0.7, e.z) * (0.65 + 0.45 * noise(q * 120 + n));
    const float3 paper = b.rgb * (0.95 + 0.07 * noise(q * 150)), wash = mix(paper, paper * (0.45 + 0.6 * c), v);
    return float4(mix(PIC(q).rgb, mix(wash, a.rgb, saturate(line + 0.75 * shade)), saturate(k * 1.5)), 1);
}
FX(fxWatercolour)
    const float2 o = (float2(clouds(q * 7), clouds(q * 7 + 4)) - 0.5) * 0.045 * k; const float3 c = soft(s, box, asp, q + o, 0.012), e = edge(s, box, asp, q + o, 0.007); const float grain = noise(q * 230) * 0.6 + noise(q * 90) * 0.4, pool = clouds(q * 4 + 2);
    const float3 wash = 1 - (1 - saturate((c - lum(c)) * 1.3 + lum(c) * 0.86 + 0.18)) * (0.72 + 0.55 * pool);
    return float4(mix(PIC(q).rgb, wash * (1 - 0.32 * smoothstep(0.15, 1.1, e.z)) * (0.93 + 0.11 * grain), saturate(k * 1.45)), 1);
}
FX(fxPopArt)
    const float2 i = floor(u * 2), f = (fract(u * 2) - 0.5) * asp; const float n = i.x + 2 * i.y, beat = floor(BEAT(4)); const float3 c = at(s, box, fract(u * 2)).rgb;
    const float l = lum(c), w = hash(n + beat * 0) + n * 0.25, z = 44; const float2 g = fract(turn(f, 0.4) * z) - 0.5; const float dot1 = smoothstep(0.06, -0.06, length(g) - 0.62 * sqrt(saturate(1 - l * 1.1)));
    return float4(mix(mix(0.25 + 0.75 * hue(w + 0.12 * beat), 0.8 * hue(w + 0.42 + 0.12 * beat), dot1), float3(0.08), smoothstep(0.26, 0.14, l)), 1);
}
FX(fxCrayon)
    const float3 c = soft(s, box, asp, q, 0.005), e = edge(s, box, asp, q, 0.005); const float l = lum(c), way1 = noise(turn(q, 0.7) * float2(34, 250)), way2 = noise(turn(q, -0.5) * float2(30, 230) + 9);
    const float cover = smoothstep(0.18, 0.62, (l < 0.5 ? max(way1, way2) : way1) + 0.55 * (1 - l) - 0.08);
    return float4(mix(PIC(q).rgb, mix(b.rgb, saturate((c - l) * 1.45 + l * 0.95), cover) * (1 - 0.45 * smoothstep(0.35, 1.3, e.z) * way2), saturate(k * 1.5)), 1);
}
FX(fxLiquidMetal)
    // v bends the reflections; a and b are the dark and bright tones.
    const float2 r = float2(0.008, 0); const float l = lum(soft(s, box, asp, q, 0.028)), x = lum(soft(s, box, asp, q + r.xy, 0.028)) - l, y = lum(soft(s, box, asp, q + r.yx, 0.028)) - l;
    const float w = 0.5 + 0.5 * sin(l * v + (x - y) * 60 + CYCLE(1)), shine = pow(saturate(0.5 + (y - x) * 14 + 0.3 * w), 6);
    return float4(mix(PIC(q).rgb, mix(a.rgb, b.rgb, smoothstep(0.1, 0.9, w * 0.75 + l * 0.35)) + shine * 0.85, saturate(k * 1.45)), 1);
}

// MARK: Film and tape

FX(fxScratches)
    const float n = floor(BEAT(42)); float3 c = PIC(q + float2(0, 0.004 * k * (hash(n) - 0.5))).rgb * (1 + 0.16 * k * (hash(n + 9) - 0.5));
    for (int m = 0; m < 3; m++) { const float x = hash(floor(t * (2 + m)) + m * 7) - 0.5 + 0.006 * sin(q.y * 5 + m), on = step(0.3, hash(n + m * 13)); c += on * k * 0.5 * smoothstep(0.0022, 0.0004, abs(q.x / asp.x - x)) * (0.4 + 0.6 * noise(float2(q.y * 20, n))); }
    for (int m = 0; m < 6; m++) { const float2 h = hash2(float2(n, m)), z = q - (h - 0.5) * asp; const float size = 0.003 + 0.007 * hash(m + n * 3), w = length(z * float2(1, 0.6 + h.y)) + 0.004 * noise(z * 300); c = mix(c, float3(m % 2 == 0 ? 0.05 : 0.95), k * 0.85 * smoothstep(size, size * 0.6, w) * step(0.35, h.x)); }
    const float2 h = hash2(float2(floor(BEAT(15)), 77)), z = turn(q - (h - 0.5) * asp * 0.8, h.x * 6); const float hair = abs(z.y - 0.02 * sin(z.x * 40 + h.y * 9)) + step(0.05, abs(z.x)) * 9;
    return float4(mix(c, float3(0.06), 0.7 * k * smoothstep(0.0016, 0.0005, hair) * step(0.5, h.y)), 1);
}
FX(fxDeveloping)
    // An instant photo coming up. t is the progress, 0...1.
    const float x = t; const float3 c = PIC(q).rgb; const float l = lum(c), m = smoothstep(l * 0.55, l * 0.55 + 0.42, x + 0.04 * (clouds(q * 4) - 0.5));
    return float4(mix(c, mix(mix(float3(0.92, 0.89, 0.80), float3(0.45, 0.52, 0.46), x), mix(lum(c) * float3(0.9, 1, 0.95), c, smoothstep(0.45, 1.0, x)), m), k * 1.43), 1);
}
FX(fxOldTelevision)
    const float2 c = q * (1 + 0.16 * dot(q, q)), h = asp / 2; const float e = roundBox(c, h - 0.015, 0.09), jump = 0.02 * k * step(0.93, hash(floor(BEAT(27)))) * sin(u.y * 30);
    const float l = lum(PIC(c + float2(jump, 0)).rgb), rows = 0.84 + 0.16 * sin(u.y * 520), band = smoothstep(0.16, 0.0, abs(fract(u.y - t * 0.22) - 0.5)) * 0.14, n = (hash(floor(u * 280) + floor(BEAT(72))) - 0.5) * 0.22;
    const float3 col = mix(PIC(c).rgb, (smoothstep(0.02, 0.96, l) + band + n) * a.rgb * rows, saturate(k * 1.4));
    return float4(mix(float3(0.02), col * (1.05 - 0.55 * smoothstep(-0.32, 0.0, e)), smoothstep(0.004, -0.004, e)), 1);
}
FX(fxBurntEdges)
    const float n = clouds(q * 5) * 0.6 + noise(q * 30) * 0.12, rim = 0.5 - max(abs(q.x) / asp.x, abs(q.y) / asp.y), e = rim * 2.6 + n - (0.30 + 0.30 * k + 0.02 * sin(CYCLE(1))); const float3 c = PIC(q).rgb;
    const float glow = smoothstep(0.05, 0.02, abs(e - 0.02)) * (0.6 + 0.4 * noise(q * 20 + t * 2));
    return float4(mix(c, c * float3(0.62, 0.42, 0.24), smoothstep(0.26, 0.05, e)) * smoothstep(0.0, 0.05, e) + float3(1, 0.42, 0.08) * glow * k * v, 1);
}
FX(fxTapeCrease)
    const float y0 = 1.15 - fract(BEAT(1)) * 1.3, w = exp(-sq((u.y - y0) * 13)), n = floor(BEAT(72)), o = w * (noise(float2(u.y * 60, n)) - 0.4) * 0.34 * k;
    const float3 c = float3(PIC(q + float2(o + 0.010 * k, 0)).r, PIC(q + float2(o, 0)).g, PIC(q + float2(o - 0.010 * k, 0)).b); const float dash = step(0.86, noise(float2(u.x * 16 + n * 3, floor(u.y * 150) * 1.7 + n))) * smoothstep(0.35, 0.9, w);
    return float4(mix(c, float3(lum(c)), 0.7 * w * k) * (0.94 + 0.06 * sin(u.y * 640)) + dash * 0.8 * k + 0.05 * k * (hash(floor(u * 260) + n) - 0.5), 1);
}
FX(fxFlicker)
    const float n = noise(float2(t * 13, 2)) * 0.6 + hash(floor(BEAT(54))) * 0.4, side = smoothstep(0.55, -0.4, q.x / asp.x + 0.3 * (noise(float2(t * 2, 8)) - 0.5));
    return float4(screened(PIC(q).rgb * (1 - 0.45 * k + 0.8 * k * n), a.rgb * side * k * 0.5 * smoothstep(0.55, 0.95, n)), 1);
}
FX(fxTornPaper)
    const float2 h = asp / 2 - 0.055 - 0.02 * k; const float rough = (clouds(q * 9) - 0.5) * 0.06 + (noise(q * 60) - 0.5) * 0.012, e = roundBox(q, h, 0.01) + rough, inner = e + 0.018 + 0.014 * noise(q * 25), under = roundBox(q + float2(-0.008, 0.012), h, 0.01) + rough;
    const float3 back = a.rgb * (1 - 0.45 * smoothstep(0.035, 0.0, under)), paper = float3(0.97, 0.96, 0.93) * (0.93 + 0.1 * noise(q * 170));
    return float4(mix(mix(back, paper, smoothstep(0.0015, -0.0015, e)), PIC(q).rgb, smoothstep(0.0015, -0.0015, inner)), 1);
}
FX(fxStampEdge)
    const float2 h = asp / 2 - 0.045, z = abs(q) - h; const float step1 = 0.042; const float2 g = (fract(q / step1 + 0.5) - 0.5) * step1; float hole = 9;
    hole = min(hole, length(float2(g.x, z.y)) + step(h.x + 0.01, abs(q.x)) * 9); hole = min(hole, length(float2(z.x, g.y)) + step(h.y + 0.01, abs(q.y)) * 9);
    const float paper = step(max(z.x, z.y), 0) * smoothstep(0.0125, 0.0145, hole), in = smoothstep(-0.034, -0.036, max(z.x, z.y));
    return float4(mix(a.rgb, mix(b.rgb * (0.96 + 0.06 * noise(q * 160)), PIC(q).rgb, in), paper), 1);
}
FX(fxNotebook)
    const float2 h = asp / 2 - 0.06; const float2 c = turn(q, 0.035); const float e = roundBox(c, h - 0.01, 0.006), shade = smoothstep(0.03, -0.01, roundBox(c + float2(-0.008, 0.012), h, 0.01)); const float2 g = abs(fract(q * 15) - 0.5);
    float3 back = b.rgb * (0.96 + 0.05 * noise(q * 140)) - 0.12 * smoothstep(0.46, 0.49, max(g.x, g.y)); back *= 1 - 0.35 * shade;
    float3 col = mix(back, float3(0.99), smoothstep(0.0015, -0.0015, e)); col = mix(col, PIC(c).rgb, smoothstep(-0.0165, -0.0185, e));
    for (int n = 0; n < 2; n++) { const float2 w = turn(c - float2(n == 0 ? -1 : 1, 1) * (h - 0.02), n == 0 ? 0.8 : -0.8); col = mix(col, mix(col, a.rgb, 0.8) * (0.95 + 0.08 * sin(w.x * 300)), smoothstep(0.002, -0.002, roundBox(w, float2(0.075, 0.022), 0.0))); }
    return float4(col, 1);
}

// MARK: Openings and closings

/// p.x runs from 0 (nothing to see) to 1 (all of the picture); v picks the shape and a is the cover's colour.
FX(fxGate)
    const float x = saturate(t), far = length(asp) * 0.5; const int kind = int(v + 0.5); float in = 1; float2 c = q; float3 cover = a.rgb, add = 0;
    if (kind == 0) in = smoothstep(0.0, -0.006, length(q - mid) - x * (far + length(mid)) * 1.02);
    else if (kind == 1) in = smoothstep(0.0, -0.006, heart(q, x * x * far * 2.6 + 0.0001));
    else if (kind == 2) in = smoothstep(0.0, -0.006, star(turn(q, (1 - x) * 1.6), x * x * far * 3.6 + 0.0001));
    else if (kind == 3) { // stage curtains
        const float half1 = x * 0.56, e = abs(u.x - 0.5) - half1 - 0.012 * sin(u.y * 5 + CYCLE(3)), f = (abs(u.x - 0.5) - half1) / max(0.5 - half1, 0.04);
        in = smoothstep(0.002, -0.002, e); cover = a.rgb * (0.5 + 0.5 * sin(f * 44 + 0.8 * sin(u.y * 4))) * (0.75 + 0.25 * u.y) + a.rgb * 0.14; }
    else if (kind == 4) in = step(abs(fract(turn(q, -aim).y * 8) - 0.5), x * 0.51);
    else if (kind == 5) in = smoothstep(0.0, -0.003, abs(turn(q, -aim).y) - x * far);
    else if (kind == 6) { const float w = smoothstep(0.0, 0.35, x), h = max(smoothstep(0.32, 1.0, x), 0.006); const float2 z = abs(u - 0.5) * 2 / float2(max(w, 0.001), h);
        in = step(max(z.x, z.y), 1.0); add = float3(1.0, 1.05, 1.1) * pow(1 - x, 1.5) * 1.6; c = q * float2(1, 1 / max(h, 0.05)); }
    else if (kind == 7) in = smoothstep(0.02, -0.02, clouds(q * 4) * 0.75 + length(q) * 0.45 - x * 1.35 + 0.12);
    else if (kind == 8) in = step(fract(atan2(q.x, q.y) / TAU), x);
    else if (kind == 9) { const float2 i = floor(q * 9); in = step((i.x - i.y) / 26 + 0.5 + (hash(i) - 0.5) * 0.4, x * 1.5 - 0.25); }
    else if (kind == 10) in = smoothstep(0.0, -0.004, dot(q, float2(cos(aim), sin(aim))) - (x * 2 - 1) * far);
    else if (kind == 11) in = step(abs(u.y - 0.5), mix(0.0, 0.5 - 0.115, x));
    else if (kind == 12) { float2 id, to; const float e = cells(q * 4.5 + 2, 0, id, to), h = hash(id), z = saturate(x * 1.7 - 0.7 * h); c = turn(q, (h - 0.5) * 3 * (1 - z)) + (hash2(id) - 0.5) * 1.4 * (1 - z); in = step(0.02 * (1 - z), e) * smoothstep(0.0, 0.4, z); }
    else if (kind == 13) { float3 sum = 0; const float w = (1 - x) * (1 - x); for (int n = 0; n < 16; n++) sum += PIC(q / (1 + w * (1.6 + 0.07 * n))).rgb; return float4(mix(cover, sum / 16, smoothstep(0.0, 0.4, x)), 1); }
    else if (kind == 14) { const float i = floor(u.x * 9), z = saturate(x * 1.8 - 0.8 * i / 8); in = step(fmod(i, 2.0) < 0.5 ? u.y : 1 - u.y, z); }
    else if (kind == 15) { const float3 g = PIC(q).rgb; return float4(saturate(g * (1 + (1 - x) * 5) + sq(1 - x) * 0.7) * smoothstep(0.0, 0.12, x) + cover * (1 - smoothstep(0.0, 0.12, x)), 1); }
    else if (kind == 16) { const float n = floor(x * 14), h = hash(float2(floor(u.y * 16), n)); c.x += (h - 0.5) * 0.7 * (1 - x); in = step(h, x * 1.4); const float w = 0.05 * (1 - x); return float4(mix(cover, float3(MIR(c + w).r, MIR(c).g, MIR(c - w).b), in), 1); }
    else if (kind == 17) { const float r = 0.5 + 34 * sq(1 - x), z = 200 / r; c = x > 0.97 ? q : (floor(q * z) + 0.5) / z; in = smoothstep(0.0, 0.25, x); }
    else in = x;
    return float4(mix(cover, MIR(c).rgb + add, in), 1);
}

// MARK: Blur

FX(fxBlurDirection)
    const float2 dir = float2(cos(aim), sin(aim)) * 0.17 * k; const float j = hash(q * 431.0); float3 c = 0;
    for (int n = 0; n < 24; n++) c += PIC(q + dir * ((n + j) / 24 - 0.5)).rgb;
    return float4(c / 24, 1);
}
FX(fxBlurZoom)
    const float j = hash(q * 431.0); float3 c = 0;
    for (int n = 0; n < 24; n++) c += PIC(mid + (q - mid) * (1 - 0.42 * k * (n + j) / 24)).rgb;
    return float4(c / 24, 1);
}
FX(fxBlurSpin)
    const float j = hash(q * 431.0); float3 c = 0;
    for (int n = 0; n < 24; n++) c += PIC(mid + turn(q - mid, 0.55 * k * ((n + j) / 24 - 0.5))).rgb;
    return float4(c / 24, 1);
}
/// Shapes of light over the brighter parts of the picture, the way an open lens draws small lamps.
static float3 lamps(Pic s, float4 box, float2 asp, float2 q, float kind, float z) {
    float3 add = 0; const float2 base = floor(q * z);
    for (int n = 0; n < 9; n++) {
        const float2 i = base + float2(n % 3 - 1, n / 3 - 1), h = hash2(i), o = (i + 0.5 + (h - 0.5) * 0.8) / z, p = q - o;
        const float r = (0.34 + 0.3 * h.x) / z, d = kind > 5 ? max(abs(p.x) * 0.866 + abs(p.y) * 0.5, abs(p.y)) - r : shape(p, kind, r);
        if (d > 0.01 || h.y < 0.4) continue;
        const float3 c = MIR(o).rgb;
        add += c * smoothstep(0.35, 0.8, lum(c)) * (0.42 * smoothstep(0.004, -0.004, d) + 0.4 * smoothstep(0.007, 0.0, abs(d + 0.003)));
    }
    return add;
}
FX(fxBlurLens)
    // Out of focus: bright spots grow into discs. v: 0 round, 1 heart, 2 star, 6 six-sided.
    float3 c = 0; float all = 0; const float r = 0.055 * k;
    for (int n = 0; n < 60; n++) {
        const float w = n * 2.39996, m = sqrt((n + 0.5) / 60); float2 o = m * float2(cos(w), sin(w));
        if (v > 0.5 && v < 1.5) o = float2(o.x * 1.05, o.y * 0.9 + 0.62 * sqrt(abs(o.x)) - 0.25);
        else if (v > 1.5 && v < 2.5) o *= 0.62 + 0.55 * pow(abs(cos(w * 2.5 + TAU / 4)), 2.5);
        else if (v > 5) { const float g = fmod(w, TAU / 6) - TAU / 12; o *= 0.88 / cos(g); }
        const float3 h = PIC(q + o * r).rgb; const float weight = 1 + 26 * pow(lum(h), 7); c += h * weight; all += weight;
    }
    return float4(v > 0.5 ? screened(c / all, lamps(s, box, asp, q, v, 6.5) * k * 1.3) : c / all, 1);
}
FX(fxBlurAround)
    // Sharp at the focus point, soft everywhere else. v is the size of the sharp part.
    const float e = smoothstep(v, v + 0.34, length(q - mid)); return float4(mix(PIC(q).rgb, soft(s, box, asp, q, 0.075 * k * e + 0.0001), step(0.01, e)), 1);
}
FX(fxBlurBand)
    const float e = smoothstep(v, v + 0.26, abs(turn(q - mid, -aim).y)); return float4(mix(PIC(q).rgb, soft(s, box, asp, q, 0.075 * k * e + 0.0001), step(0.01, e)), 1);
}
FX(fxBlurCentre)
    const float e = smoothstep(v + 0.26, v, length(q - mid)); return float4(mix(PIC(q).rgb, soft(s, box, asp, q, 0.085 * k * e + 0.0001), step(0.01, e)), 1);
}
FX(fxBlurSweep)
    const float x = dot(q, float2(cos(aim), sin(aim))) / asp.x + 0.5, e = smoothstep(0.42, 0.0, abs(x - (fract(BEAT(1)) * 1.8 - 0.4))); return float4(soft(s, box, asp, q, 0.085 * k * e + 0.0001) + 0.05 * e * k, 1);
}
FX(fxBlurRack)
    // Focus hunts in and out like a real lens, breathing a little.
    const float e = 0.5 + 0.5 * cos(CYCLE(1)), z = 1 + 0.05 * k * e; float3 c = 0; float all = 0;
    for (int n = 0; n < 40; n++) { const float w = n * 2.39996, m = sqrt((n + 0.5) / 40) * 0.055 * k * e; const float3 h = PIC(q / z + m * float2(cos(w), sin(w))).rgb; const float weight = 1 + 22 * pow(lum(h), 7); c += h * weight; all += weight; }
    return float4(c / all, 1);
}
FX(fxBlurColours)
    // Zoom blur that pulls the colours apart.
    const float j = hash(q * 431.0); float3 c = 0, all = 0; const float2 z = q - mid;
    for (int n = 0; n < 24; n++) { const float f = (n + j) / 24; const float3 w = float3(saturate(1.6 - f * 2.6), saturate(1.3 - abs(f - 0.5) * 3.0), saturate(f * 2.6 - 1.0)); c += PIC(mid + z * (1 - 0.24 * k * f)).rgb * w; all += w; }
    return float4(c / all, 1);
}
FX(fxBlurEcho)
    // Soft copies trailing off in one direction.
    const float2 dir = float2(cos(aim), sin(aim)); float3 c = 0; float all = 0;
    for (int n = 0; n < 7; n++) { const float w = exp(-n * 0.38); c += PIC(q + dir * n * 0.034 * k * (1 + 0.25 * sin(CYCLE(1)))).rgb * w; all += w; }
    return float4(c / all, 1);
}
FX(fxBlurDream)
    const float3 c = PIC(q).rgb, g = soft(s, box, asp, q, 0.06); return float4(mix(c, screened(c * 0.86, g * 0.72) * mix(float3(1), a.rgb, 0.3), k * 1.2) + 0.03 * k * sin(CYCLE(1)), 1);
}
FX(fxBlurCross)
    // Two directions at once, like light through a fine mesh.
    float3 c = 0; const float j = hash(q * 431.0);
    for (int n = 0; n < 16; n++) { const float f = ((n + j) / 16 - 0.5) * 0.16 * k; c += PIC(q + turn(float2(f, 0), aim + TAU / 8)).rgb + PIC(q + turn(float2(f, 0), aim - TAU / 8)).rgb; }
    return float4(c / 32, 1);
}

// MARK: Exposure

/// Holds the shutter open along a path: bright spots draw lines, dark parts melt together.
static float3 heldOpen(Pic s, float4 box, float2 asp, float2 q, float2 from, float2 by, float turned, float zoom, float weight) {
    float3 c = 0, high = 0; float all = 0; const float j = hash(q * 431.0);
    for (int n = 0; n < 28; n++) { const float f = (n + j) / 28 - 0.5; const float3 h = MIR(turn(q, turned * f) * (1 + zoom * f) + from + by * f).rgb; const float w = 1 + weight * pow(lum(h), 5); c += h * w; all += w; high = max(high, h * smoothstep(0.55, 1.0, lum(h))); }
    return mix(c / all, screened(c / all, high * 0.6), 0.65);
}
FX(fxExposureBlur)
    return float4(heldOpen(s, box, asp, q, 0, float2(cos(aim), sin(aim)) * 0.26 * k, 0, 0, 16) * (1 + 0.22 * k + 0.05 * sin(CYCLE(3))), 1);
}
FX(fxExposureZoom)
    const float2 z = q - mid; return float4(heldOpen(s, box, asp, z, mid, 0, 0, 0.55 * k, 16) * (1 + 0.24 * k), 1);
}
FX(fxExposureSpin)
    const float2 z = q - mid; return float4(heldOpen(s, box, asp, z, mid, 0, 0.7 * k, 0, 16) * (1 + 0.24 * k), 1);
}
FX(fxExposureShake)
    // A hand-held long exposure: the light trails wander.
    float3 c = 0, high = 0; float all = 0; const float j = hash(q * 431.0), n0 = floor(BEAT(9)), e = fract(BEAT(9));
    for (int n = 0; n < 30; n++) { const float f = (n + j) / 30 * 3 + mix(hash(n0), hash(n0 + 1), e) * 6; const float2 o = float2(sin(f * 1.7) + 0.4 * sin(f * 4.1), cos(f * 1.3) + 0.4 * cos(f * 3.7)) * 0.05 * k; const float3 h = PIC(q + o).rgb; const float w = 1 + 14 * pow(lum(h), 5); c += h * w; all += w; high = max(high, h * smoothstep(0.55, 1.0, lum(h))); }
    return float4(screened(c / all, high * 0.55 * k) * (1 + 0.12 * k), 1);
}
FX(fxExposurePulse)
    const float e = pow(0.5 + 0.5 * cos(CYCLE(2)), 3) * k; const float3 g = soft(s, box, asp, q, 0.05); return float4(screened(PIC(q).rgb * (1 + 1.2 * e), g * smoothstep(0.35, 0.9, lum(g)) * 1.3 * e), 1);
}
FX(fxExposureRamp)
    // From nearly black, through the right exposure, to burnt out, then back.
    const float e = sin(CYCLE(1)) * 2.1 * k; const float3 c = PIC(q).rgb * exp2(e), g = soft(s, box, asp, q, 0.045) * exp2(e); return float4(screened(c, g * smoothstep(0.7, 1.5, lum(g)) * 0.55), 1);
}
FX(fxExposureSteps)
    const float n = floor(fmod(t * 4, 5.0)); const float e = (n - 2) * 0.85 * k; return float4(PIC(q).rgb * exp2(e) + 0.02, 1);
}
FX(fxDoubleExposure)
    const float2 c = q * float2(-1, 1) / (1.25 + 0.12 * sin(CYCLE(0.5))) + float2(0.12 * sin(CYCLE(0.5)), 0.05); const float3 one = PIC(q).rgb, two = MIR(c).rgb;
    return float4(screened(one * (1 - 0.25 * k), two * k * smoothstep(0.95, 0.25, lum(one)) * mix(float3(1), a.rgb, 0.4)), 1);
}
FX(fxBurnOut)
    const float2 h = mid + float2(0.18 * cos(CYCLE(1)), 0.14 * sin(CYCLE(1))); const float e = k * 2.4 * exp(-dot(q - h, q - h) * 7) * (0.8 + 0.2 * sin(CYCLE(1))); return float4(screened(PIC(q).rgb * exp2(e), a.rgb * 0.22 * e * k), 1);
}
FX(fxShutter)
    // Blades close and open, and each opening lets in too much light.
    const float f = fract(BEAT(4)), open = smoothstep(0.0, 0.16, abs(f - 0.12)), w = atan2(q.y, q.x) + (1 - open) * 1.6, g = abs(fract(w / TAU * 7) - 0.5) / 7 * TAU, r = length(q) * cos(g - TAU / 28) - open * 0.95 * length(asp) * 0.55;
    const float3 c = PIC(q).rgb * (1 + 1.6 * k * exp(-max(f - 0.12, 0.0) * 11) * step(0.12, f)); return float4(mix(c, float3(0.05 + 0.05 * step(0.5, fract(w / TAU * 7))), smoothstep(0.0, 0.004, r) * step(0.05, k)), 1);
}

// MARK: Camera

/// How far a slow move has got, 0...1. `len` is the time for going there and coming back; when it is negative the move is made once and held.
static float eased(float t, float len) { const float x = saturate(t / -len); return len < 0 ? x * x * (3 - 2 * x) : 0.5 - 0.5 * cos(t / len * TAU); }
/// The same, but it takes its time going and snaps back.
static float wound(float t, float len) { const float x = len < 0 ? saturate(t / -len) * 0.84 : fract(t / len), y = x < 0.84 ? x / 0.84 : (1 - x) / 0.16; return y * y * (3 - 2 * y); }

/// Where the camera is looking at time t. Returns the point to read for q.
static float2 camera(int kind, float2 q, float t, float len, float k, float aim, float2 mid) {
    const float w = 0.32 * k; const float2 dir = float2(cos(aim), sin(aim)), z = q - mid;
    switch (kind) {
    case 0: return mid + z / (1 + 0.8 * k * wound(t, len));                                                  // push in
    case 1: return mid + z / (1 + 0.8 * k * (1 - wound(t, len)));                                            // pull out
    case 2: return q / (1 + w) + dir * (eased(t, len) - 0.5) * w * 0.9;                                       // pan
    case 3: return turn(q, (eased(t, len) - 0.5) * 0.9 * k) / (1 + 0.55 * k);                                 // roll
    case 4: return q / (1 + 0.22 * k) + float2(noise(float2(t * 1.7, 1)) + 0.35 * noise(float2(t * 6, 3)) - 0.67, noise(float2(t * 1.5, 5)) + 0.35 * noise(float2(t * 7, 7)) - 0.67) * 0.13 * k;  // hand held
    case 5: return turn(q, 0.014 * k * sin(CYCLE(2))) / (1 + 0.26 * k) + float2(0.022 * sin(CYCLE(2)), 0.034 * abs(sin(CYCLE(2))) - 0.017) * k * 1.7;   // walking
    case 6: return q / (1 + 0.16 * k) + (hash2(float2(floor(t * 30), 2)) - 0.5) * 0.022 * k + float2(0, 0.022 * k * sin(CYCLE(1)));  // driving
    case 7: { const float f = len < 0 ? min(t / -len * 3, 1.0) : fract(t / len) * 3, h = f < 2.5 ? 1 - exp(-f * 6) * cos(f * 9) : 1 - smoothstep(2.5, 3.0, f); return mid + z / (1 + 0.95 * k * h); }  // snap zoom
    case 8: return turn(q, 0.24 * k * sin(eased(t, len) * TAU / 4)) / (1 + 0.42 * k);                         // tilted horizon
    case 9: { const float f = fract(t / abs(len)); return q / (1 + w) + dir * w * 0.42 * (smoothstep(0.40, 0.52, f) - smoothstep(0.90, 1.0, f) - 0.5) * 2; }  // whip there and back
    case 10: return q / (1 + 0.3 * k) + 0.1 * k * float2(cos(CYCLE(1)), sin(CYCLE(1)));                       // circle
    case 11: { const float f = fract(t / abs(len) * 3), h = exp(-f * 5) * k; return mid + z / (1 + 0.45 * h); }  // beat zoom
    case 12: { const float n = floor(t / abs(len) * 4), f = fract(t / abs(len) * 4), g = 1 - exp(-f * 11); const float2 h = float2(hash(n + 3), hash(n + 9)) - 0.5, h0 = float2(hash(n + 2), hash(n + 8)) - 0.5; return q / (1 + 0.75 * k) + mix(h0, h, g) * 0.62 * k; }  // jumps from place to place
    default: { const float e = eased(t, len); return turn(z, 0.35 * k * e) / (1 + 0.7 * k * e) + mid; }      // push in while rolling
    }
}
/// v picks the move. The shutter stays open for part of each frame, so fast moves blur the way film does.
FX(fxCamera)
    const int kind = int(v + 0.5); float3 c = 0;
    for (int n = 0; n < 9; n++) c += MIR(camera(kind, q, max(t - n * 0.0036, 0.0), way.w, k, aim, mid)).rgb;
    return float4(c / 9, 1);
}
/// Moves in space around the picture: v 0 arc, 1 crane up, 2 drone from above, 3 fly past, 4 orbit, 5 sway.
FX(fxCamera3D)
    const float e = eased(t, way.w); const int kind = int(v + 0.5); float3 w = 0; float zoom = 1; float2 o = 0;
    if (kind == 0) { w.x = (e - 0.5) * 1.15 * k; zoom = 1 + 0.42 * k; }
    else if (kind == 1) { w.y = (0.5 - e) * 0.95 * k; zoom = 1 + 0.42 * k; o.y = (e - 0.5) * 0.12 * k; }
    else if (kind == 2) { w.y = -0.85 * k * (1 - e); zoom = 1 + 0.65 * k * (1 - 0.6 * e); o.y = 0.10 * k * (1 - e); }
    else if (kind == 3) { const float g = wound(t, way.w); w.x = -0.75 * k * g; w.z = 0.10 * k * g; zoom = 1 + 0.9 * k * g; o.x = 0.16 * k * g; }
    else if (kind == 4) { w = float3(0.42 * cos(CYCLE(1)), 0.30 * sin(CYCLE(1)), 0) * k; zoom = 1 + 0.4 * k; }
    else { w = float3(0.34 * sin(CYCLE(1)), 0.16 * sin(CYCLE(1) + 1), 0.05 * sin(CYCLE(1))) * k; zoom = 1 + 0.32 * k; }
    const float3 c = sheet(q / zoom, w, 1.5);
    return float4(MIR(c.xy + o).rgb, 1);
}

// MARK: Parallax

/// Reads the picture as if near things move more than far ones. `depth` is bright where things are near.
#define FXD(NAME) extern "C" float4 NAME(Pic s, Pic depth, float4 box, float4 p, float4 way, float4 a, float4 b, coreimage::destination d) { \
    const float t = p.x, k = p.y, v = p.w; \
    const float2 asp = box.zw / p.z, u = (d.coord() - box.xy) / box.zw, q = (u - 0.5) * asp, mid = way.yz; \
    const float aim = way.x; \
    (void)t; (void)k; (void)v; (void)q; (void)mid; (void)aim; (void)a; (void)b;
FXD(fxParallax)
    // v: 0 side to side, 1 push in, 2 circle, 3 rise, 4 pull out, 5 swing with a tilt.
    const float e = eased(t, way.w); const int kind = int(v + 0.5); float2 move = 0; float zoom = 0, grow = 1 + 0.10 * k;
    if (kind == 0) move = float2(cos(aim), sin(aim)) * 0.13 * sin(CYCLE(1));
    else if (kind == 1) zoom = 0.62 * e;
    else if (kind == 2) move = 0.10 * float2(cos(CYCLE(1)), sin(CYCLE(1)));
    else if (kind == 3) move = float2(0, 0.2 * (0.5 - e));
    else if (kind == 4) zoom = 0.62 * (1 - e);
    else { move = float2(0.12 * sin(CYCLE(1)), 0.03 * cos(CYCLE(1))); grow += 0.05 * k; }
    move *= k * 1.5; zoom *= k;
    const float2 base = (kind == 5 ? turn(q, 0.05 * k * sin(CYCLE(1))) : q) / grow; float2 c = base;
    // Walk towards the point whose own depth puts it here.
    for (int n = 0; n < 7; n++) { const float z = at(depth, box, c / asp + 0.5).r; c = mix(c, mid + (base - mid) / (1 + zoom * (0.25 + z)) - move * (z - 0.42), 0.75); }
    const float near = at(depth, box, c / asp + 0.5).r;
    return float4(MIR(c).rgb * (1 - 0.10 * k * (1 - near)), 1);
}
FX(fxParallaxCard)
    // The picture floats over a large blurred copy that drifts the other way.
    const float2 move = float2(sin(CYCLE(1)), 0.5 * cos(CYCLE(1))) * k; const float2 c = (q - move * 0.06) * 1.34, h = asp / 2; const float e = roundBox(c, h, 0.035), dark = smoothstep(0.13, -0.05, roundBox((q - move * 0.10 + float2(0, 0.035)) * 1.34, h, 0.05));
    const float3 back = soft(s, box, asp, q / 1.7 + move * 0.09, 0.07) * 0.8 * (1 - 0.55 * dark);
    return float4(mix(back, PIC(c).rgb, smoothstep(0.003, -0.003, e)), 1);
}
FX(fxParallaxStrips)
    const float2 c = turn(q, -aim); const float i = floor(c.x * 6.5), near = 0.3 + 0.7 * hash(i + 3); const float2 o = float2(0, sin(CYCLE(1)) * near * 0.17 * k); const float f = fract(c.x * 6.5);
    return float4(MIR(turn(c / (1 + 0.22 * k * near) + o, aim)).rgb * (1 - 0.35 * k * smoothstep(0.10, 0.0, f)), 1);
}
FX(fxParallaxLayers)
    // Cut-out windows at different depths, all showing the same view.
    const float2 move = float2(sin(CYCLE(1)), cos(CYCLE(0.5)) * 0.6) * k; float3 c = MIR(q / 1.5 + move * 0.10).rgb * 0.5;
    for (int n = 1; n < 5; n++) { const float z = n / 4.0; const float2 h = q + move * 0.13 * z; const float e = roundBox(h, asp / 2 * (1.02 - 0.17 * n), 0.05); c = mix(c * (1 - 0.4 * smoothstep(0.07, 0.0, e)), MIR(q / (1.5 - 0.5 * z) + move * (0.10 - 0.10 * z)).rgb * (0.5 + 0.5 * z), smoothstep(0.002, -0.002, e)); }
    return float4(c, 1);
}

// MARK: Body

// `depth` carries three versions of where the person is: r exact, g slightly soft, b very soft.
static float3 behind(Pic s, Pic depth, float4 box, float2 asp, float2 q, float r) {
    // A blur of the background that leaves the person out, so their colours don't bleed into it.
    float3 c = 0; float all = 0.0001; const float spin = hash(q * 517.0) * TAU;
    for (int n = 0; n < 22; n++) { const float w = n * 2.39996 + spin, m = sqrt((n + 0.5) / 22) * r; const float2 h = q + m * float2(cos(w), sin(w)); const float weight = 1.001 - at(depth, box, h / asp + 0.5).r; c += MIR(h).rgb * weight; all += weight; }
    return c / all;
}
#define BODY(Q) at(depth, box, (Q) / asp + 0.5)

FXD(fxBodyGlow)
    const float3 m = BODY(q).rgb; const float glow = (m.b * 1.5 + m.g * 0.8) * (1 - m.r) * (0.8 + 0.2 * sin(CYCLE(2)));
    return float4(screened(PIC(q).rgb * (1 - 0.35 * k * (1 - m.r)), a.rgb * glow * k * 1.5), 1);
}
FXD(fxBodyNeon)
    const float3 m = BODY(q).rgb; const float line = smoothstep(0.16, 0.02, abs(m.g - 0.34)) * (1 - m.r), on = 0.85 + 0.15 * step(0.25, noise(float2(t * 14, 1))); const float3 c = mix(a.rgb, b.rgb, 0.5 + 0.5 * sin(u.y * 5 - CYCLE(1)));
    return float4(screened(PIC(q).rgb * mix(1 - 0.72 * k, 1.0, m.r), (c * (line * 1.3 + m.b * (1 - m.r) * 0.75) + 0.55 * line) * on * k * 1.3), 1);
}
FXD(fxBodySticker)
    const float3 m = BODY(q).rgb; const float2 o = q + float2(-0.012, 0.016); const float shade = BODY(o).b; const float3 back = mix(PIC(q).rgb, a.rgb, v) * (1 - 0.5 * k * smoothstep(0.2, 0.9, shade));
    return float4(mix(mix(back, b.rgb, smoothstep(0.05, 0.09, m.g)), PIC(q).rgb, smoothstep(0.35, 0.65, m.r)), 1);
}
FXD(fxBodyRainbow)
    const float3 m = BODY(q).rgb; const float ring = smoothstep(0.02, 0.3, m.b) * (1 - m.r);
    return float4(screened(PIC(q).rgb * (1 - 0.5 * k * (1 - m.r)), hue(m.b * 1.6 - t * 0.55) * ring * (0.5 + 0.5 * m.b) * k * 1.6), 1);
}
FXD(fxBodyFire)
    float heat = 0;
    for (int n = 0; n < 9; n++) { const float y = n * 0.026; const float2 h = q - float2((noise(float2(q.x * 9 + n, q.y * 6 - t * 3.2)) - 0.5) * 0.13 * (n / 8.0), y); heat = max(heat, BODY(h).g * (1 - n / 9.5)); }
    const float m = BODY(q).r, n = clouds(float2(q.x * 8, q.y * 5 - t * 2.6)), f = saturate(heat * (0.55 + 1.1 * n) - 0.22) * (1 - m * 0.92); const float3 fire = float3(smoothstep(0.02, 0.35, f), sq(smoothstep(0.08, 0.75, f)), sq(sq(smoothstep(0.3, 0.95, f))));
    return float4(screened(PIC(q).rgb * mix(1 - 0.45 * k, 1.0, m), fire * mix(float3(1), a.rgb, v) * k * 1.6), 1);
}
FXD(fxBodyElectric)
    const float m = BODY(q).r, n = floor(BEAT(42)); float add = 0;
    for (int i = 0; i < 3; i++) { const float2 o = (float2(noise(q * (13 + 9 * i) + n * 3.7 + i), noise(q * (13 + 9 * i) + n * 5.1 + 20 + i)) - 0.5) * (0.06 + 0.03 * i); add += smoothstep(0.12, 0.0, abs(BODY(q + o).g - 0.4)) * step(0.35, noise(q * 5 + n + i * 9)); }
    return float4(screened(PIC(q).rgb * mix(1 - 0.5 * k, 1.0, m), (a.rgb * (add * 0.9 + BODY(q).b * (1 - m) * 0.45) + 0.4 * add) * (1 - 0.7 * m) * k * 1.5), 1);
}
FXD(fxBodyBlurBehind)
    const float m = smoothstep(0.3, 0.7, BODY(q).r); return float4(m > 0.999 ? PIC(q).rgb : mix(behind(s, depth, box, asp, q, 0.10 * k), PIC(q).rgb, m), 1);
}
FXD(fxBodyMonoBehind)
    const float m = smoothstep(0.3, 0.7, BODY(q).r); const float3 c = PIC(q).rgb; const float l = lum(c); return float4(mix(mix(c, mix(a.rgb, b.rgb, l), k * 1.3), saturate((c - l) * (1 + 0.25 * k) + l), m), 1);
}
FXD(fxBodySpotlight)
    const float3 m = BODY(q).rgb; const float3 c = PIC(q).rgb; return float4(c * mix(1 - 0.88 * k + 0.55 * k * m.b, 1.05, m.r) + a.rgb * 0.12 * k * m.b * (1 - m.r), 1);
}
FXD(fxBodyZoomBehind)
    float3 c = 0; float all = 0.0001; const float j = hash(q * 431.0);
    for (int n = 0; n < 24; n++) { const float2 h = mid + (q - mid) * (1 - 0.6 * k * (n + j) / 24); const float w = 1.001 - BODY(h).r; c += PIC(h).rgb * w; all += w; }
    return float4(mix(c / all * 1.06, PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyNeonRoom)
    // A glowing grid floor and a striped sun behind the person.
    const float m = smoothstep(0.3, 0.7, BODY(q).r), line = -0.10 * asp.y; float3 c = mix(float3(0.03, 0.01, 0.09), a.rgb * 0.35, smoothstep(0.35, -0.12, q.y)); const float r = length(q - float2(0, 0.14));
    c = mix(c, mix(b.rgb, float3(1, 0.85, 0.3), smoothstep(0.0, 0.42, q.y + 0.06)), smoothstep(0.262, 0.258, r) * step(0.32 - 0.9 * (q.y + 0.10), fract(q.y * 24 - BEAT(1)) + step(0.2, q.y))); c += b.rgb * 0.22 * exp(-max(r - 0.26, 0.0) * 7);
    if (q.y < line) { const float z = 0.07 / (line - q.y + 0.004); const float2 g = abs(fract(float2(q.x * z * 5, z * 4 - t * 1.4)) - 0.5); c = mix(float3(0.05, 0.01, 0.12), a.rgb * 1.2, smoothstep(0.40, 0.49, max(g.x, g.y)) * smoothstep(3.5, 0.3, z)); }
    const float3 rim = a.rgb * BODY(q).b * (1 - m) * 0.5; return float4(mix(mix(PIC(q).rgb, c + rim, saturate(k * 1.45)), PIC(q).rgb, m), 1);
}
FXD(fxBodyColourBehind)
    // v 0 plain, 1 dots, 2 stripes, 3 burst.
    const float m = smoothstep(0.3, 0.7, BODY(q).r); float w = saturate(u.y + 0.1 * sin(CYCLE(1)));
    if (v > 0.5 && v < 1.5) { const float2 g = fract(turn(q, 0.6) * 16 + t * 0.15) - 0.5; w = smoothstep(0.02, -0.02, length(g) - 0.46 * u.y); } else if (v > 1.5 && v < 2.5) w = step(0.5, fract(dot(q, float2(6, 6)) + t * 0.4)); else if (v > 2.5) w = step(0.5, fract(atan2(q.y + 0.1, q.x) / TAU * 14 + t * 0.12));
    const float shade = BODY(q + float2(-0.014, 0.02)).b; return float4(mix(mix(PIC(q).rgb, mix(a.rgb, b.rgb, w) * (1 - 0.35 * shade), saturate(k * 1.45)), PIC(q).rgb, m), 1);
}
FXD(fxBodyClones)
    // v copies on each side, fading as they get further away.
    float3 c = PIC(q).rgb; const int n0 = int(v + 0.5);
    for (int n = n0; n > 0; n--) for (int e = -1; e < 2; e += 2) { const float2 h = q - float2(e * n * (0.24 + 0.03 * sin(CYCLE(1))), 0.0); if (abs(h.x) > asp.x / 2) continue; c = mix(c, PIC(h).rgb * mix(float3(1), n % 2 == 0 ? a.rgb : b.rgb, 0.35), smoothstep(0.35, 0.65, BODY(h).r) * (0.92 - 0.2 * n) * min(k * 1.4, 1.0)); }
    return float4(mix(c, PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyTrail)
    float3 c = PIC(q).rgb; const float2 dir = float2(cos(aim), sin(aim));
    for (int n = 6; n > 0; n--) { const float2 h = q - dir * n * (0.05 + 0.02 * sin(CYCLE(1))) * k * 1.5; const float w = smoothstep(0.35, 0.65, BODY(h).r); c = mix(c, mix(hue(n / 6.0 + t * 0.2) * (0.35 + lum(PIC(h).rgb)), PIC(h).rgb, 0.2), w * (0.85 - 0.09 * n)); }
    return float4(mix(c, PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyGiant)
    const float2 h = (q - float2(0.08 * sin(CYCLE(0.5)), -0.06)) / (1.9 + 0.1 * sin(CYCLE(1))); const float3 back = PIC(q).rgb * (1 - 0.35 * k); const float3 c = mix(back, screened(back * 0.6, PIC(h).rgb * a.rgb), smoothstep(0.3, 0.7, BODY(h).r) * 0.85 * k);
    return float4(mix(c, PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyShadow)
    const float2 o = float2(0.13 + 0.02 * sin(CYCLE(1)), 0.02) * k * 1.4; const float w = BODY((q - o) / 1.06).g; return float4(mix(PIC(q).rgb * mix(float3(1), a.rgb, 0.85 * smoothstep(0.25, 0.75, w)), PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodySilhouette)
    const float3 m = BODY(q).rgb, c = PIC(q).rgb; const float in = smoothstep(0.3, 0.7, m.r); const float3 fill = mix(a.rgb, b.rgb, saturate(u.y + 0.25 * sin(CYCLE(1) + u.x * 3)) * v); return float4(mix(mix(c, screened(c, float3(0.22)), k), mix(c, fill, saturate(k * 1.45)), in), 1);
}
FXD(fxBodyGlitch)
    const float n = floor(BEAT(33)), i = floor(u.y * 18), o = step(0.62, hash(float2(i, n))) * (hash(float2(i, n + 3)) - 0.5) * 0.3 * k, w = 0.018 * k; const float2 h = q + float2(o, 0); const float in = smoothstep(0.3, 0.7, BODY(h).r);
    const float3 body = float3(PIC(h + float2(w, 0)).r, PIC(h).g, PIC(h - float2(w, 0)).b); const float ghost = smoothstep(0.3, 0.7, BODY(h + float2(w * 2, 0)).r) - in, other = smoothstep(0.3, 0.7, BODY(h - float2(w * 2, 0)).r) - in;
    return float4(mix(PIC(q).rgb, body, in) + saturate(ghost) * a.rgb * 0.7 + saturate(other) * b.rgb * 0.7, 1);
}
FXD(fxBodyHologram)
    const float in = smoothstep(0.3, 0.7, BODY(q).r), l = lum(PIC(q).rgb), rows = 0.6 + 0.4 * sin(u.y * 440 - CYCLE(4)), on = 0.85 + 0.15 * step(0.3, noise(float2(t * 17, 3))); const float3 e = edge(s, box, asp, q, 0.005), back = PIC(q).rgb;
    const float3 body = a.rgb * (0.12 + l * 0.9 + smoothstep(0.2, 1.4, e.z) * 0.8) * rows * on + back * 0.12; const float beam = smoothstep(0.5, 0.0, abs(q.x) - 0.2 * (1 - u.y)) * smoothstep(0.35, 0.0, u.y);
    return float4(mix(back * (1 - 0.6 * k) + a.rgb * beam * 0.25 * k, mix(back, body, saturate(k * 1.45)), in), 1);
}
FXD(fxBodyRays)
    const float m = BODY(q).r, w = atan2(q.y - 0.02, q.x) / TAU, r = length(q); const float ray = smoothstep(0.35, 0.65, noise(float2((w + 0.5) * 34, t * 1.3))) * smoothstep(0.75, 0.1, r) + BODY(q).b * 0.7;
    return float4(screened(PIC(q).rgb * mix(1 - 0.55 * k, 1.0, m), mix(a.rgb, b.rgb, r * 1.8) * ray * (1 - m) * k * 1.35), 1);
}
FXD(fxBodyRings)
    const float3 m = BODY(q).rgb; const float x = m.b * 5 + t * 1.3, line = smoothstep(0.16, 0.04, abs(fract(x) - 0.5)) * smoothstep(0.015, 0.15, m.b) * (1 - m.r); return float4(screened(PIC(q).rgb * mix(1 - 0.4 * k, 1.0, m.r), mix(a.rgb, b.rgb, m.b) * (line * 1.3 + 0.3 * m.b * (1 - m.r)) * k * 1.4), 1);
}
FXD(fxBodySparkle)
    const float3 m = BODY(q).rgb; float add = 0;
    for (int n = 0; n < 2; n++) { const float z = 15 + 11 * n; const float2 g = q * z + float2(0, -t * (0.6 + 0.4 * n)) + n * 7, i = floor(g), h = hash2(i), f = g - i - 0.5 - (h - 0.5) * 0.6; const float on = BODY((i + 0.5 + (h - 0.5) * 0.6 - n * 7 + float2(0, t * (0.6 + 0.4 * n))) / z).b;
        add += smoothstep(0.05, 0.4, on) * pow(0.5 + 0.5 * sin(CYCLE(round(1.5 + 2 * h.x)) + h.y * 30), 3) * (exp(-dot(f, f) * 60) + exp(-abs(f.x) * 30) * exp(-abs(f.y) * 7) + exp(-abs(f.y) * 30) * exp(-abs(f.x) * 7)); }
    return float4(screened(PIC(q).rgb * mix(1 - 0.35 * k, 1.0, m.r), a.rgb * (add * 1.3 * (1 - 0.6 * m.r) + 0.4 * m.b * (1 - m.r)) * k * 1.4), 1);
}
FXD(fxBodyPixelBehind)
    const float z = 26 - 12 * k; const float2 h = (floor(q * z) + 0.5) / z; return float4(mix(behind(s, depth, box, asp, h, 0.03), PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyInkBehind)
    const float n = floor(BEAT(21)); const float3 e = edge(s, box, asp, q + (noise(q * 14 + n * 3) - 0.5) * 0.01, 0.004); const float l = lum(PIC(q).rgb), shade = smoothstep(0.6, 0.2, l) * smoothstep(0.3, 0.15, abs(fract(turn(q, 0.8).y * 60) - 0.5));
    return float4(mix(mix(PIC(q).rgb, mix(b.rgb * (0.95 + 0.06 * noise(q * 150)), a.rgb, saturate(smoothstep(0.25, 0.8, e.z) + 0.7 * shade)), saturate(k * 1.45)), PIC(q).rgb, smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyMetal)
    const float2 r = float2(0.008, 0); const float l = lum(soft(s, box, asp, q, 0.022)), x = lum(soft(s, box, asp, q + r.xy, 0.022)) - l, y = lum(soft(s, box, asp, q + r.yx, 0.022)) - l, w = 0.5 + 0.5 * sin(l * 20 + (x - y) * 60 + CYCLE(1)), rim = BODY(q).b;
    const float3 metal = mix(a.rgb, b.rgb, smoothstep(0.1, 0.9, w * 0.7 + l * 0.4)) + pow(saturate(0.5 + (y - x) * 14 + 0.3 * w), 6) * 0.8 + smoothstep(0.85, 0.5, rim) * 0.25; return float4(mix(PIC(q).rgb, mix(PIC(q).rgb, metal, saturate(k * 1.45)), smoothstep(0.3, 0.7, BODY(q).r)), 1);
}
FXD(fxBodyDust)
    // The person comes apart into squares that blow away along the direction.
    const float2 dir = float2(cos(aim), sin(aim)); const float wave = 0.5 + 0.5 * sin(CYCLE(1) - 1.2); float3 c = PIC(q).rgb; float3 dust = c; float on = 0;
    for (int n = 1; n < 12; n++) { const float far = n * 0.030; const float2 o = q - dir * far - float2(0, 0.03 * sin(n + q.x * 9 + CYCLE(1))), cell = floor(o * 62), h = (cell + 0.5) / 62; const float keep = hash(cell + n * 7.0), front = dot(h, dir) * 1.2 + 0.35; if (BODY(h).r > 0.5 && keep < (0.52 - 0.04 * n) * k * 1.6 && front > 0.75 - wave * 0.9) { const float2 f = abs(o * 62 - cell - 0.5); if (max(f.x, f.y) < 0.42 - 0.02 * n) { dust = PIC(h).rgb; on = 1; } } }
    const float2 cell = floor(q * 62); const float gone = BODY(q).r * step(hash(cell), 0.55 * k * 1.4) * step(0.75 - wave * 0.9, dot(q, dir) * 1.2 + 0.05);
    if (on < 0.5 && gone > 0) c = mix(c, behind(s, depth, box, asp, q, 0.12), gone);
    return float4(mix(c, dust, on), 1);
}

// MARK: Transitions

// `s` is the clip that ends and `z` the one that starts.
//   p     progress 0...1, strength 0...1, short side in pixels, one number of its own
#define TX(NAME) extern "C" float4 NAME(Pic s, Pic z, float4 box, float4 p, float4 way, float4 a, float4 b, coreimage::destination d) { \
    const float x = p.x, k = p.y, v = p.w; \
    const float2 asp = box.zw / p.z, u = (d.coord() - box.xy) / box.zw, q = (u - 0.5) * asp, mid = way.yz; \
    const float aim = way.x, e = x * x * (3 - 2 * x), hump = sin(x * TAU / 2); const float2 dir = float2(cos(aim), sin(aim)); \
    (void)k; (void)v; (void)q; (void)mid; (void)e; (void)hump; (void)dir; (void)a; (void)b;
#define OLD(Q) mirrored(s, box, (Q) / asp + 0.5).rgb
#define NEW(Q) mirrored(z, box, (Q) / asp + 0.5).rgb

/// Both clips are filmed by one camera that keeps moving through the cut.
static float3 travel(Pic s, Pic z, float4 box, float2 asp, float2 q, int kind, float x, float k, float aim, float2 mid) {
    const bool in = x >= 0.5; const float f = saturate(in ? 2 - 2 * x : 2 * x), e = f * f * f, g = in ? -e : e; const float2 dir = float2(cos(aim), sin(aim)); float2 c = q;
    if (kind == 0) c = mid + (q - mid) / (in ? 1 - 0.8 * k * e : 1 + 2.4 * k * e);
    else if (kind == 1) c = mid + (q - mid) / (in ? 1 + 2.4 * k * e : 1 - 0.8 * k * e);
    else if (kind == 2) c = q + dir * g * 1.9 * k;
    else if (kind == 3) c = turn(q, g * 2.2 * k) / (1 + 0.4 * k * e);
    else if (kind == 4) c = turn(q, g * 4.4 * k) / (in ? 1 - 0.55 * k * e : 1 + 1.7 * k * e);
    else if (kind == 5) c = q * (1 - (in ? -1.6 : 1.2) * k * e * smoothstep(0.0, 0.9, length(q)));
    else if (kind == 6) c = turn(q, (hash(floor(x * 26) + 5) - 0.5) * 0.5 * k * f) + (hash2(float2(floor(x * 26), 3)) - 0.5) * 0.5 * k * f * f;
    else if (kind == 7) { const float h = 2 * x - 1; c = q + float2(0, in ? -1.2 * asp.y * abs(cos(h * 7.5)) * exp(-h * 5.5) : e * 1.2 * asp.y); }
    else if (kind == 8) { const float2 o = float2(0, 0.75 * asp.y); c = turn(q - o, g * 1.7 * k) + o; }
    else if (kind == 9) { const float h = 2 * x - 1; c = mid + (q - mid) / (in ? 1 + 0.9 * k * exp(-h * 6) * cos(h * 21) : 1 + 2.6 * k * e); }
    else if (kind == 10) c = sheet(q / (1 + 0.5 * e), float3(g * 1.7 * k, 0, 0), 1.3).xy;
    else if (kind == 11) c = sheet(q / (1 + 0.5 * e), float3(0, g * 1.7 * k, 0), 1.3).xy;
    else if (kind == 12) c = sheet(q / (1 + 1.5 * k * e), float3(0, (in ? 1.0 : -1.0) * e * 1.4 * k, g * 0.7 * k), 1.3).xy;
    else if (kind == 13) c = q / (1 + 0.25 * f) + (float2(noise(float2(x * 11, 1)), noise(float2(x * 9, 6))) - 0.5) * 0.9 * k * f + dir * g * 0.9 * k;
    else if (kind == 14) c = turn(q, g * 9 * k * exp(-length(q) * 2.2));
    else if (kind == 15) c = turn(q, g * 0.7 * k) / (in ? 1 - 0.6 * k * e : 1 + 1.6 * k * e) + dir * g * 0.7 * k;
    const float3 now = in ? NEW(c) : OLD(c);
    return now;
}
TX(txCamera)
    float3 c = 0; const float j = hash(q * 431.0);
    for (int n = 0; n < 16; n++) c += travel(s, z, box, asp, q, int(v + 0.5), saturate(x + ((n + j) / 16 - 0.5) * 0.10), k * 1.43, aim, mid);
    return float4(c / 16, 1);
}
TX(txSlide)
    // v: how far the old clip moves with it. 0 covers, 0.35 is parallax, 1 pushes.
    const float far = dot(abs(dir), asp); float3 c = 0;
    for (int n = 0; n < 8; n++) { const float w = saturate(x + (n / 8.0 - 0.5) * 0.05), g = w * w * w * (w * (w * 6 - 15) + 10), line = dot(q, dir) - far * (0.5 - g);
        c += line > 0 ? NEW(q - dir * far * (1 - g)) : OLD(q + dir * far * g * v) * (1 - (1 - v) * 0.5 * g) * (1 - (1 - v) * 0.45 * exp(line * 13)); }
    return float4(c / 8, 1);
}
TX(txUncover)
    const float far = dot(abs(dir), asp), g = x * x * (3 - 2 * x), line = dot(q, dir) + far * (0.5 - g) * -1; const bool old = dot(q, dir) < far * (0.5 - g);
    return float4(old ? OLD(q + dir * far * g) : NEW(q - dir * far * 0.3 * (1 - g)) * (0.55 + 0.45 * g) * (1 - 0.4 * exp(-abs(line) * 13)), 1);
}
TX(txParallaxStrips)
    const float2 c = turn(q, -aim); const float i = floor((c.x / max(asp.x, asp.y) + 0.5) * max(v, 2.0)), w = saturate(x * 1.6 - 0.6 * hash(i + 2)), g = w * w * (3 - 2 * w), way1 = fmod(i, 2.0) < 0.5 ? 1 : -1, far = max(asp.x, asp.y) * 1.02; const float y = c.y + way1 * far * g; const bool in = way1 > 0 ? y > far / 2 : y < -far / 2;
    return float4(in ? NEW(turn(float2(c.x, c.y - way1 * far * (1 - g)), aim)) : OLD(turn(float2(c.x, y), aim)) * (1 - 0.35 * g), 1);
}
TX(txThroughFrame)
    // The camera flies through a window in the old clip.
    const float g = x * x * (3 - 2 * x), zoom = exp2(4.4 * g), hole = roundBox(q / zoom - mid * (1 - 1 / zoom), asp * 0.11 * smoothstep(0.0, 0.12, x), 0.012); float3 c = 0;
    for (int n = 0; n < 8; n++) { const float w = zoom * (1 + 0.035 * n * hump); c += OLD(mid * (1 - 1 / w) + q / w); }
    return float4(mix(c / 8 * (1 - 0.35 * smoothstep(0.05, 0.0, hole)), NEW(q / (0.55 + 0.45 * g)), smoothstep(0.002, -0.002, hole)), 1);
}
TX(txDepthZoom)
    // The old clip comes apart into three frames, one behind the other, and the camera flies through them to the new one.
    const float g = x * x * (3 - 2 * x); float3 c = NEW(q / (0.55 + 0.45 * g)) * (0.45 + 0.55 * g);
    for (int n = 2; n >= 0; n--) {
        const float w = saturate(g * 1.5 - 0.16 * n), zoom = exp2(3.4 * w * w * (0.6 + k * 0.6)); const float2 h = q / zoom;
        const float hole = n == 2 ? -0.02 : roundBox(h, asp / 2 * (n == 0 ? 0.72 : 0.42), 0.04), opened = n == 2 ? roundBox(h, asp / 2 * 0.42 * smoothstep(0.05, 0.75, g), 0.03) : hole;
        c *= 1 - 0.45 * smoothstep(0.10, 0.0, -opened) * step(opened, 0.0) * smoothstep(0.0, 0.1, x);
        c = mix(c, OLD(h) * (1 - 0.10 * n * hump), smoothstep(-0.002, 0.002, opened));
    }
    return float4(c, 1);
}

// Turning in space.
TX(txCube)
    // v 0 seen from outside, 1 from inside.
    const float2 h2 = turn(q, -aim); const float wide = abs(dir.x) * asp.x + abs(dir.y) * asp.y, h = wide / 2, focus = 1.4, w = e * TAU / 4; float3 c = 0.02;
    const float side = v < 0.5 ? 1 : -1; const float3 from = float3(0, 0, v < 0.5 ? -(focus + h) - 0.45 * hump : -(focus - h) + 0.0), look = float3(h2, focus);
    for (int n = 0; n < 2; n++) { const float g = side * (n == 0 ? w : w - TAU / 4); const float3 out = float3(sin(g), 0, -cos(g)) * side, right = float3(cos(g), 0, sin(g)); const float facing = dot(look, v < 0.5 ? out : -out); if (facing >= 0) continue; const float3 nn = v < 0.5 ? out : -out; const float t1 = (v < 0.5 ? (h - dot(from, out)) / dot(look, out) : (-h - dot(from, nn)) / dot(look, nn)); if (t1 < 0) continue; const float3 hit = from + look * t1; const float2 m = float2(dot(hit, right), hit.y);
        if (abs(m.x) <= h * 1.002) { const float2 pic = turn(m, aim); if (abs(pic.x) <= asp.x / 2 * 1.002 && abs(pic.y) <= asp.y / 2 * 1.002) c = (n == 0 ? OLD(pic) : NEW(pic)) * (0.35 + 0.65 * abs(cos(g))); } }
    return float4(c, 1);
}
TX(txFlip)
    const float w = e * TAU / 2; const float2 h2 = turn(q, -aim); const float3 c = sheet(h2 * (1 + 0.55 * hump), float3(w, 0, 0), 1.6); const bool back = c.z < 0; const float2 pic = turn(float2(back ? -c.x : c.x, c.y), aim);
    if (abs(pic.x) > asp.x / 2 || abs(pic.y) > asp.y / 2) return float4(a.rgb * (0.6 + 0.4 * u.y), 1);
    return float4((back ? NEW(pic) : OLD(pic)) * (0.45 + 0.55 * abs(cos(w))), 1);
}
TX(txDoors)
    // The old clip opens like double doors.
    const float2 c = turn(q, -aim); const float half1 = (abs(dir.x) * asp.x + abs(dir.y) * asp.y) / 2, side = c.x < 0 ? -1 : 1, w = e * 1.62, focus = 1.6; const float3 hinge = float3(side * half1, 0, 0), look = float3(c, focus), from = float3(0, 0, -focus); const float3 along = float3(-side * cos(w), 0, sin(w)), out = float3(sin(w) * side, 0, cos(w));
    const float hit = dot(hinge - from, out) / dot(look, out); const float3 m = from + look * hit; const float r = dot(m - hinge, along); const float3 new1 = NEW(q / (0.78 + 0.22 * e)) * (0.4 + 0.6 * e);
    if (hit <= 0 || r < 0 || r > half1) return float4(new1, 1);
    const float2 pic = turn(float2(side * (half1 - r), m.y), aim); if (abs(pic.y) > asp.y / 2 || abs(pic.x) > asp.x / 2) return float4(new1, 1);
    return float4(OLD(pic) * (1 - 0.6 * sin(w)), 1);
}
TX(txFoldAway)
    const float n = 5, open = 1 - e; const float2 c = turn(q, -aim); const float wide = abs(dir.x) * asp.x + abs(dir.y) * asp.y, y = (c.x / wide + 0.5) / max(open, 0.001), i = floor(y * n), f = fract(y * n); const float up = fmod(i, 2.0) < 0.5 ? f : 1 - f, tall = 1 + 0.35 * hump * up;
    const float2 pic = turn(float2((y - 0.5) * wide, c.y * tall), aim); if (y > 1 || abs(pic.y) > asp.y / 2 || abs(pic.x) > asp.x / 2) return float4(NEW(q) * (0.6 + 0.4 * e), 1);
    return float4(OLD(pic) * (1 - hump * (fmod(i, 2.0) < 0.5 ? 0.15 : 0.6)), 1);
}
TX(txFlipTiles)
    const float z1 = max(v, 2.0); const float2 g = q * z1, i = floor(g), f = g - i - 0.5; const float w = saturate(x * 2.1 - 1.1 * saturate(dot((i + 0.5) / z1, dir) / dot(abs(dir), asp) + 0.5)), c = cos(w * TAU / 2), y = f.x / max(abs(c), 0.01); if (abs(y) > 0.5) return float4(a.rgb, 1);
    const float2 pic = (i + 0.5 + float2(y, f.y)) / z1; return float4((c > 0 ? OLD(pic) : NEW(pic)) * (0.45 + 0.55 * abs(c)), 1);
}
TX(txBlinds)
    const float2 c = turn(q, -aim); const float n = max(v, 3.0), y = c.y * n, i = floor(y), f = fract(y) - 0.5, w = saturate(x * 1.35 - 0.05 * fmod(abs(i), 6.0)), g = cos(w * w * (3 - 2 * w) * TAU / 2), h = f / max(abs(g), 0.01); if (abs(h) > 0.5) return float4(a.rgb, 1);
    const float2 pic = turn(float2(c.x, (i + 0.5 + h) / n), aim); return float4((g > 0 ? OLD(pic) : NEW(pic)) * (0.4 + 0.6 * abs(g)), 1);
}
TX(txSwap)
    // Two cards trade places in depth.
    const float w = e * TAU / 2, zo = 1 / (1 + 0.55 * hump + 0.0), zn = 1 / (1 + 0.55 * hump); const float2 o = dir * 0.36 * hump * dot(abs(dir), asp), co = (q + o) / zo, cn = (q - o) / zn; float3 c = a.rgb * (0.5 + 0.5 * u.y); const bool newOnTop = x > 0.5; (void)w;
    for (int n = 0; n < 2; n++) { const bool now = (n == 1) == newOnTop; const float2 h = now ? cn : co; const float edge1 = roundBox(h, asp / 2, 0.05 * hump); c *= 1 - 0.35 * hump * smoothstep(0.12, 0.0, edge1); c = mix(c, (now ? NEW(h) : OLD(h)) * (n == 0 ? 1 - 0.45 * hump : 1.0), smoothstep(0.002, -0.002, edge1)); }
    return float4(c, 1);
}

// Shapes and wipes.
TX(txShape)
    // v: circle, heart, star, diamond, square. b draws the rim.
    const float far = length(asp) * (v < 0.5 ? 0.52 : v < 1.5 ? 1.35 : v < 2.5 ? 1.7 : v < 3.5 ? 0.86 : 0.62) + length(mid), r = e * far * 1.05 + 0.0001, c = shape(turn(q - mid, (1 - e) * 1.2 * (v > 1.5 ? k : 0.0)), v, r); const float w = 0.016 * k;
    return float4(mix(mix(OLD(mid + (q - mid) / (1 + 0.25 * e)), NEW(mid + (q - mid) * (1 - 0.25 * (1 - e))), smoothstep(0.002, -0.002, c)), b.rgb, smoothstep(w, w * 0.7, abs(c)) * step(0.002, x) * b.a), 1);
}
TX(txShapeClose)
    const float far = length(asp) * (v < 0.5 ? 0.52 : v < 1.5 ? 1.35 : v < 2.5 ? 1.7 : v < 3.5 ? 0.86 : 0.62) + length(mid), g = abs(1 - 2 * x), c = shape(q - mid, v, g * g * far * 1.05); return float4(mix(a.rgb, x < 0.5 ? OLD(q) : NEW(q), smoothstep(0.002, -0.002, c)), 1);
}
TX(txWipe)
    // Strength sets how soft the edge is; b lights it up.
    const float far = dot(abs(dir), asp), soft1 = 0.004 + 0.35 * k * k, w = (dot(q, dir) / far + 0.5) * -1 + 1, line = e * (1 + 2 * soft1) - soft1 - w; const float m = smoothstep(-soft1, soft1, line);
    return float4(mix(OLD(q), NEW(q), m) + b.rgb * b.a * exp(-abs(line) * 26) * hump, 1);
}
TX(txFan)
    // v blades sweep round together; 1 is a clock.
    const float2 c = q - mid; const float w = fract(atan2(c.x, c.y) / TAU * max(v, 1.0)); return float4(mix(OLD(q), NEW(q), smoothstep(-0.004, 0.004, e * 1.01 - w)), 1);
}
TX(txBars)
    const float2 c = turn(q, -aim); const float n = max(v, 2.0), wide = max(asp.x, asp.y), i = floor((c.x / wide + 0.5) * n), w = saturate(x * 1.7 - 0.7 * abs(i / (n - 1) - 0.5 * k * 1.43) ), g = w * w * (3 - 2 * w), way1 = fmod(abs(i), 2.0) < 0.5 ? 1 : -1, far = wide * 1.01; const float h = way1 * c.y;
    return float4(h > far * (0.5 - g) ? NEW(turn(float2(c.x, c.y - way1 * far * (1 - g) * 0.35), aim)) : OLD(q), 1);
}
TX(txCells)
    // v: 0 squares in a wave, 1 scattered squares, 2 growing dots, 3 hexagons, 4 broken glass, 5 triangles.
    const int kind = int(v + 0.5); const float across = saturate(dot(q, dir) / dot(abs(dir), asp) + 0.5); float2 id = 0, to = 0; float m = 0;
    if (kind == 0 || kind == 1) { id = floor(q * 9); const float h = kind == 0 ? saturate(dot((id + 0.5) / 9, dir) / dot(abs(dir), asp) + 0.5) : hash(id + 3); const float2 f = abs(fract(q * 9) - 0.5); m = step(max(f.x, f.y), 0.5 * saturate(x * 2.2 - 1.2 * h)); }
    else if (kind == 2) { const float2 f = fract(turn(q, 0.5) * 15) - 0.5; m = smoothstep(0.03, -0.03, length(f) - 0.75 * saturate(x * 2.1 - 1.1 * across)); }
    else if (kind == 3) { const float2 g = q * 6, h1 = float2(1, 1.7320508), i1 = (fract(g / h1) - 0.5) * h1, i2 = (fract(g / h1 + 0.5) - 0.5) * h1, f = dot(i1, i1) < dot(i2, i2) ? i1 : i2; id = g - f; const float2 w = abs(f); m = step(max(w.x, dot(w, float2(0.5, 0.8660254))), 0.51 * saturate(x * 2.2 - 1.2 * saturate(dot(id / 6, dir) / dot(abs(dir), asp) + 0.5))); }
    else if (kind == 4) { const float c = cells(q * 5 + 2, 0, id, to), h = hash(id), w = saturate(x * 1.9 - 0.9 * h), g = w * w; const float2 o = q + float2((hash(id + 4) - 0.5) * 0.4 * g, 1.3 * g); const float3 piece = OLD(turn(q, 0)) ; (void)o; (void)piece; m = step(1 - w, 0.5); const float3 col = m > 0.5 ? NEW(q) : OLD(turn(q + to * 0.2 * g, (h - 0.5) * 1.2 * g)) * (1 - g); return float4(mix(col, float3(1), 0.75 * hump * smoothstep(0.03, 0.005, c)), 1); }
    else { const float2 g = float2(q.x * 7 + 0.5 * fmod(floor(q.y * 7), 2.0), q.y * 7), i = floor(g), f = g - i; const bool up = f.y > abs(f.x - 0.5) * 2; id = i * 2 + (up ? 0.0 : f.x < 0.5 ? 1.0 : 3.0); m = step(hash(id) * 0.55 + across * 0.45, x * 1.02); }
    return float4(mix(OLD(q), NEW(q), m), 1);
}
TX(txInk)
    // v: 0 ink, 1 burning paper, 2 smoke, 3 brush strokes. a colours the edge.
    const int kind = int(v + 0.5); float n = clouds(q * (kind == 2 ? 2.6 : 4.2) + (kind == 2 ? float2(0, -x * 1.2) : float2(0))), line;
    if (kind == 3) { const float2 c = turn(q, -aim); const float i = floor(c.y * 7), w = saturate(x * 1.9 - 0.9 * hash(i + 1)); line = w * 1.35 - 0.12 - (c.x / dot(abs(dir), asp) + 0.5) * 1.05 + 0.09 * (noise(float2(c.x * 5, c.y * 70)) - 0.5); return float4(mix(OLD(q), NEW(q), smoothstep(-0.012, 0.012, line)), 1); }
    line = x * 1.5 - 0.22 - n * 0.75 - 0.42 * (kind == 1 ? saturate(dot(q, dir) + 0.5) * 0.8 : length(q)); const float m = smoothstep(kind == 2 ? -0.22 : -0.012, kind == 2 ? 0.22 : 0.012, line); float3 c = mix(OLD(q), NEW(q), m);
    if (kind == 1) { c = mix(c, c * float3(0.25, 0.12, 0.06), smoothstep(0.10, 0.0, -line) * (1 - m)); c += a.rgb * (1.4 * smoothstep(0.035, 0.0, abs(line)) + 0.4 * smoothstep(0.10, 0.0, abs(line))) * (0.6 + 0.8 * noise(q * 30 + x * 9)); }
    else if (kind == 2) c = mix(c, a.rgb * (0.6 + 0.6 * n), 0.85 * smoothstep(0.30, 0.0, abs(line)));
    else c = mix(c, a.rgb, a.a * smoothstep(0.03, 0.0, abs(line)));
    return float4(c, 1);
}
TX(txSplit)
    // The old clip is cut along a line and slides apart.
    const float2 c = turn(q, -aim); const float w = smoothstep(0.18, 1.0, x), g = w * w * length(asp), side = c.y > 0 ? 1 : -1, line = smoothstep(0.0, 0.18, x); const bool gone = abs(c.y) < g; const float glow = smoothstep(0.006, 0.001, abs(abs(c.y) - g)) * step(c.x / asp.x + 0.6, line * 1.3) * (1 - w);
    return float4((gone ? NEW(q / (1.18 - 0.18 * e)) * (0.55 + 0.45 * w) : OLD(turn(float2(c.x + side * g * 0.12 * k, c.y - side * g), aim))) + glow * b.rgb, 1);
}
TX(txWave)
    // A wavy edge washes the new clip in.
    const float2 c = turn(q, -aim); const float wide = dot(abs(dir), asp), y = c.x / wide + 0.5 - e * 1.5 + 0.25 + (0.08 * sin(c.y * 11 + x * 9) + 0.04 * sin(c.y * 23 - x * 13)) * k * 1.4; float3 col = y > 0 ? OLD(q + dir * 0.10 * exp(-y * 9)) : NEW(q - dir * 0.10 * exp(y * 9));
    return float4(col + b.rgb * b.a * smoothstep(0.03, 0.0, abs(y)), 1);
}
TX(txSpiral)
    const float2 c = q - mid; const float r = length(c) / length(asp) * 2, w = fract(atan2(c.y, c.x) / TAU + r * 2.2); return float4(mix(OLD(q), NEW(q), smoothstep(-0.012, 0.012, x * 2.1 - r * 0.62 - w * 0.95)), 1);
}

// Blur, bending and digital.
TX(txMelt)
    // The two pictures push each other around by their own brightness.
    const float lo = lum(OLD(q)), ln = lum(NEW(q)); const float2 w = dir * 0.7 * k; return float4(mix(OLD(q + w * e * (ln - 0.2)), NEW(q - w * (1 - e) * (lo - 0.2)), smoothstep(0.25, 0.75, x)), 1);
}
TX(txLiquid)
    const float2 g = q * 2.4, w = (float2(clouds(g + x * 1.5), clouds(g + 5.2 - x)) - 0.5) * 1.1 * k * hump; return float4(mix(OLD(q + w), NEW(q - w), smoothstep(0.3, 0.7, x + 0.35 * (clouds(g * 1.3 + 9) - 0.5))), 1);
}
TX(txRipple)
    const float2 c = q - mid; const float r = length(c), far = x * 1.35, w = (r - far) * 9, ring = sin(w * 5) * exp(-w * w * 0.5); const float2 o = c / max(r, 0.001) * ring * 0.09 * k; return float4(mix(OLD(q + o), NEW(q + o), smoothstep(0.06, -0.06, r - far)) + ring * 0.12 * k, 1);
}
TX(txStretch)
    // The old clip is pulled into threads and the new one springs back from them.
    const float w = x < 0.5 ? pow(2 * x, 3) : pow(2 - 2 * x, 3); const float2 c = turn(q, -aim); const float2 pic = turn(float2(c.x * mix(1.0, 0.02, w * min(k * 1.43, 1.0)), c.y), aim); return float4(x < 0.5 ? OLD(pic) : NEW(pic), 1);
}
TX(txGlass)
    // Ribbed glass slides across, bending both clips.
    const float2 c = turn(q, -aim); const float f = fract(c.x * 17) - 0.5, wide = dot(abs(dir), asp), pass = smoothstep(0.42, 0.0, abs(c.x / wide + 0.5 - (x * 1.8 - 0.4))); const float2 pic = q + dir * f * 0.24 * k * pass * 1.4; const float m = smoothstep(0.1, -0.1, c.x / wide + 0.5 - (x * 1.8 - 0.4) + f * 0.12);
    return float4(mix(OLD(pic), NEW(pic), m) * (1 + 0.35 * f * pass) + 0.16 * pass * smoothstep(0.42, 0.5, abs(f)), 1);
}
TX(txKaleido)
    const float g = hump * hump, wedge = TAU / 8, w0 = atan2(q.y, q.x) + x * 3, w = abs(fract(w0 / wedge + 0.5) - 0.5) * wedge; const float2 c = mix(q, length(q) * float2(cos(w + x), sin(w + x)) * 1.2, smoothstep(0.0, 0.5, g)); return float4(mix(OLD(c), NEW(c), smoothstep(0.42, 0.58, x)) * (1 + 0.25 * g), 1);
}
TX(txBulge)
    const float2 c = q - mid; const float g = x < 0.5 ? pow(2 * x, 3) : pow(2 - 2 * x, 3), r = length(c); const float2 pic = mid + c * (x < 0.5 ? 1 - 0.98 * k * 1.35 * g * exp(-r * r * 3.5) : 1 + 2.6 * k * g * exp(-r * r * 3)); return float4(x < 0.5 ? OLD(pic) : NEW(pic), 1);
}
TX(txGlitch)
    const float n = floor(x * 16), h = hash(float2(floor(u.y * (6 + 14 * hash(n))), n)), hx = hash(float2(floor(u.x * 5), n + floor(u.y * 9))); const float o = (h - 0.5) * 0.55 * k * hump * step(0.3, h), w = 0.05 * k * hump; const bool in = x + (hx - 0.5) * 0.8 * hump > 0.5; const float2 c = q + float2(o, 0);
    const float3 col = in ? float3(NEW(c + float2(w, 0)).r, NEW(c).g, NEW(c - float2(w, 0)).b) : float3(OLD(c + float2(w, 0)).r, OLD(c).g, OLD(c - float2(w, 0)).b); return float4(col + 0.25 * hump * k * step(0.94, hash(float2(floor(u.y * 90), n))), 1);
}
TX(txMosh)
    // Blocks of the new clip arrive carrying the old clip's colours along.
    const float2 g = q * 11, i = floor(g); const float h = hash(i + 2), w = saturate(x * 1.8 - 0.8 * h); const float2 move = (hash2(i + 7) - 0.5) * 0.5 * k * w; const float3 smear = OLD(q + move + (noise(q * 7) - 0.5) * 0.12 * w); return float4(mix(smear, NEW(q), smoothstep(0.55, 0.95, w)) * (w > 0.0 && w < 0.95 ? 1.03 : 1.0), 1);
}
TX(txTapeRoll)
    const float g = x * x * (3 - 2 * x), y = u.y + g * 3, row = floor(y), f = fract(y) * 1.06; const float n = (hash(floor(u * float2(120, 220)) + floor(x * 40)) - 0.5) * 0.35 * hump, o = 0.05 * k * hump * sin(u.y * 26 + x * 30); if (f > 1) return float4(float3(0.05 + 0.5 * step(0.75, hash(floor(u * float2(90, 300)) + floor(x * 40)))), 1);
    const float2 c = (float2(u.x + o, f) - 0.5) * asp; return float4((row + f > 1.5 + step(3.0, y) * -9 ? NEW(c) : OLD(c)) + n, 1);
}
TX(txStatic)
    const float n = hash(floor(d.coord() / max(p.z / 300, 1.0)) + floor(x * 40) * 1.7), g = pow(hump, 1.5) * min(k * 1.43, 1.0), bar = step(0.8, noise(float2(u.y * 20, floor(x * 30)))); const float2 c = q + float2(bar * 0.12 * g, 0); return float4(mix(x < 0.5 ? OLD(c) : NEW(c), float3(n), g * 0.95), 1);
}
TX(txColours)
    // Red, green and blue arrive one after another.
    const float3 w = saturate(float3(x * 2.2, x * 2.2 - 0.6, x * 2.2 - 1.2)), g = w * w * (3 - 2 * w); const float far = dot(abs(dir), asp) * k * 0.7; const float3 r = float3(OLD(q + dir * far * g.r).r, OLD(q + dir * far * g.g).g, OLD(q + dir * far * g.b).b), n = float3(NEW(q - dir * far * (1 - g.r)).r, NEW(q - dir * far * (1 - g.g)).g, NEW(q - dir * far * (1 - g.b)).b); return float4(mix(r, n, g), 1);
}
TX(txScan)
    const float w = (dot(q, dir) / dot(abs(dir), asp) + 0.5) * -1 + 1.0, line = x * 1.1 - 0.05 - w; const float2 g = abs(fract(q * 13) - 0.5); const float net = smoothstep(0.46, 0.49, max(g.x, g.y)) * smoothstep(0.32, 0.0, abs(line)); return float4((line > 0 ? NEW(q) : OLD(q)) * (1 - 0.4 * smoothstep(0.25, 0.0, abs(line))) + a.rgb * (0.006 / (abs(line) + 0.004) * step(0.001, hump) * min(hump * 4, 1.0) + net * 0.8 + 0.3 * exp(-abs(line) * 14)) * k * 1.4, 1);
}

// Light.
TX(txLuma)
    // v 0: bright parts change first, 1: dark parts first. A long, film-like dissolve.
    const float l = lum(v < 0.5 ? OLD(q) : 1 - OLD(q)); const float m = smoothstep(0.0, 0.35 + 0.3 * k, x * (1.35 + 0.3 * k) - (1 - l)); return float4(mix(OLD(q), NEW(q), m), 1);
}
TX(txBurn)
    // Exposure runs away until the frame is white, and comes back on the new clip.
    const float w = pow(hump, 2.2); const float3 c = x < 0.5 ? OLD(q) : NEW(q), g = x < 0.5 ? soft(s, box, asp, q, 0.07 * hump) : soft(z, box, asp, q, 0.07 * hump); return float4(saturate(screened(c * (1 + 5 * w * k), g * w * 1.6 * k) + a.rgb * pow(hump, 7) * k * 1.5), 1);
}
TX(txLightSweep)
    // A wide band of light crosses and leaves the new clip behind it. a and b are its colours.
    const float w = dot(q, normalize(dir + float2(0.0, 0.25))) / dot(abs(dir), asp) + 0.5, line = (1 - w) - (x * 1.7 - 0.35), n = clouds(q * 2.2 + x) - 0.5; const float g = exp(-sq(line * 3.4 + n * 0.7)); const float3 c = mix(OLD(q), NEW(q), smoothstep(0.12, -0.12, line)); return float4(screened(c * (1 + 0.6 * g), (mix(a.rgb, b.rgb, saturate(0.5 + line * 2)) * g * 1.25 + sq(g) * g * 0.7) * k * 1.43), 1);
}
TX(txStrobe)
    const float n = floor(x * 9), old = x < 0.12 ? 1 : x > 0.88 ? 0 : step(0.5, hash(n + 4) * 0.5 + 0.5 * step(fmod(n, 2.0), 0.5)), f = fract(x * 9); return float4(screened(old > 0.5 ? OLD(q / (1 + 0.10 * f * k)) : NEW(q / (1 + 0.10 * f * k)), a.rgb * exp(-f * 5) * k * step(0.12, x) * step(x, 0.92)), 1);
}
TX(txShadow)
    // Something dark passes right in front of the lens.
    const float w = dot(q, dir) / dot(abs(dir), asp) + 0.5, line = (1 - w) - (x * 2.6 - 0.8) + 0.08 * sin(q.y * 4 + 1); const float m = smoothstep(0.52, 0.22, abs(line)); return float4(mix(line > 0 ? OLD(q) : NEW(q), a.rgb * 0.05, m), 1);
}
TX(txBokehBurst)
    // Out-of-focus lights swell and hide the cut.
    float3 add = 0; const float g = pow(hump, 1.4); for (int n = 0; n < 16; n++) { const float2 h = hash2(float2(n, 4)), o = (h - 0.5) * asp * 1.1 + 0.05 * float2(sin(n + x * 3), cos(n * 2 + x * 2)); const float r = (0.07 + 0.17 * hash(n * 3.1)) * (0.3 + 0.9 * g), l = length(q - o); add += mix(mix(a.rgb, b.rgb, h.x), float3(1), 0.25) * (0.55 * smoothstep(r, r * 0.9, l) + 0.4 * smoothstep(0.010, 0.0, abs(l - r))) * smoothstep(0.0, 0.35, g - 0.4 * h.y); }
    const float3 c = x < 0.5 ? soft(s, box, asp, q, 0.09 * g + 0.0001) : soft(z, box, asp, q, 0.09 * g + 0.0001); return float4(screened(c, add * k * 1.1 + 0.5 * sq(g) * k), 1);
}
