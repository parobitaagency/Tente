// Liquid-glass lens for the open island.
//
// The layer holds the desktop picture that sits behind the island. Near the
// sides and the bottom the picture is pulled inward like a thick glass edge,
// each colour channel by a slightly different amount (the rainbow fringe),
// and a thin specular rim catches the light. The middle stays sharp.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Distance from p to the island's side/bottom edge (positive inside) and the
// outward normal there. The top edge is the screen edge: no glass there.
static float edgeInfo(float2 p, float2 size, float flare, float radius, thread float2 &normal) {
    float left = p.x - flare;
    float right = size.x - flare - p.x;
    float bottom = size.y - p.y;
    float r = min(radius, min((size.x - 2.0 * flare) * 0.5, size.y));

    // Bottom corners are quarter circles.
    if (p.y > size.y - r) {
        float2 c = float2(0.0);
        bool corner = false;
        if (p.x < flare + r) { c = float2(flare + r, size.y - r); corner = true; }
        else if (p.x > size.x - flare - r) { c = float2(size.x - flare - r, size.y - r); corner = true; }
        if (corner) {
            float2 v = p - c;
            float len = max(length(v), 0.0001);
            normal = v / len;
            return r - len;
        }
    }
    float d = left;
    normal = float2(-1.0, 0.0);
    if (right < d) { d = right; normal = float2(1.0, 0.0); }
    if (bottom < d) { d = bottom; normal = float2(0.0, 1.0); }
    return d;
}

[[ stitchable ]] half4 liquidGlass(float2 position, SwiftUI::Layer layer, float2 size,
                                  float flare, float radius, float strength) {
    float2 normal;
    float d = edgeInfo(position, size, flare, radius, normal);
    if (d < -0.5) { return half4(0.0); }

    // 0 in the middle, rising to 1 at the rim over a band.
    float band = 22.0 + 10.0 * strength;
    float t = clamp(1.0 - d / band, 0.0, 1.0);
    float bend = t * t * t;

    // Pull the picture inward at the rim (a magnifying edge), plus a very
    // gentle overall lens towards the centre.
    float2 centre = float2(size.x * 0.5, size.y * 0.45);
    float2 lens = (position - centre) * (0.035 * strength);
    float2 offset = -normal * bend * (14.0 + 26.0 * strength) - lens;

    // Rainbow fringe: red, green and blue bend by different amounts.
    float spread = 0.22 + 0.25 * strength;
    half4 r = layer.sample(position + offset * (1.0 - spread));
    half4 g = layer.sample(position + offset);
    half4 b = layer.sample(position + offset * (1.0 + spread));
    half4 colour = half4(r.r, g.g, b.b, 1.0);

    // A touch of lift so the glass reads as a material, not a hole.
    colour.rgb = mix(colour.rgb, half3(1.0), half(0.04 + 0.05 * strength));

    // Specular rim: brightest where the edge faces the light (top-left),
    // with a faint coloured sheen along the very edge.
    float rim = smoothstep(2.6, 0.0, d);
    float facing = clamp(dot(normal, normalize(float2(-0.6, 0.8))) * 0.5 + 0.5, 0.0, 1.0);
    colour.rgb += half3(rim * (0.18 + 0.32 * facing) * (0.6 + 0.4 * strength));
    float sheen = smoothstep(7.0, 1.0, d) * (1.0 - smoothstep(1.0, 0.0, d));
    colour.rgb += half3(0.10, 0.04, 0.16) * half(sheen * strength);

    // Soft edge so the outline is antialiased.
    float alpha = clamp(d + 0.5, 0.0, 1.0);
    return colour * half(alpha);
}
