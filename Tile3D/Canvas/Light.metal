#include "Scene.h"

/// Covers the whole image, behind everything else.
vertex FullscreenVaryings fullscreenVertex(uint id [[vertex_id]]) {
    return { float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 1, 1) };
}

/// Covers the whole image in front of everything else. Whatever comes later is hidden there.
vertex FullscreenVaryings coverVertex(uint id [[vertex_id]]) {
    return { float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1) };
}

/// Looks at twice as many places, for images that stay on screen.
constant bool isFine [[function_constant(0)]];

/// Evenly spread places in a circle.
constant float2 few[8] = {
    {0.250, 0.000}, {-0.319, 0.292}, {0.049, -0.557}, {0.402, 0.524}, {-0.739, -0.131}, {0.700, -0.445}, {-0.234, 0.870}, {-0.446, -0.859}
};
constant float2 many[16] = {
    {0.177, 0.000}, {-0.226, 0.207}, {0.035, -0.394}, {0.285, 0.371},
    {-0.522, -0.092}, {0.495, -0.315}, {-0.165, 0.616}, {-0.316, -0.608},
    {0.685, 0.250}, {-0.712, 0.294}, {0.343, -0.734}, {0.254, 0.809},
    {-0.765, -0.443}, {0.897, -0.197}, {-0.548, 0.779}, {-0.126, -0.976}
};

/// Averages a circle of the shadow map. Every pixel turns the circle a little, and blurring evens that out.
///
/// The low map has the highest point of every sixteen pixels of the shadow map. Nothing on it that is in the way means full sun.
static float sunlight(float3 place, float3 normal, float turn, constant Light &light, depth2d<float> shadowMap, texture2d<float> lowMap) {
    constexpr sampler compare(filter::linear, address::clamp_to_edge, compare_func::less_equal);
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    float slope = dot(normal, light.sun.xyz);
    if (slope <= 0.001) return 0;

    float3 start = place - light.shadowOrigin.xyz;
    float range = light.shadowOrigin.w, mapLength = light.shadowTexel * shadowMap.get_width();
    float2 at = float2(dot(start, light.shadowRight.xyz), dot(start, light.shadowDown.xyz));
    float depth = -dot(start, light.sun.xyz) / range;
    // The surface is flat, so its depth is known everywhere in the circle and it never shades itself.
    float steepness = max(slope, 0.08);
    float2 tilt = float2(dot(normal, light.shadowRight.xyz), dot(normal, light.shadowDown.xyz)) * mapLength * mapLength / (steepness * range);
    float slack = (light.shadowTexel * (0.6 + 1.2 * sqrt(1 - slope * slope) / steepness) + 0.002) / range;
    float lowSlack = slack + (abs(tilt.x) + abs(tilt.y)) * 1.5 / lowMap.get_width();
    float2 along = float2(cos(turn), sin(turn));
    float2x2 spin = float2x2(along, float2(-along.y, along.x));

    constexpr float widest = 1.6;
    float2x2 search = spin * (min(widest, max(depth, 0.0) * range * light.softness + light.shadowTexel * 2) / mapLength);
    const int count = isFine ? 16 : 8;
    float blockers = 0, blockerDepth = 0;
    for (int index = 0; index < count; index += 2) {
        // Four pixels at once.
        float2 step = search * (isFine ? many[index] : few[index]);
        float4 found = lowMap.gather(nearest, at + step);
        float4 blocks = select(float4(0), float4(1), found < depth + dot(step, tilt) - lowSlack);
        blockers += dot(blocks, 1);
        blockerDepth += dot(blocks, found);
    }
    if (blockers == 0) return 1;
    float gap = max(depth - blockerDepth / blockers, 0.0) * range;
    float2x2 radius = spin * (clamp(gap * light.softness, light.shadowTexel * 1.5, widest) / mapLength);
    float sum = 0;
    for (int index = 0; index < count; index++) {
        float2 step = radius * (isFine ? many[index] : few[index]);
        sum += shadowMap.sample_compare(compare, at + step, saturate(depth + dot(step, tilt) - slack));
    }
    return sum / count;
}

/// The highest point in every sixteen pixels of the shadow map.
fragment float lowFragment(FullscreenVaryings in [[stage_in]], depth2d<float> shadowMap [[texture(0)]]) {
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    float2 middle = floor(in.position.xy) * 4 + 2, scale = 1 / float2(shadowMap.get_width(), shadowMap.get_height());
    float lowest = 1;
    for (int index = 0; index < 4; index++) {
        float4 four = shadowMap.gather(nearest, (middle + float2(index & 1 ? 1 : -1, index & 2 ? 1 : -1)) * scale);
        lowest = min(lowest, min(min(four.x, four.y), min(four.z, four.w)));
    }
    return lowest;
}

/// Where the copies of the distances lie: every second pixel at the left, every fourth to its right and every eighth below that.
static uint2 copyStart(uint level, uint2 size) { return level == 1 ? 0 : uint2((size.x + 1) / 2, level == 2 ? 0 : (size.y + 3) / 4); }

/// Smaller copies of the distances. Places that are far apart are close together there, which is much faster to read.
fragment float copiesFragment(FullscreenVaryings in [[stage_in]], texture2d<float> distanceMap [[texture(0)]]) {
    uint2 pixel = uint2(in.position.xy), size = uint2(distanceMap.get_width(), distanceMap.get_height());
    uint level = pixel.x < (size.x + 1) / 2 ? 1 : pixel.y < (size.y + 3) / 4 ? 2 : 3;
    uint2 source = (pixel - copyStart(level, size)) << level;
    return any(source >= size) ? 0 : distanceMap.read(source).x;
}

/// How open every visible place is, and how much sun it gets. The surface goes along, so that the blur has everything at hand.
fragment uint2 occlusionFragment(FullscreenVaryings in [[stage_in]],
                                 constant View &view [[buffer(0)]],
                                 constant Light &light [[buffer(1)]],
                                 texture2d<float> distanceMap [[texture(0)]],
                                 texture2d<uint> facingMap [[texture(1)]],
                                 texture2d<float> copies [[texture(2)]],
                                 depth2d<float> shadowMap [[texture(3)]],
                                 texture2d<float> lowMap [[texture(4)]]) {
    uint2 pixel = uint2(in.position.xy);
    uint surface = facingMap.read(pixel).x;
    if (surface == 0) return 0;
    float distance = distanceMap.read(pixel).x;
    float3 normal = normalOf(surface), place = seenAt(view, in.position.xy, distance);

    // Sixteen neighbors look in different directions. The blur that follows brings their answers together.
    float turn = spread(pixel), jitter = spread(uint2(3 - (pixel.y & 3), pixel.x));
    float unit = unitsPerPixel(view, distance), reach = min(light.occlusionRadius / unit, view.farthest);
    float closed = 0;
    if (reach > 1.5) {
        const uint steps = isFine ? 6 : 4;
        bool isWide = reach > 48;
        uint2 size = uint2(view.size);
        float limit = 1 / (reach * unit * reach * unit), angle = turn * M_PI_2_F;
        float2 along = float2(cos(angle), sin(angle));
        for (int direction = 0; direction < 4; direction++) {
            float highest = 0;
            for (uint step = 0; step < steps; step++) {
                float share = (step + jitter) / steps;
                float2 at = in.position.xy + along * max(share * share * reach, step + 1.0);
                if (any(at < 0) || any(at >= view.size)) break;
                uint level = isWide ? (isFine ? step / 2 : step) : 0;
                uint2 texel = uint2(at) >> level;
                float other = level == 0 ? distanceMap.read(texel).x : copies.read(copyStart(level, size) + texel).x;
                if (other == 0) continue;
                float3 offset = seenAt(view, float2(texel << level) + 0.5, other) - place;
                float squared = dot(offset, offset) + 1e-8;
                highest = max(highest, (dot(offset, normal) * rsqrt(squared) - 0.04) * saturate(1 - squared * limit));
            }
            closed += highest * sqrt(highest);
            along = float2(-along.y, along.x);
        }
        closed /= 4;
    }
    float sun = 1;
    if (light.shadowStrength > 0) {
        float3 spot = view.camera[3].xyz + fromCamera(view, place);
        sun = mix(1.0, sunlight(spot, fromCamera(view, normal), turn * 2 * M_PI_F, light, shadowMap, lowMap), 0.92 * light.shadowStrength);
    }
    // Seven bits for how open it is, eight for the sun, one for the ground and two times eight for the direction.
    float open = (1 - closed) * (1 - closed);
    uint2 flat = uint2(round(folded(normal) * 255));
    return uint2(as_type<uint>(distance), max(uint(round(open * 127)), 1u) << 25 | uint(round(sun * 255)) << 17 | uint(isGround(surface)) << 16 | flat.x << 8 | flat.y);
}

/// Averages sixteen neighbors on the same surface, so that nothing of the pattern above remains. The blue part of the
/// result says whether all of them were on it.
fragment half4 smoothFragment(FullscreenVaryings in [[stage_in]],
                              constant View &view [[buffer(0)]],
                              texture2d<uint> occlusionMap [[texture(0)]],
                              texture2d<uint> facingMap [[texture(1)]]) {
    int2 pixel = int2(in.position.xy), last = int2(view.size) - 1;
    uint2 own = occlusionMap.read(uint2(pixel)).xy;
    if (own.y == 0) return half4(1, 1, 0, 1);
    float distance = as_type<float>(own.x);
    float3 normal = normalOf(facingMap.read(uint2(pixel)).x);
    Plane plane = Plane(view, seenAt(view, in.position.xy, distance), normal);
    float limit = 1 / (0.004 + unitsPerPixel(view, distance));
    int2 facing = int2(own.y >> 8 & 0xFF, own.y & 0xFF);
    half2 sum = 0;
    half total = 0;
    for (int y = -2; y < 2; y++) {
        for (int x = -2; x < 2; x++) {
            int2 other = clamp(pixel + int2(x, y), int2(0), last);
            uint2 found = occlusionMap.read(uint2(other)).xy;
            int2 turned = abs(int2(found.y >> 8 & 0xFF, found.y & 0xFF) - facing);
            if (found.y == 0 || ((found.y ^ own.y) & 0x10000) != 0 || max(turned.x, turned.y) > 5) continue;
            float above = plane.above(view, other.x + 0.5, other.y + 0.5, as_type<float>(found.x)).x;
            half weight = half(saturate(1.5 - abs(above) * limit));
            sum += half2(half(found.y >> 25) / 127, half(found.y >> 17 & 0xFF) / 255) * weight;
            total += weight;
        }
    }
    // The own pixel always counts, so this never divides by zero.
    return half4(sum / total, total > 15.5h ? 1 : 0, 1);
}

/// One direction of a wide blur.
fragment half4 blurFragment(FullscreenVaryings in [[stage_in]], constant float4 &step [[buffer(0)]], texture2d<half> source [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge, coord::pixel);
    half4 sum = 0;
    half total = 0;
    // Every sample lies between two pixels and covers both.
    for (int index = -6; index <= 6; index++) {
        half weight = half(exp(-index * index / 12.5));
        sum += source.sample(linearSampler, in.position.xy + step.xy * (index * 2 + 0.5)) * weight;
        total += weight;
    }
    return sum / total;
}
