#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// ═════════════════════════════════════════════════════════════
//  Общие функции
// ═════════════════════════════════════════════════════════════

// Приближение erf (Abramowitz–Stegun 7.1.26): нужно для «размытых» обводок и теней.
inline float erfApprox(float x) {
    float s = x < 0.0 ? -1.0 : 1.0;
    float a = fabs(x);
    float t = 1.0 / (1.0 + 0.3275911 * a);
    float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-a * a);
    return s * y;
}

// Покрытие линии шириной w, размытой гауссианом sigma, на расстоянии d от оси.
inline float strokeCoverage(float d, float w, float sigma) {
    float h = 0.5 * w;
    if (sigma < 0.01) {
        return clamp(h - d + 0.5, 0.0, 1.0);
    }
    float s = 1.0 / (sigma * 1.41421356);
    return 0.5 * (erfApprox((h - d) * s) + erfApprox((h + d) * s));
}

inline float sdRoundRect(float2 p, float2 halfSize, float r) {
    float2 q = abs(p) - (halfSize - r);
    return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

// Наложение цвета с альфой на премультиплицированный аккумулятор.
inline float4 overPM(float4 dst, float3 rgb, float a) {
    return float4(rgb * a + dst.rgb * (1.0 - a), a + dst.a * (1.0 - a));
}

inline float4 grad4(float t, float4 c0, float4 c1, float4 c2, float4 c3, float s1, float s2) {
    t = clamp(t, 0.0, 1.0);
    if (t < s1) return mix(c0, c1, t / s1);
    if (t < s2) return mix(c1, c2, (t - s1) / (s2 - s1));
    return mix(c2, c3, (t - s2) / (1.0 - s2));
}

inline float hash21(float2 p) {
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

// ═════════════════════════════════════════════════════════════
//  1. Фон: зелёные волны (полноценный Metal-пайплайн, MTKView)
// ═════════════════════════════════════════════════════════════

#define CURVE_N 129
#define WAVE_COUNT 5

struct BGUniforms {
    float width;    // в пунктах
    float height;
    float time;     // накопленная фаза анимации
    float energy;   // 0 — покой, 1 — идёт передача
    float white;    // 1 — светлая тема
    float p0;
    float p1;
    float p2;
};

struct WaveInfo {
    float xmin;
    float xmax;
    float a0;
    float a1;
    float a2;
    float scale;
    float phase;
    float pad;
};

struct BGOut {
    float4 position [[position]];
    float2 uv;
};

vertex BGOut bgVertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    BGOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

inline float3 ambientGlow(float3 col, float2 pos, float2 size,
                          float fx, float fy, float fr, float3 c, float alpha) {
    float2 center = float2(fx * size.x, fy * size.y);
    float r = fr * size.x;
    float t = length(pos - center) / r;
    if (t >= 1.0) return col;
    float a = t < 0.35 ? mix(alpha, alpha * 0.22, t / 0.35)
                       : mix(alpha * 0.22, 0.0, (t - 0.35) / 0.65);
    return mix(col, c, a);
}

inline float gradientAlpha(constant WaveInfo &w, float x01) {
    return x01 < 0.55 ? mix(w.a0, w.a1, x01 / 0.55)
                      : mix(w.a1, w.a2, (x01 - 0.55) / 0.45);
}

fragment float4 bgFragment(BGOut in [[stage_in]],
                           constant BGUniforms &u [[buffer(0)]],
                           constant WaveInfo *waves [[buffer(1)]],
                           constant float *curves [[buffer(2)]]) {
    float2 size = float2(u.width, u.height);
    float2 pos = in.uv * size;
    bool isW = u.white > 0.5;

    float3 col   = isW ? float3(0.8902, 0.9333, 0.9020) : float3(0.0);
    float3 gAmb  = isW ? float3(0.1333, 0.7725, 0.3686) : float3(0.1216, 1.0000, 0.2471);
    float3 cGlow = isW ? float3(0.1333, 0.7725, 0.3686) : float3(0.1020, 0.8627, 0.1961);
    float3 cMid  = isW ? float3(0.0863, 0.6392, 0.2902) : float3(0.2510, 1.0000, 0.3216);
    float3 cCore = isW ? float3(0.0824, 0.5020, 0.2392) : float3(0.7216, 1.0000, 0.7373);
    float soft = isW ? 1.3 : 1.0;
    float k = isW ? 0.85 : 1.0;
    float breathe = 1.0 + 0.45 * u.energy;

    // Мягкое зелёное свечение, медленно «дышит».
    col = ambientGlow(col, pos, size, 1.00, 0.17, 0.62, gAmb, 0.20 * soft * breathe * (1.0 + 0.12 * sin(u.time * 0.55)));
    col = ambientGlow(col, pos, size, 0.00, 0.72, 0.50, gAmb, 0.09 * soft * breathe * (1.0 + 0.15 * sin(u.time * 0.45 + 1.7)));
    col = ambientGlow(col, pos, size, 1.00, 0.60, 0.45, gAmb, 0.05 * soft * breathe);
    col = ambientGlow(col, pos, size, 0.78, 0.97, 0.55, gAmb, 0.20 * soft * breathe * (1.0 + 0.12 * sin(u.time * 0.5 + 3.1)));

    // Пять волн. Каждая — функция y(x), поэтому расстояние до кривой считаем
    // по высоте и наклону (дёшево и достаточно точно для блика).
    for (int i = 0; i < WAVE_COUNT; i++) {
        constant WaveInfo &w = waves[i];
        float x01 = in.uv.x;
        float span = w.xmax - w.xmin;
        float tx = clamp((x01 - w.xmin) / span, 0.0, 1.0) * float(CURVE_N - 1);
        int i0 = int(floor(tx));
        int i1 = min(i0 + 1, CURVE_N - 1);
        float f = tx - float(i0);
        float y0 = curves[i * CURVE_N + i0];
        float y1 = curves[i * CURVE_N + i1];
        float yN = mix(y0, y1, f);
        float slopeN = (y1 - y0) / (span / float(CURVE_N - 1));

        // Лёгкое колыхание и бегущая яркость; во время передачи — сильнее.
        float wobble = sin(x01 * 6.0 + u.time * 0.9 + w.phase) * (2.0 + 4.0 * u.energy);
        float yPt = yN * size.y + wobble;
        float dy = pos.y - yPt;
        float slopePx = slopeN * size.y / size.x;

        float d;
        float outside = x01 - clamp(x01, w.xmin, w.xmax);
        if (outside != 0.0) {
            d = length(float2(outside * size.x, dy));
        } else {
            d = fabs(dy) / sqrt(1.0 + slopePx * slopePx);
        }

        float widest = 13.0 * w.scale + 40.0;
        if (d > widest) continue;

        float g = gradientAlpha(waves[i], x01) * k;
        float flow = 1.0 + 0.30 * (0.3 + u.energy) * sin(x01 * 9.0 - u.time * 2.2 + float(i) * 1.7);
        g *= flow;

        col = mix(col, cGlow, clamp(g * 0.30, 0.0, 1.0) * strokeCoverage(d, 26.0 * w.scale, 12.0));
        col = mix(col, cGlow, clamp(g * 0.55, 0.0, 1.0) * strokeCoverage(d, 9.0 * w.scale, 5.0));
        col = mix(col, cMid,  clamp(g * 0.75, 0.0, 1.0) * strokeCoverage(d, 3.0 * w.scale, 1.6));
        col = mix(col, cCore, clamp(g * 1.00, 0.0, 1.0) * strokeCoverage(d, 1.2 * w.scale, 0.0));
    }

    // Лёгкий шум против полос на градиентах.
    col += (hash21(in.position.xy) - 0.5) / 255.0;
    return float4(clamp(col, 0.0, 1.0), 1.0);
}

// ═════════════════════════════════════════════════════════════
//  2. Жидкое стекло (SwiftUI colorEffect): тень, кромка, блик, перелив
// ═════════════════════════════════════════════════════════════

[[ stitchable ]] half4 glassRim(float2 position, half4 currentColor,
                                float2 size, float margin, float radius,
                                float white, float4 tint) {
    bool isW = white > 0.5;
    float2 halfSz = size * 0.5 - margin;
    float2 p = position - size * 0.5;
    float r = min(radius, min(halfSz.x, halfSz.y));
    float d = sdRoundRect(p, halfSz, r);
    float shortSide = min(halfSz.x, halfSz.y) * 2.0;

    float4 acc = float4(0.0);

    // ── Снаружи: контактная тень + зелёное свечение (внутрь стекла не попадает).
    if (d > -1.0) {
        float outsideMask = smoothstep(-0.5, 0.5, d);
        bool big = shortSide > 80.0;
        float shift = big ? 10.0 : 6.0;
        float sig = big ? 16.0 : 9.0;
        float ds = sdRoundRect(p - float2(0.0, shift), halfSz, r);
        float cov = 0.5 * (1.0 - erfApprox(ds / (sig * 1.41421356)));
        float3 shadowColor = isW ? float3(0.0549, 0.2314, 0.1098) : float3(0.0);
        float4 sh = overPM(float4(0.0), shadowColor, (isW ? 0.20 : 0.60) * cov);
        if (!isW) {
            float gs = big ? 22.0 : 12.0;
            float gcov = 0.5 * (1.0 - erfApprox(max(d, 0.0) / (gs * 1.41421356)));
            sh = overPM(sh, float3(0.2235, 1.0, 0.3529), 0.07 * gcov);
        }
        float fade = 1.0 - smoothstep(margin * 0.55, margin, d);
        acc += sh * outsideMask * fade;
    }

    // ── Внутри: корпус стекла.
    if (d < 1.0) {
        float insideMask = 1.0 - smoothstep(-0.5, 0.5, d);
        float depth = max(-d, 0.0);

        float2 full = halfSz * 2.0;
        float2 q = p + halfSz;                         // от верхнего левого угла
        float tDiag = dot(q, full) / dot(full, full);  // градиент topLeft → bottomRight

        float4 body = float4(0.0);
        float topA = isW ? 0.42 : 0.08;
        float botA = isW ? 0.16 : 0.025;
        body = overPM(body, float3(1.0), mix(topA, botA, tDiag));
        if (tint.a > 0.001) {
            body = overPM(body, tint.rgb, mix(0.32, 0.12, tDiag) * tint.a);
        }

        float3 accent = isW ? float3(0.0863, 0.6392, 0.2902) : float3(0.3569, 0.9490, 0.4667);

        // 1. Свет вдоль кромки: ощущение толщины стекла.
        float edgeW = min(shortSide * 0.20, 14.0);
        float edgeSig = edgeW * 0.55;
        float prof = 0.5 * (erfApprox(depth / (edgeSig * 1.41421356))
                          - erfApprox((depth - edgeW) / (edgeSig * 1.41421356)));
        float4 e0 = float4(1.0, 1.0, 1.0, isW ? 0.90 : 0.45);
        float4 e1 = float4(1.0, 1.0, 1.0, isW ? 0.12 : 0.04);
        float4 e3 = float4(accent, isW ? 0.60 : 0.42);
        float4 ec = grad4(tDiag, e0, e1, e1, e3, 0.35, 0.65);
        body = overPM(body, ec.rgb, ec.a * clamp(prof, 0.0, 1.0));

        // 2. Мокрый блик сверху.
        float glossH = min(shortSide * 0.34, 30.0);
        float2 gHalf = float2(full.x * 0.43, glossH * 0.5);
        float2 gCenter = float2(full.x * 0.07 + gHalf.x, 2.5 + gHalf.y);
        float gd = sdRoundRect(q - gCenter, gHalf, gHalf.y);
        float gcov2 = 1.0 - smoothstep(-0.5, 0.5, gd);
        float gt = clamp((q.y - 2.5) / glossH, 0.0, 1.0);
        float gA = mix(isW ? 0.60 : 0.22, 0.0, gt);
        body = overPM(body, float3(1.0), gA * gcov2);

        // 3. Перелив: зелёно-салатовый отсвет фона.
        float4 i0 = float4(accent, isW ? 0.14 : 0.16);
        float4 i1 = float4(accent, 0.0);
        float4 i2 = float4(0.7843, 1.0, 0.6902, isW ? 0.0 : 0.07);
        float4 i3 = float4(accent, isW ? 0.10 : 0.13);
        float4 ic = grad4(tDiag, i0, i1, i2, i3, 0.38, 0.68);
        body = overPM(body, ic.rgb, ic.a);

        // 4. Яркая тонкая кромка (зеркальный край).
        float rimCov = clamp(0.65 - fabs(depth - 0.7) + 0.5, 0.0, 1.0);
        float4 r0 = isW ? float4(1.0, 1.0, 1.0, 1.0) : float4(0.8941, 1.0, 0.9098, 0.85);
        float4 r1 = float4(1.0, 1.0, 1.0, 0.08);
        float4 r2 = float4(1.0, 1.0, 1.0, 0.0);
        float4 r3 = isW ? float4(1.0, 1.0, 1.0, 0.9) : float4(0.3333, 0.9412, 0.4157, 0.55);
        float4 rc = grad4(tDiag, r0, r1, r2, r3, 0.35, 0.65);
        body = overPM(body, rc.rgb, rc.a * rimCov);

        // 5. Тёмный контур на светлом фоне.
        if (isW) {
            float oc = clamp(0.4 - fabs(depth - 0.4) + 0.5, 0.0, 1.0);
            body = overPM(body, float3(0.0549, 0.2314, 0.1098), 0.12 * oc);
        }

        acc += body * insideMask;
    }

    return half4(acc);
}

// ═════════════════════════════════════════════════════════════
//  3. Круги ожидания (SwiftUI colorEffect + TimelineView)
// ═════════════════════════════════════════════════════════════

[[ stitchable ]] half4 pulseRings(float2 position, half4 currentColor,
                                  float2 size, float phase, float speed,
                                  float animated, float4 color) {
    float2 c = size * 0.5;
    float dist = length(position - c);
    const float startR = 50.0;
    float maxR = min(size.x, size.y) * 0.5;
    float4 acc = float4(0.0);

    if (animated < 0.5) {
        float ring = clamp(0.75 - fabs(dist - (startR + 16.0)) + 0.5, 0.0, 1.0);
        acc = overPM(acc, color.rgb, 0.25 * ring);
        return half4(acc);
    }

    for (int i = 0; i < 3; i++) {
        float ph = fract(phase * speed + float(i) / 3.0);
        float r = startR + (maxR - startR) * ph;
        float fade = 1.0 - ph;

        float fillCov = clamp(r - dist + 0.5, 0.0, 1.0);
        acc = overPM(acc, color.rgb, 0.07 * fade * fillCov);

        float dd = fabs(dist - r);
        float ring = clamp(1.0 - dd + 0.5, 0.0, 1.0);
        acc = overPM(acc, color.rgb, 0.5 * fade * ring);

        float halo = exp(-(dd * dd) / 60.0);
        acc = overPM(acc, color.rgb, 0.16 * fade * halo);
    }
    return half4(acc);
}

// ═════════════════════════════════════════════════════════════
//  4. Полоса прогресса: свечение, градиент и бегущий блик
// ═════════════════════════════════════════════════════════════

[[ stitchable ]] half4 glassProgress(float2 position, half4 currentColor,
                                     float2 size, float margin, float value, float time,
                                     float4 accent, float4 fg, float animating) {
    float2 halfTrack = float2(size.x * 0.5, size.y * 0.5 - margin);
    float2 p = position - size * 0.5;
    float rTrack = halfTrack.y;
    float4 acc = float4(0.0);

    // Дорожка.
    float dTrack = sdRoundRect(p, halfTrack, rTrack);
    float trackCov = 1.0 - smoothstep(-0.5, 0.5, dTrack);
    acc = overPM(acc, fg.rgb, 0.10 * trackCov);

    float fillW = clamp(value, 0.0, 1.0) * size.x;
    if (fillW > 0.5) {
        float2 fHalf = float2(fillW * 0.5, halfTrack.y);
        float2 fCenter = float2(fillW * 0.5 - size.x * 0.5, 0.0);
        float fr = min(fHalf.y, fHalf.x);
        float dFill = sdRoundRect(p - fCenter, fHalf, fr);

        // Свечение (BoxShadow blurRadius 12 → sigma 6).
        float glow = 0.5 * (1.0 - erfApprox(max(dFill, 0.0) / (6.0 * 1.41421356)));
        float glowMask = dFill > 0.0 ? 1.0 : 0.0;
        acc = overPM(acc, accent.rgb, 0.55 * glow * glowMask);

        // Заливка: градиент 0.55 → 1.0 по ширине заполненной части.
        float fillCov = 1.0 - smoothstep(-0.5, 0.5, dFill);
        float tx = clamp((p.x + size.x * 0.5) / max(fillW, 1.0), 0.0, 1.0);
        float fa = mix(0.55, 1.0, tx);
        acc = overPM(acc, accent.rgb, fa * fillCov);

        // Бегущий блик, пока идёт передача.
        if (animating > 0.5 && value < 0.999) {
            float center = fract(time * 0.55) * (fillW * 1.5 + 40.0) - 20.0;
            float xRel = p.x + size.x * 0.5;
            float band = exp(-pow((xRel - center) / (fillW * 0.10 + 10.0), 2.0));
            acc = overPM(acc, float3(1.0), 0.38 * band * fillCov);
        }
    }
    return half4(acc);
}
