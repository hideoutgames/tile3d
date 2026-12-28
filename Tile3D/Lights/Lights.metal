#include "../Canvas/Scene.h"

/// A light that somebody has put into the scene.
struct RenderLight {
    /// Its middle and its radius.
    float4 place;
    /// How much light it gives off, and one divided by the square of how far that gets.
    float4 power;
    /// Where the middle of its cone points, and the cosine at the edge. That is out of reach for light that goes everywhere.
    float4 facing;
    /// What turns a distance into a depth of its shadow map, how much of the cosine the soft edge takes, and whether there is a map.
    float4 depth;
};

/// Looks at more places, for images that stay on screen.
constant bool isFine [[function_constant(0)]];

vertex FullscreenVaryings lightVertex(uint id [[vertex_id]], constant RenderLight &light [[buffer(0)]], constant float4x4 &matrix [[buffer(1)]]) {
    return { reached(id, light.place.xyz, rsqrt(light.power.w), matrix) };
}

/// Evenly spread places in a circle, each one a little farther out than the last.
static float2 seed(uint index, uint count) {
    float angle = index * 2.399963;
    return float2(cos(angle), sin(angle)) * sqrt((index + 0.5) / count);
}

/// How far away the surface is in the direction of a spot next to the place that is lit, counted along the closest axis, as the map does.
/// The surface is flat, so this is known without looking, and it never shades itself.
static float ownDistance(float3 spot, float3 normal, float level) {
    float toward = dot(spot, normal);
    float3 there = abs(spot * (toward < 0 ? clamp(level / toward, 0.5, 2.0) : 1));
    return max(there.x, max(there.y, there.z));
}

/// How much of a light gets past everything that is in its way. `way` leads from the light to the place. The farther something is from what it
/// shades, the softer its shadow gets.
static float unshaded(float3 way, float3 normal, float radius, float4 depth, depthcube<float> map) {
    constexpr sampler compare(filter::linear, compare_func::less_equal), exact(filter::nearest);
    uint looks = isFine ? 20 : 8, samples = isFine ? 56 : 14;
    float away = length(way), level = dot(way, normal), slope = max(-level / away, 0.08), texel = 2 * away / map.get_width();
    float3 across = normalize(cross(way, abs(way.y) < 0.9 * away ? float3(0, 1, 0) : float3(1, 0, 0))), up = cross(way, across) / away;
    float slack = texel * (0.8 + 1.3 * sqrt(1 - min(slope * slope, 1.0)) / slope) + 0.002 + 0.0015 * away;

    float widest = min(radius * 5, away * 0.35), blockers = 0, share = 0;
    for (uint index = 0; index < looks; index++) {
        float2 offset = seed(index, looks) * widest;
        float3 spot = way + across * offset.x + up * offset.y;
        float own = ownDistance(spot, normal, level), found = depth.y / (map.sample(exact, spot) - depth.x);
        if (found < own - slack * 1.5) {
            blockers += 1;
            share += found / own;
        }
    }
    if (blockers == 0) return 1;
    share /= blockers;
    float soft = clamp(radius * (1 - share) / max(share, 0.02), texel * 1.2, widest), sum = 0;
    for (uint index = 0; index < samples; index++) {
        float2 offset = seed(index, samples) * soft;
        float3 spot = way + across * offset.x + up * offset.y;
        sum += map.sample_compare(compare, spot, depth.x + depth.y / max(ownDistance(spot, normal, level) - slack, 0.001));
    }
    return sum / samples;
}

/// The light of one of them at every visible place. All of them add up.
fragment half4 lightFragment(FullscreenVaryings in [[stage_in]],
                             constant View &view [[buffer(0)]],
                             constant RenderLight &light [[buffer(1)]],
                             texture2d<float> distanceMap [[texture(0)]],
                             texture2d<uint> facingMap [[texture(1)]],
                             depthcube<float> map [[texture(2)]]) {
    uint2 pixel = uint2(in.position.xy);
    uint2 surface = facingMap.read(pixel).xy;
    if (surface.x == 0) return 0;
    float3 spot = seenAt(view, in.position.xy, distanceMap.read(pixel).x), normal = fromCamera(view, lit(surface, spot));
    float3 place = view.camera[3].xyz + fromCamera(view, spot), way = place - light.place.xyz;
    float squared = dot(way, way), share = squared * light.power.w;
    if (share >= 1) return 0;
    float3 along = way * rsqrt(squared + 1e-6);
    float received = -dot(normal, along), inside = smoothstep(light.facing.w, light.facing.w + light.depth.z, dot(along, light.facing.xyz));
    if (received <= 0 || inside <= 0) return 0;
    float end = 1 - share * share, radius = light.place.w;
    float shown = light.depth.w < 0 ? 1 : unshaded(way, normal, radius, light.depth, map);
    return half4(half3(light.power.rgb * (received * inside * shown * end * end / (squared + radius * radius))), 0);
}
