//
//  CraftKernels.metal
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Core Image kernels for Lumicraft: tone and colour (Tune, Looks), grain and glows, the
//  effect library, beauty (skin, teeth, eyes, face shape) and canvas helpers.
//
//  Conventions
//  • Samples are premultiplied; colour math unpremultiplies first.
//  • Grading runs on sRGB-encoded values (perceptual), then decodes back to linear.
//  • Kernels that sample neighbours or use `dest` clip themselves to `rect` (x, y, w, h):
//    Core Image renders whole tiles and would otherwise draw past the image.
//

#include <metal_stdlib>
#include <CoreImage/CoreImage.h>
using namespace metal;

namespace craft {

constant float3 kLuma = float3(0.2126, 0.7152, 0.0722);
inline float luma(float3 c) { return dot(c, kLuma); }

inline float3 toSRGB(float3 c) {
    float3 a = abs(c);
    return sign(c) * select(1.055 * pow(a, float3(1.0 / 2.4)) - 0.055, a * 12.92, a <= 0.0031308);
}
inline float3 toLinear(float3 c) {
    float3 a = abs(c);
    return sign(c) * select(pow((a + 0.055) / 1.055, float3(2.4)), a / 12.92, a <= 0.04045);
}
inline float3 unpremul(float4 s) { return s.rgb / max(s.a, 1e-5); }
inline float4 premul(float3 c, float a) { return float4(c * a, a); }

inline bool outside(float2 p, float4 r) {
    return p.x < r.x || p.y < r.y || p.x >= r.x + r.z || p.y >= r.y + r.w;
}

inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}
inline float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return fract(p);
}
inline float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash12(i), hash12(i + float2(1, 0)), u.x),
               mix(hash12(i + float2(0, 1)), hash12(i + float2(1, 1)), u.x), u.y);
}

inline float3 rgb2hsv(float3 c) {
    float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
    float4 p = mix(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
    float4 q = mix(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r));
    float d = q.x - min(q.w, q.y);
    return float3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}
inline float3 hsv2rgb(float3 c) {
    float3 p = abs(fract(c.xxx + float3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
    return c.z * mix(float3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}
inline float3 rainbow(float t) { return 0.5 + 0.5 * cos(6.28318 * (t + float3(0.0, 0.33, 0.67))); }

inline float softLight(float b, float l) {
    float d = b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(max(b, 0.0));
    return l <= 0.5 ? b - (1.0 - 2.0 * l) * b * (1.0 - b) : b + (2.0 * l - 1.0) * (d - b);
}
inline float3 softLight(float3 b, float3 l) {
    return float3(softLight(b.r, l.r), softLight(b.g, l.g), softLight(b.b, l.b));
}

/// White balance gains: temperature (warm +) and tint (magenta +), luminance preserved.
inline float3 whiteBalance(float temperature, float tint) {
    float3 g = float3(1.0 + 0.10 * temperature + 0.04 * tint,
                      1.0 - 0.08 * tint,
                      1.0 - 0.13 * temperature + 0.04 * tint);
    return g / luma(g);
}

/// Saturation that adds most where colour is still muted.
inline float3 vibrance(float3 c, float v) {
    float l = luma(c);
    float s = clamp(max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)), 0.0, 1.0);
    float k = v > 0.0 ? v * (1.0 - s) : v * 0.7;
    return mix(float3(l), c, 1.0 + k);
}

/// Face reshaping for up to two faces. face (cx, cy, rx, ry), eyes (lx, ly, rx, ry),
/// extra (eye radius, nose x, nose y, nose radius), amt (slim, eyes, nose, roll angle).
inline float2 warpFace(float2 p, float4 face, float4 eyes, float4 extra, float4 amt) {
    if (face.z <= 0.0) return p;
    float ca = cos(amt.w), sa = sin(amt.w);
    // Slim: sample farther from the face axis → the lower face narrows.
    if (amt.x != 0.0) {
        float2 d = p - face.xy;
        float2 local = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y) / face.zw;
        float wy = smoothstep(0.3, -0.25, local.y) * (1.0 - smoothstep(-0.85, -1.15, local.y) * 0.5);
        float fall = 1.0 - smoothstep(0.7, 1.3, length(local));
        float k = 1.0 + amt.x * 0.11 * wy * fall;
        local.x *= k;
        float2 lp = local * face.zw;
        p = face.xy + float2(ca * lp.x - sa * lp.y, sa * lp.x + ca * lp.y);
    }
    // Eyes: magnify around each eye centre.
    if (amt.y != 0.0) {
        for (int i = 0; i < 2; i++) {
            float2 e = i == 0 ? eyes.xy : eyes.zw;
            float r = extra.x * 2.2;
            float de = distance(p, e) / r;
            if (de < 1.0) {
                float k = amt.y * 0.22 * pow(1.0 - de * de, 2.0);
                p = e + (p - e) * (1.0 - k);
            }
        }
    }
    // Nose: narrow along the face's horizontal axis.
    if (amt.z != 0.0) {
        float2 n = extra.yz;
        float2 d = p - n;
        float2 local = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y);
        float dn = length(local / float2(extra.w, extra.w * 1.3));
        if (dn < 1.0) {
            local.x *= 1.0 + amt.z * 0.2 * pow(1.0 - dn * dn, 2.0);
            p = n + float2(ca * local.x - sa * local.y, sa * local.x + ca * local.y);
        }
    }
    return p;
}

} // namespace craft

extern "C" {
namespace coreimage {

// MARK: - Tune

/// Basic photo controls in one pass. p0 (exposure EV, brightness, contrast, saturation),
/// p1 (highlights, shadows, black point, fade), p2 (vibrance, temperature, tint, colour density),
/// vig.x vignette; hue/sat/lum: 8 bands each (red, orange, yellow, green, aqua, blue, purple, magenta).
[[stitchable]] float4 craftTune(sample_t s, float4 p0, float4 p1, float4 p2, float4 vig, float4 rect,
                                float4 hue0, float4 hue1, float4 sat0, float4 sat1, float4 lum0, float4 lum1,
                                destination dest) {
    float a = s.a;
    float3 lin = craft::unpremul(s);
    // More light bends towards white instead of running into it, so skies keep their colour.
    lin = p0.x > 0.0 ? 1.0 - pow(1.0 - clamp(lin, 0.0, 1.0), float3(exp2(p0.x))) : lin * exp2(p0.x);
    lin *= craft::whiteBalance(p2.y, p2.z);
    float3 c = craft::toSRGB(lin);

    // Brightness: midtone gamma.
    c = sign(c) * pow(abs(c), float3(exp2(-p0.y * 0.55)));
    // Contrast around mid grey.
    c = (c - 0.5) * (1.0 + 0.5 * p0.z) + 0.5;

    // Highlights and shadows: luminance curves applied as a ratio, so colour is kept.
    if (p1.x != 0.0 || p1.y != 0.0) {
        float L = clamp(craft::luma(c), 0.0, 1.0);
        float wh = smoothstep(0.3, 0.95, L), ws = 1.0 - smoothstep(0.05, 0.7, L);
        float nL = L;
        if (p1.x > 0.0) nL = mix(nL, 1.0 - pow(1.0 - nL, 1.0 + 0.7 * p1.x), wh);
        else if (p1.x < 0.0) nL = mix(nL, 1.0 - pow(1.0 - nL, 1.0 / (1.0 - 0.75 * p1.x)), wh);
        if (p1.y > 0.0) nL = mix(nL, pow(nL, 1.0 / (1.0 + 0.65 * p1.y)), ws);
        else if (p1.y < 0.0) nL = mix(nL, pow(nL, 1.0 - 0.8 * p1.y), ws);
        float k = min(nL / max(L, 1e-4), 3.0);
        c = c * k + (nL - L * k);
    }

    // Black point: + crushes, − lifts.
    float bp = p1.z;
    c = bp >= 0.0 ? (c - 0.09 * bp) / (1.0 - 0.09 * bp) : c * (1.0 + 0.10 * bp) - 0.10 * bp;

    // Fade: lifted, flattened blacks.
    float f = 1.0 - pow(1.0 - clamp(p1.w, 0.0, 1.0), 3.0);
    c = mix(c, c * 0.80 + 0.13, f);
    c = mix(c, float3(craft::luma(c)), 0.12 * f);

    // Saturation, vibrance, colour density.
    float Lc = craft::luma(c);
    c = mix(float3(Lc), c, 1.0 + p0.w);
    c = craft::vibrance(c, p2.x);
    if (p2.w > 0.0) {
        float sN = clamp(max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)), 0.0, 1.0);
        float l = craft::luma(c);
        c = mix(c, (c - l) * 1.3 + l - 0.12 * sN, p2.w);
    }

    // HSL: interpolate the two nearest bands.
    float H[8] = { hue0.x, hue0.y, hue0.z, hue0.w, hue1.x, hue1.y, hue1.z, hue1.w };
    float S[8] = { sat0.x, sat0.y, sat0.z, sat0.w, sat1.x, sat1.y, sat1.z, sat1.w };
    float V[8] = { lum0.x, lum0.y, lum0.z, lum0.w, lum1.x, lum1.y, lum1.z, lum1.w };
    float any = 0.0;
    for (int i = 0; i < 8; i++) any += abs(H[i]) + abs(S[i]) + abs(V[i]);
    if (any > 0.0) {
        const float C[9] = { 0.0, 0.0833, 0.1667, 0.3333, 0.5, 0.625, 0.75, 0.875, 1.0 };
        float3 hsv = craft::rgb2hsv(clamp(c, 0.0, 1.0));
        int i0 = 7;
        for (int i = 0; i < 8; i++) { if (hsv.x >= C[i] && hsv.x < C[i + 1]) { i0 = i; } }
        int i1 = (i0 + 1) % 8;
        float t = (hsv.x - C[i0]) / (C[i0 + 1] - C[i0]);
        float dh = mix(H[i0], H[i1], t) * (30.0 / 360.0);
        float ds = mix(S[i0], S[i1], t);
        float dv = mix(V[i0], V[i1], t);
        float3 h2 = float3(fract(hsv.x + dh + 1.0), clamp(hsv.y * (1.0 + ds), 0.0, 1.0), hsv.z);
        float3 rgb = craft::hsv2rgb(h2);
        rgb += dv * 0.3 * hsv.y;
        c = mix(c, rgb, smoothstep(0.0, 0.08, hsv.y));
    }

    // Vignette: + darkens, − lightens the edges.
    if (vig.x != 0.0) {
        float2 uv = (dest.coord() - rect.xy) / rect.zw * 2.0 - 1.0;
        float v = smoothstep(0.35, 1.25, length(uv) * 0.9);
        c = vig.x > 0.0 ? c * (1.0 - vig.x * 0.75 * v) : mix(c, float3(1.0), -vig.x * 0.6 * v);
    }
    return craft::premul(craft::toLinear(c), a);
}

/// Film grain: soft value noise plus a fine hash, strongest in the midtones.
[[stitchable]] float4 craftGrain(sample_t s, float amount, float size, float seed, float chroma,
                                 destination dest) {
    float3 c = craft::toSRGB(craft::unpremul(s));
    float2 p = dest.coord() / max(size, 0.5);
    float n = (craft::vnoise(p + seed) + 0.5 * craft::vnoise(p * 2.13 - seed * 1.7)
               + 0.35 * craft::hash12(floor(dest.coord()) + seed)) / 1.85 - 0.5;
    float3 nc = float3(n);
    if (chroma > 0.0) {
        float3 cn = float3(craft::vnoise(p + seed + 3.1), craft::vnoise(p + seed + 7.7), craft::vnoise(p + seed + 11.3)) - 0.5;
        nc = mix(nc, cn, chroma);
    }
    float L = craft::luma(clamp(c, 0.0, 1.0));
    float w = 0.3 + 0.7 * 4.0 * L * (1.0 - L);
    c += nc * amount * 0.38 * w;
    return craft::premul(craft::toLinear(c), s.a);
}

// MARK: - Looks

/// A colour look. tone (exposure EV, contrast −0.5…0.5, black lift, white point),
/// color (saturation ×, vibrance, temperature, tint), shadow/highlight tints (rgb sRGB, amount),
/// mono (tint rgb, amount), extra (intensity, tint balance, hue shift, −).
[[stitchable]] float4 craftLook(sample_t s, float4 tone, float4 color, float4 shadowTint,
                                float4 highlightTint, float4 mono, float4 extra) {
    float3 orig = craft::unpremul(s);
    float3 lin = orig * exp2(tone.x);
    lin *= craft::whiteBalance(color.z, color.w);
    float3 c = craft::toSRGB(lin);

    if (extra.z != 0.0) {
        float3 hsv = craft::rgb2hsv(clamp(c, 0.0, 1.0));
        c = mix(c, craft::hsv2rgb(float3(fract(hsv.x + extra.z + 1.0), hsv.y, hsv.z)), smoothstep(0.0, 0.1, hsv.y));
    }

    float3 cc = clamp(c, 0.0, 1.0);
    c = c + tone.y * (c - 0.5) * 4.0 * cc * (1.0 - cc);

    float L = craft::luma(clamp(c, 0.0, 1.0));
    float ws = 1.0 - smoothstep(0.0, 0.55 + 0.2 * extra.y, L);
    float wh = smoothstep(0.45 + 0.2 * extra.y, 1.0, L);
    c += (shadowTint.rgb - craft::luma(shadowTint.rgb)) * shadowTint.a * ws;
    c += (highlightTint.rgb - craft::luma(highlightTint.rgb)) * highlightTint.a * wh;

    float Lc = craft::luma(c);
    c = mix(float3(Lc), c, color.x);
    c = craft::vibrance(c, color.y);

    if (mono.a > 0.0) {
        float3 tint = mono.rgb / max(craft::luma(mono.rgb), 1e-3);
        c = mix(c, craft::luma(c) * tint, mono.a);
    }
    c = tone.z + c * (tone.w - tone.z);

    float3 graded = craft::toLinear(c);
    return craft::premul(mix(orig, graded, extra.x), s.a);
}

// MARK: - Glows

/// Bright parts of the image (soft threshold on encoded luma), tinted, opaque black elsewhere.
[[stitchable]] float4 craftHighlights(sample_t s, float threshold, float knee, float4 tint) {
    float3 c = craft::unpremul(s);
    float L = craft::luma(craft::toSRGB(clamp(c, 0.0, 1.0)));
    float w = smoothstep(threshold - knee, threshold + knee, L);
    return float4(c * w * tint.rgb, 1.0);
}

/// base + glow · amount, with a soft shoulder above white.
[[stitchable]] float4 craftAddGlow(sample_t base, sample_t glow, float amount) {
    float3 c = craft::unpremul(base) + glow.rgb * amount;
    float3 over = max(c - 1.0, 0.0);
    c = c - over + over / (1.0 + over);
    return craft::premul(c, base.a);
}

/// Screen `layer` over `base` (encoded), with a black lift.
[[stitchable]] float4 craftScreenLift(sample_t base, sample_t layer, float amount, float lift) {
    float3 b = craft::toSRGB(clamp(craft::unpremul(base), 0.0, 1.0));
    float3 l = craft::toSRGB(clamp(layer.rgb, 0.0, 1.0)) * amount;
    float3 c = 1.0 - (1.0 - b) * (1.0 - l);
    c = c * (1.0 - lift) + lift;
    return craft::premul(craft::toLinear(c), base.a);
}

/// Mix `over` onto `base` by `amount` (both opaque in the extent).
[[stitchable]] float4 craftMix(sample_t base, sample_t over, float amount) {
    return mix(base, over, amount);
}

/// Edge-aware mix of `over` onto `base` through `mask` (red channel) · amount.
[[stitchable]] float4 craftMaskMix(sample_t base, sample_t over, sample_t mask, float amount) {
    return mix(base, over, clamp(mask.r * amount, 0.0, 1.0));
}

// MARK: - Effects

/// Glitch: torn horizontal bands, RGB split and corrupted blocks. p (amount, time, seed, m).
[[stitchable]] float4 craftGlitch(sampler src, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float amt = p.x, m = p.w;
    float t = floor(p.y * 12.0) + p.z * 17.0;
    float bandH = (6.0 + floor(craft::hash11(t) * 36.0)) * m;
    float row = floor((pos.y - rect.y) / bandH);
    float shift = 0.0;
    if (craft::hash12(float2(row, t)) < 0.06 + 0.3 * amt)
        shift = (craft::hash12(float2(row, t + 3.1)) - 0.5) * 120.0 * m * amt;
    float2 uv = pos + float2(shift, 0.0);
    float split = (3.0 + 12.0 * amt) * m * (0.5 + craft::hash11(t + 5.0));
    float4 cr = src.sample(src.transform(uv + float2(split, 0.0)));
    float4 cg = src.sample(src.transform(uv));
    float4 cb = src.sample(src.transform(uv - float2(split, 0.0)));
    float4 col = float4(cr.r, cg.g, cb.b, cg.a);
    float2 blk = floor((pos - rect.xy) / (float2(56.0, 22.0) * m));
    float rb = craft::hash12(blk + t * 1.37);
    if (rb < 0.035 * amt) col.rgb = col.a - col.rgb;
    else if (rb < 0.08 * amt) col.rgb = col.gbr;
    float4 orig = src.sample(src.transform(pos));
    return mix(orig, col, clamp(amt * 1.6, 0.0, 1.0));
}

/// VHS tape: line jitter, a rolling tracking band, smeared chroma, scanlines and noise.
[[stitchable]] float4 craftVHS(sampler src, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float amt = p.x, m = p.w, time = p.y + p.z * 3.7;
    float y = pos.y - rect.y;
    float line = floor(y / max(1.0, 2.0 * m));
    float jit = (craft::vnoise(float2(line * 0.05, time * 6.0)) - 0.5) * 6.0 * m * amt;
    float band = fract(time * 0.12 + 0.3);
    float d = abs((1.0 - y / rect.w) - band);
    float bw = smoothstep(0.05, 0.0, d) * amt;
    jit += bw * (craft::hash12(float2(line, floor(time * 30.0))) - 0.5) * 30.0 * m;
    float2 uv = pos + float2(jit, 0.0);

    float3 base = craft::unpremul(src.sample(src.transform(uv)));
    float3 chroma = 0.0;
    for (int i = 0; i < 5; i++) {
        chroma += craft::unpremul(src.sample(src.transform(uv + float2((float(i) - 1.0) * 3.0 * m + 4.0 * m * amt, 0.0))));
    }
    chroma /= 5.0;
    float3 col = craft::luma(base) + (chroma - craft::luma(chroma)) * 1.15;
    col = craft::toSRGB(max(col, 0.0)) * 0.9 + 0.06;
    col *= float3(1.02, 0.98, 1.0);
    float sl = 0.5 + 0.5 * sin(y / max(1.5 * m, 1.0) * 3.14159);
    col *= 1.0 - 0.16 * amt * sl;
    col += (craft::hash12(pos + floor(time * 30.0)) - 0.5) * 0.12 * amt;
    col += bw * craft::hash12(pos * 0.5 + time) * 0.45;
    float3 orig = craft::unpremul(src.sample(src.transform(pos)));
    return float4(mix(orig, craft::toLinear(col), amt), 1.0);
}

/// Light leak: two drifting warm blobs and a soft streak, screened over the photo.
[[stitchable]] float4 craftLightLeak(sample_t s, float4 p, float4 rect, float4 col1, float4 col2,
                                     destination dest) {
    float2 uv = (dest.coord() - rect.xy) / rect.zw;
    float aspect = rect.z / rect.w;
    float t = p.y * 0.25 + p.z;
    float2 c1 = float2(0.02 + 0.25 * craft::vnoise(float2(t, 1.0)), 0.15 + 0.7 * craft::vnoise(float2(t * 0.7, 4.0)));
    float2 c2 = float2(0.98 - 0.25 * craft::vnoise(float2(t * 0.8, 7.0)), 0.2 + 0.6 * craft::vnoise(float2(t * 0.6, 9.0)));
    float2 k = float2(sqrt(aspect), 1.0 / sqrt(aspect));
    float d1 = length((uv - c1) * k), d2 = length((uv - c2) * k);
    float g1 = exp(-d1 * d1 / 0.16), g2 = exp(-d2 * d2 / 0.09);
    float streak = exp(-pow((uv.x - (0.18 + 0.08 * sin(t * 2.0))) * 5.0, 2.0)) * 0.55;
    float3 leak = col1.rgb * (g1 + streak) + col2.rgb * g2;
    float3 b = clamp(craft::unpremul(s), 0.0, 1.0);
    float3 c = 1.0 - (1.0 - b) * (1.0 - clamp(leak * p.x, 0.0, 1.0));
    return craft::premul(c, s.a);
}

/// Prism: radial colour separation toward the edges plus a rainbow sheen in the highlights.
[[stitchable]] float4 craftPrism(sampler src, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float amt = p.x, m = p.w;
    float2 center = rect.xy + rect.zw * 0.5;
    float2 d = pos - center;
    float r = length(d) / (0.5 * length(rect.zw));
    float2 dir = d / max(length(d), 1e-3);
    float off = amt * 16.0 * m * r * r;
    float4 cr = src.sample(src.transform(pos + dir * off));
    float4 cg = src.sample(src.transform(pos));
    float4 cb = src.sample(src.transform(pos - dir * off));
    float3 col = float3(cr.r, cg.g, cb.b) / max(cg.a, 1e-5);
    float2 uv = (pos - rect.xy) / rect.zw;
    float3 rb = craft::rainbow(uv.x * 0.9 + uv.y * 1.3 + p.y * 0.1 + p.z);
    float Ls = craft::luma(craft::toSRGB(clamp(col, 0.0, 1.0)));
    col += rb * amt * 0.45 * smoothstep(0.45, 1.0, Ls) * (0.3 + 0.7 * r);
    return craft::premul(col, cg.a);
}

/// Sparkle seeds: tiny dots on sparse, twinkling highlight points. p (threshold, density, time, cell).
[[stitchable]] float4 craftSparkleSeeds(sample_t s, sample_t local, float4 p, float4 tint, float m, destination dest) {
    float3 c = craft::unpremul(s);
    float L = craft::luma(craft::toSRGB(clamp(c, 0.0, 1.0)));
    float Ll = craft::luma(craft::toSRGB(clamp(craft::unpremul(local), 0.0, 1.0)));
    float peak = 0.2 + 0.8 * smoothstep(0.01, 0.07, L - Ll);
    float2 cell = floor(dest.coord() / p.w);
    float2 target = (cell + 0.2 + 0.6 * float2(craft::hash12(cell + 7.1), craft::hash12(cell + 3.3))) * p.w;
    float pick = craft::hash12(cell + 1.9) < p.y ? 1.0 : 0.0;
    float dot = smoothstep(1.1 * m, 0.4 * m, distance(dest.coord(), target));
    float tw = 0.55 + 0.45 * sin(p.z * 5.0 + craft::hash12(cell + 9.0) * 6.283);
    float w = smoothstep(p.x, p.x + 0.12, L) * peak * pick * dot * tw;
    float3 col = tint.a > 0.5 ? craft::rainbow(craft::hash12(cell + 4.4)) : mix(float3(1.0), tint.rgb, 0.85);
    return float4(col * w, 1.0);
}

/// Old film: sepia, flicker, scratches, dust, grain and a vignette.
[[stitchable]] float4 craftOldFilm(sample_t s, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    float amt = p.x, m = p.w;
    float fr = floor(p.y * 18.0) + p.z * 13.0;
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float L = craft::luma(c);
    float3 col = mix(c, L * float3(1.07, 0.97, 0.80) + 0.03, 0.8);
    col *= 1.0 + (craft::hash11(fr) - 0.5) * 0.09;
    for (int k = 0; k < 3; k++) {
        float fk = float(k);
        if (craft::hash11(fr * 1.3 + fk * 13.0) < 0.55) {
            float x = rect.x + craft::hash11(fr * 3.1 + fk) * rect.z;
            float w = (0.6 + craft::hash11(fr + fk * 7.0)) * m;
            float seg = craft::hash11(floor(pos.y / (40.0 * m)) + fr + fk) > 0.35 ? 1.0 : 0.15;
            col += 0.22 * exp(-pow((pos.x - x) / w, 2.0)) * seg;
        }
    }
    float2 cell = floor(pos / (46.0 * m));
    if (craft::hash12(cell + fr) < 0.02) {
        float2 ctr = (cell + 0.5) * 46.0 * m;
        float r = (1.0 + 3.0 * craft::hash12(cell + fr + 2.0)) * m;
        float dd = smoothstep(r, r * 0.4, distance(pos, ctr));
        col = mix(col, craft::hash12(cell) > 0.5 ? float3(0.05) : float3(0.95), dd * 0.8);
    }
    col += (craft::hash12(pos + fr) - 0.5) * 0.1;
    float2 uv = (pos - rect.xy) / rect.zw * 2.0 - 1.0;
    col *= 1.0 - 0.45 * smoothstep(0.55, 1.35, length(uv));
    return craft::premul(craft::toLinear(mix(c, col, amt)), s.a);
}

/// Halftone print. p (amount, cell size, mode 0 mono / 1 colour, −).
[[stitchable]] float4 craftHalftone(sampler src, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float size = p.y;
    float3 orig = craft::unpremul(src.sample(src.transform(pos)));
    float3 paper = float3(0.96, 0.94, 0.88);
    float3 outc;
    if (p.z < 0.5) {
        float ang = 0.785398;
        float2x2 R = float2x2(cos(ang), -sin(ang), sin(ang), cos(ang));
        float2 q = R * pos;
        float2 cellC = (floor(q / size) + 0.5) * size;
        float2 back = transpose(R) * cellC;
        float3 cs = craft::unpremul(src.sample(src.transform(back)));
        float L = craft::luma(craft::toSRGB(clamp(cs, 0.0, 1.0)));
        float r = size * 0.62 * sqrt(1.0 - L);
        float ink = smoothstep(r + 0.75, r - 0.75, distance(q, cellC));
        outc = craft::toLinear(mix(paper, float3(0.09, 0.09, 0.11), ink));
    } else {
        float3 ink = float3(0.0);
        const float angles[3] = { 0.2618, 1.309, 0.0 };
        for (int ch = 0; ch < 3; ch++) {
            float ang = angles[ch];
            float2x2 R = float2x2(cos(ang), -sin(ang), sin(ang), cos(ang));
            float2 q = R * pos;
            float2 cellC = (floor(q / size) + 0.5) * size;
            float2 back = transpose(R) * cellC;
            float3 cs = craft::toSRGB(clamp(craft::unpremul(src.sample(src.transform(back))), 0.0, 1.0));
            float v = 1.0 - cs[ch];
            float r = size * 0.62 * sqrt(v);
            ink[ch] = smoothstep(r + 0.75, r - 0.75, distance(q, cellC));
        }
        outc = craft::toLinear(paper * (1.0 - ink * 0.92));
    }
    return float4(mix(orig, outc, p.x), 1.0);
}

/// Duotone: luminance mapped from `dark` to `light` (sRGB colours).
[[stitchable]] float4 craftDuotone(sample_t s, float4 dark, float4 light, float amount) {
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float L = smoothstep(0.02, 0.98, craft::luma(c));
    float3 d = mix(dark.rgb, light.rgb, L);
    return craft::premul(craft::toLinear(mix(c, d, amount)), s.a);
}

/// Gradient map through a five-stop thermal palette.
[[stitchable]] float4 craftThermal(sample_t s, float amount) {
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float L = craft::luma(c);
    float3 s0 = float3(0.02, 0.0, 0.12), s1 = float3(0.38, 0.0, 0.62), s2 = float3(0.92, 0.12, 0.25),
           s3 = float3(1.0, 0.66, 0.0), s4 = float3(1.0, 1.0, 0.85);
    float3 g = L < 0.25 ? mix(s0, s1, L / 0.25)
             : L < 0.5 ? mix(s1, s2, (L - 0.25) / 0.25)
             : L < 0.75 ? mix(s2, s3, (L - 0.5) / 0.25)
             : mix(s3, s4, (L - 0.75) / 0.25);
    return craft::premul(craft::toLinear(mix(c, g, amount)), s.a);
}

/// Iridescent foil: a shifting rainbow soft-lit over the photo.
[[stitchable]] float4 craftHolo(sample_t s, float4 p, float4 rect, destination dest) {
    float2 uv = (dest.coord() - rect.xy) / rect.zw;
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float L = craft::luma(c);
    float3 rb = craft::rainbow(uv.x * 0.8 + uv.y * 1.2 + L * 0.9 + p.y * 0.15 + p.z);
    float3 sl = craft::softLight(c, mix(float3(0.5), rb, 0.6));
    sl += smoothstep(0.6, 1.0, L) * rb * 0.12;
    return craft::premul(craft::toLinear(mix(c, sl, p.x * 0.85)), s.a);
}

/// Mirror and kaleidoscope. mode: 0 left→right, 1 right→left, 2 top→bottom, 3 quad, 4 kaleidoscope.
/// Outside `rect` it points far off the (finite) input, which samples as transparent.
[[stitchable]] float2 craftMirror(float4 rect, float mode, float twist, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float2(-1.0e7);
    float2 uv = (pos - rect.xy) / rect.zw;
    if (mode < 0.5) { if (uv.x > 0.5) uv.x = 1.0 - uv.x; }
    else if (mode < 1.5) { if (uv.x < 0.5) uv.x = 1.0 - uv.x; }
    else if (mode < 2.5) { if (uv.y < 0.5) uv.y = 1.0 - uv.y; }
    else if (mode < 3.5) { if (uv.x > 0.5) uv.x = 1.0 - uv.x; if (uv.y < 0.5) uv.y = 1.0 - uv.y; }
    else {
        float aspect = rect.z / rect.w;
        float2 d = (uv - 0.5) * float2(aspect, 1.0);
        float r = length(d) * 0.85;
        float seg = 6.28318 / 6.0;
        float a = fmod(atan2(d.y, d.x) + twist * 3.14159 + 62.8318, seg);
        if (a > seg * 0.5) a = seg - a;
        a += 1.5708 - seg * 0.25;                       // wedge points up, toward the subject
        d = float2(cos(a), sin(a)) * r;
        uv = abs(d / float2(aspect, 1.0) + float2(0.5, 0.42));
        uv = 1.0 - abs(fmod(uv, 2.0) - 1.0);            // mirror-repeat into 0…1
    }
    return rect.xy + uv * rect.zw;
}

/// CRT monitor: barrel curve, RGB aperture mask, scanlines and flicker.
[[stitchable]] float4 craftCRT(sampler src, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float amt = p.x, m = p.w;
    float2 uv = (pos - rect.xy) / rect.zw * 2.0 - 1.0;
    float2 bent = uv * (1.0 + 0.09 * amt * dot(uv, uv));
    if (abs(bent.x) > 1.0 || abs(bent.y) > 1.0) return float4(0.0, 0.0, 0.0, 1.0);
    float2 q = rect.xy + (bent * 0.5 + 0.5) * rect.zw;
    float off = 1.5 * m * amt;
    float3 col = float3(craft::unpremul(src.sample(src.transform(q + float2(off, 0)))).r,
                        craft::unpremul(src.sample(src.transform(q))).g,
                        craft::unpremul(src.sample(src.transform(q - float2(off, 0)))).b);
    col = craft::toSRGB(clamp(col, 0.0, 1.0));
    float colIdx = fmod(floor((pos.x - rect.x) / max(m, 1.0)), 3.0);
    float3 mask = float3(colIdx == 0.0, colIdx == 1.0, colIdx == 2.0) * 0.35 + 0.65;
    col *= mix(float3(1.0), mask, amt);
    col *= 1.0 - amt * 0.22 * (0.5 + 0.5 * sin((pos.y - rect.y) / max(1.5 * m, 1.0) * 3.14159));
    col *= 1.0 + amt * 0.04 * sin(p.y * 50.0);
    col *= 1.0 - amt * 0.5 * smoothstep(0.6, 1.4, length(bent));
    float3 orig = craft::unpremul(src.sample(src.transform(pos)));
    return float4(mix(orig, craft::toLinear(col), amt), 1.0);
}

/// Neon edges: Sobel edge strength coloured along a rainbow.
[[stitchable]] float4 craftEdges(sampler src, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float m = p.w;
    float L[9];
    int k = 0;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float3 c = craft::unpremul(src.sample(src.transform(pos + float2(i, j) * m)));
            L[k++] = craft::luma(craft::toSRGB(clamp(c, 0.0, 1.0)));
        }
    }
    float gx = -L[0] - 2.0 * L[3] - L[6] + L[2] + 2.0 * L[5] + L[8];
    float gy = -L[0] - 2.0 * L[1] - L[2] + L[6] + 2.0 * L[7] + L[8];
    float e = smoothstep(0.08, 0.5, length(float2(gx, gy)));
    float2 uv = (pos - rect.xy) / rect.zw;
    float3 col = craft::rainbow(uv.x * 0.6 + uv.y * 0.9 + p.y * 0.2 + p.z);
    return float4(col * e, 1.0);
}

/// Neon combine: darkened photo + crisp edges + glow.
[[stitchable]] float4 craftNeonCombine(sample_t base, sample_t edges, sample_t glow, float amount) {
    float3 b = craft::unpremul(base);
    float3 c = b * (1.0 - 0.75 * amount) + (edges.rgb * 1.2 + glow.rgb * 2.5) * amount;
    return craft::premul(c, base.a);
}

/// Falling snow in three depth layers. p (amount, time, seed, m).
[[stitchable]] float4 craftSnow(sample_t s, float4 p, float4 rect, destination dest) {
    float2 pos = dest.coord();
    float3 c = craft::unpremul(s);
    float acc = 0.0;
    for (int layer = 0; layer < 3; layer++) {
        float fl = float(layer);
        float cellSize = (70.0 - fl * 18.0) * p.w;
        float speed = (0.22 - fl * 0.05) * rect.w;
        float2 q = pos;
        q.y += p.y * speed + p.z * 100.0;
        q.x += sin(p.y * 0.8 + fl * 2.0 + q.y / (90.0 * p.w)) * 10.0 * p.w;
        float2 cell = floor(q / cellSize);
        float h = craft::hash12(cell + fl * 17.0 + p.z);
        if (h < 0.55) {
            float2 ctr = (cell + 0.2 + 0.6 * float2(craft::hash12(cell + 1.3 + fl), craft::hash12(cell + 5.7 + fl))) * cellSize;
            float r = (0.8 + 1.6 * h) * p.w * (3.0 - fl) * 0.75;
            acc += smoothstep(r, r * 0.25, distance(q, ctr)) * (1.0 - fl * 0.22);
        }
    }
    c = mix(c, float3(1.0), clamp(acc, 0.0, 1.0) * p.x);
    return craft::premul(c, s.a);
}

// MARK: - Beauty

/// Skin probability (YCbCr box with soft edges) inside the face polygon mask.
[[stitchable]] float4 craftSkinQualifier(sample_t s, sample_t poly) {
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float Y = dot(c, float3(0.299, 0.587, 0.114));
    float cb = 0.5 - 0.168736 * c.r - 0.331264 * c.g + 0.5 * c.b;
    float cr = 0.5 + 0.5 * c.r - 0.418688 * c.g - 0.081312 * c.b;
    float wcb = smoothstep(0.26, 0.31, cb) * (1.0 - smoothstep(0.50, 0.55, cb));
    float wcr = smoothstep(0.49, 0.53, cr) * (1.0 - smoothstep(0.69, 0.73, cr));
    float wy = smoothstep(0.06, 0.16, Y);
    float m = poly.r * mix(0.25, 1.0, wcb * wcr * wy);
    return float4(m, m, m, 1.0);
}

/// Edge-preserving (bilateral) blur on a 9×9 grid spread over `radius`. Used inside face boxes.
[[stitchable]] float4 craftSurfaceBlur(sampler src, float radius, float threshold, float4 rect, destination dest) {
    float2 pos = dest.coord();
    if (craft::outside(pos, rect)) return float4(0.0);
    float3 c0 = craft::toSRGB(clamp(craft::unpremul(src.sample(src.transform(pos))), 0.0, 1.0));
    float3 sum = 0.0;
    float wsum = 0.0;
    float step = radius / 4.0;
    float t2 = threshold * threshold;
    for (int j = -4; j <= 4; j++) {
        for (int i = -4; i <= 4; i++) {
            float3 c = craft::toSRGB(clamp(craft::unpremul(src.sample(src.transform(pos + float2(i, j) * step))), 0.0, 1.0));
            float sd = float(i * i + j * j) / 16.0;
            float3 dc = c - c0;
            float w = exp(-sd) * exp(-dot(dc, dc) / t2);
            sum += c * w;
            wsum += w;
        }
    }
    return float4(craft::toLinear(sum / wsum), 1.0);
}

/// Skin finish inside `mask`: smoothing, even tone (toward the local mean), matte and light.
/// p (smooth, even tone, matte, brighten).
[[stitchable]] float4 craftSkinFinish(sample_t orig, sample_t smooth, sample_t mean, sample_t mask, float4 p) {
    float m = mask.r;
    float3 o = craft::toSRGB(clamp(craft::unpremul(orig), 0.0, 1.0));
    float3 sm = craft::toSRGB(clamp(smooth.rgb, 0.0, 1.0));
    float3 mn = craft::toSRGB(clamp(mean.rgb, 0.0, 1.0));
    float3 c = mix(o, sm, clamp(p.x * m * 0.92, 0.0, 1.0));
    // Even tone: pull chroma toward the local mean, keep luminance.
    float L = craft::luma(c);
    float3 chroma = mix(c - L, mn - craft::luma(mn), clamp(p.y * m * 0.7, 0.0, 1.0));
    c = L + chroma;
    // Matte: compress shine.
    float Lc = craft::luma(c);
    float shine = smoothstep(0.55, 0.95, Lc);
    c -= p.z * m * shine * (Lc - 0.55) * 0.55;
    // Brighten: gentle lift.
    c = mix(c, 1.0 - (1.0 - c) * (1.0 - c), clamp(p.w * m * 0.35, 0.0, 1.0));
    return craft::premul(craft::toLinear(c), orig.a);
}

/// Teeth whitening: removes yellow and lifts bright pixels inside the inner-lip mask.
[[stitchable]] float4 craftTeeth(sample_t s, sample_t mask, float amount) {
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float L = craft::luma(c);
    float w = mask.r * smoothstep(0.2, 0.42, L) * amount;
    float yellow = max(0.5 * (c.r + c.g) - c.b, 0.0);
    c.b += w * yellow * 0.8;
    c = mix(c, float3(craft::luma(c)), w * 0.35);
    c += w * 0.07 * (1.0 - c);
    return craft::premul(craft::toLinear(c), s.a);
}

/// Eyes: brighten the eye whites/iris (eyeMask) and recolour the iris ring (irisMask).
/// p (brighten, colour amount, hue 0…1, −).
[[stitchable]] float4 craftEyes(sample_t s, sample_t eyeMask, sample_t irisMask, float4 p) {
    float3 c = craft::toSRGB(clamp(craft::unpremul(s), 0.0, 1.0));
    float e = eyeMask.r * p.x;
    c = mix(c, 1.0 - (1.0 - c) * (1.0 - c), e * 0.5);
    float L = craft::luma(c);
    float3 target = craft::hsv2rgb(float3(p.z, 0.65, 1.0));
    target *= L / max(craft::luma(target), 1e-3);
    float spec = smoothstep(0.75, 0.95, L);
    float k = irisMask.r * p.y * (1.0 - spec);
    c = mix(c, target * 1.08, k * 0.85);
    return craft::premul(craft::toLinear(c), s.a);
}

[[stitchable]] float2 craftFaceWarp(float4 rect, float4 faceA, float4 eyesA, float4 extraA, float4 amtA,
                                    float4 faceB, float4 eyesB, float4 extraB, float4 amtB, destination dest) {
    float2 p = dest.coord();
    if (craft::outside(p, rect)) return float2(-1.0e7);
    p = craft::warpFace(p, faceA, eyesA, extraA, amtA);
    p = craft::warpFace(p, faceB, eyesB, extraB, amtB);
    return p;
}

// MARK: - Canvas

/// Darken / dim a background (blurred photo behind a framed image).
[[stitchable]] float4 craftDim(sample_t s, float amount) {
    return float4(s.rgb * (1.0 - amount), s.a);
}

} // namespace coreimage
} // extern "C"
