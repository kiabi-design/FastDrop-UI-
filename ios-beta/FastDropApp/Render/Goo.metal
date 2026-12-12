#include <metal_stdlib>
using namespace metal;

// «Жидкие» пузырьки: гладкое слияние кругов (аналог SVG-фильтра goo из концепта).
// Тело полупрозрачное, по краю светлая кромка, форма слегка «дышит».

struct GooUniforms {
    float4 color;      // rgb — цвет капли, a — прозрачность тела
    float width;
    float height;
    float count;
    float k;           // насколько «тянется» перемычка при слиянии
    float glowAlpha;
    float glowBlur;
    float glowShift;
    float rim;         // яркость светлой кромки
    float4 color2;     // для кнопки: цвет внизу справа (rgb + прозрачность)
    float4 extra;      // x — вспышка света (успех)
};

struct GooOut {
    float4 position [[position]];
    float2 uv;
};

vertex GooOut gooVertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    GooOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// На каждый круг три float4: (x, y, r, амплитуда), (cosA, sinA, cosB, sinB), (ux, uy, вытягивание, 0).
inline float gooField(float2 p, constant float4 *c, int n, float k) {
    float d = 100000.0;
    for (int i = 0; i < n; i++) {
        float4 a = c[3 * i];
        float4 w = c[3 * i + 1];
        float4 m = c[3 * i + 2];
        float r = a.z;
        if (r < 0.5) { continue; }
        float2 q = p - a.xy;
        float len = length(q);
        float2 v = q / max(len, 0.001);
        float s2 = 2.0 * v.x * v.y;
        float c2 = v.x * v.x - v.y * v.y;
        float s3 = v.y * (3.0 - 4.0 * v.y * v.y);
        float c3 = v.x * (4.0 * v.x * v.x - 3.0);
        float wob = a.w * (0.6 * (s2 * w.x + c2 * w.y) + 0.4 * (s3 * w.z + c3 * w.w));
        float rr = r + wob;
        float di = len - rr;
        if (m.z > 0.001) {
            // Капля вытягивается по направлению движения (объём сохраняется).
            float ax = rr * (1.0 + m.z);
            float by = rr / sqrt(1.0 + m.z);
            float qa = dot(q, m.xy);
            float qp = dot(q, float2(-m.y, m.x));
            float ee = length(float2(qa / ax, qp / by));
            di = (ee - 1.0) * by;
        }
        float h = max(k - fabs(d - di), 0.0) / k;
        d = min(d, di) - h * h * k * 0.25;
    }
    return d;
}

fragment float4 gooFragment(GooOut in [[stage_in]],
                            constant GooUniforms &u [[buffer(0)]],
                            constant float4 *circles [[buffer(1)]]) {
    float2 p = in.uv * float2(u.width, u.height);
    int n = int(u.count);
    float d = gooField(p, circles, n, u.k);
    float shape = 1.0 - smoothstep(-0.5, 0.5, d);
    float3 rgb = u.color.rgb;

    float aBody = u.color.a * shape;
    float aRim = u.rim * smoothstep(-4.0, -0.4, d) * shape;
    float3 rimColor = mix(rgb, float3(0.76, 0.87, 1.0), 0.72);

    float3 premul = rimColor * aRim + rgb * aBody * (1.0 - aRim);
    float alpha = aRim + aBody * (1.0 - aRim);
    float4 result = float4(premul, alpha);

    if (u.glowAlpha > 0.0 && d > -0.5) {
        float dg = gooField(p - float2(0.0, u.glowShift), circles, n, u.k);
        float g = u.glowAlpha * (1.0 - smoothstep(-2.0, u.glowBlur * 1.4, dg));
        result = result + float4(rgb * g, g) * (1.0 - result.a);
    }
    return result;
}

// Кнопка «Отправить»: тело и капля со стрелкой — одна «жидкая» форма (как Action Button в Liquid Glass).
fragment float4 buttonGooFragment(GooOut in [[stage_in]],
                                  constant GooUniforms &u [[buffer(0)]],
                                  constant float4 *circles [[buffer(1)]]) {
    float2 p = in.uv * float2(u.width, u.height);
    int n = int(u.count);
    float d = gooField(p, circles, n, u.k);
    float shape = 1.0 - smoothstep(-0.5, 0.5, d);

    // Градиент тела: сверху-слева светлее, снизу-справа темнее.
    float2 c = float2(u.width, u.height) * 0.5;
    float t = clamp(dot(p - c, float2(0.7071, 0.7071)) / 84.0 + 0.5, 0.0, 1.0);
    float4 bodyColor = mix(u.color, u.color2, t);
    float aBody = bodyColor.a * shape;

    // Тонкая светлая кромка стекла.
    float aRim = u.rim * smoothstep(-1.8, -0.2, d) * shape;
    float3 rimColor = float3(0.92, 0.96, 1.0);

    float3 premul = rimColor * aRim + bodyColor.rgb * aBody * (1.0 - aRim);
    float alpha = aRim + aBody * (1.0 - aRim);

    // Успех: тело «загорается» светом из середины.
    float flash = u.extra.x;
    if (flash > 0.001) {
        float2 q = p - c;
        float add = flash * exp(-dot(q, q) / (2.0 * 34.0 * 34.0)) * 0.45 * shape;
        premul += float3(0.85, 0.92, 1.0) * add;
        alpha = min(1.0, alpha + add);
    }
    return float4(premul, alpha);
}
