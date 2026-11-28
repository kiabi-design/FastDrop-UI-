#include <metal_stdlib>
using namespace metal;

// «Жидкие» пузырьки: гладкое слияние кругов (аналог SVG-фильтра goo из концепта).

struct GooUniforms {
    float4 color;
    float width;
    float height;
    float count;
    float k;
    float glowAlpha;
    float glowBlur;
    float glowShift;
    float pad;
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

inline float gooField(float2 p, constant float4 *c, int n, float k) {
    float d = 100000.0;
    for (int i = 0; i < n; i++) {
        float r = c[i].z;
        if (r < 0.5) { continue; }
        float di = length(p - c[i].xy) - r;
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
    float4 result = float4(rgb * shape, shape);
    if (u.glowAlpha > 0.0 && shape < 1.0) {
        float dg = gooField(p - float2(0.0, u.glowShift), circles, n, u.k);
        float g = u.glowAlpha * (1.0 - smoothstep(-4.0, u.glowBlur * 1.4, dg));
        result = result + float4(rgb * g, g) * (1.0 - shape);
    }
    return result;
}
