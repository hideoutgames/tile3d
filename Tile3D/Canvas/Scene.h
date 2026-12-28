#pragma once
#include <metal_stdlib>
using namespace metal;

/// Turns pixels and their distance into places the way the camera sees them: to the right, up and toward the viewer.
struct View {
    /// The directions of the camera and its place, which turn what it sees back into places in the scene.
    float4x4 camera;
    /// The ray of the upper left corner, and what every pixel to the right and down adds.
    float4 ray;
    /// How far rays are apart everywhere, and for every unit of distance.
    float2 spread;
    float2 size;
    /// The farthest that anything looks around on this image, in pixels.
    float farthest;
};

static inline float3 seenAt(constant View &view, float2 pixel, float distance) {
    return float3((view.ray.xy + view.ray.zw * pixel) * (view.spread.x + view.spread.y * distance), -distance);
}

static inline float unitsPerPixel(constant View &view, float distance) { return view.ray.z * (view.spread.x + view.spread.y * distance); }

static inline float3 fromCamera(constant View &view, float3 direction) { return (view.camera * float4(direction, 0)).xyz; }

static inline float3 toCamera(constant View &view, float3 direction) {
    return float3(dot(direction, view.camera[0].xyz), dot(direction, view.camera[1].xyz), dot(direction, view.camera[2].xyz));
}

static inline float3 seen(constant View &view, float3 place) { return toCamera(view, place - view.camera[3].xyz); }

/// The direction of a surface that covers several pixels, on the side that can be seen.
static inline float3 facing(constant View &view, float3 seen, float3 across, float3 down) {
    float3 normal = normalize(cross(across, down));
    return dot(normal, view.spread.y > 0 ? seen : float3(0, 0, -1)) > 0 ? -normal : normal;
}

struct Light {
    /// Points toward the sun.
    float4 sun;
    float4 fill;
    /// The directions of the shadow map in space, divided by the length that the map covers.
    float4 shadowRight;
    float4 shadowDown;
    /// The corner where the shadow map begins, and the depth that it covers.
    float4 shadowOrigin;
    /// The middle of the ground, and half the length that the contact map covers.
    float4 contact;
    /// Units in space per shadow map pixel.
    float shadowTexel;
    /// How quickly shadows get soft with distance.
    float softness;
    /// 0 without shadows, 1 with full ones.
    float shadowStrength;
    float occlusionRadius;
};

/// The air between the viewer and far places. Only finished pictures have any.
struct Fog {
    /// The distance where it begins, one divided by how far it is from there to the end of the model, and how thick it is. The last number
    /// is 1 when far places vanish, because there is nothing behind them that they could turn into.
    float4 range;
    /// Its color at the top and at the bottom of this image.
    float4 top;
    float4 bottom;
};

struct Uniforms {
    float4x4 viewProjection;
    View view;
    Light light;
    /// Where this image lies in the occlusion map, in pixels: offset, then scale.
    float4 occlusionArea;
    float2 viewport;
    float lineScale;
    float lighting;
    /// Moves something toward the viewer by a share of its distance, when multiplied with that share.
    float depthUnit;
    /// How quickly depth changes, see `OrbitCamera`.
    float depthRate;
    /// Limits light to this many tones when above zero.
    float tones;
    /// From 0 by day to 1 at night.
    float night;
    /// Whether anything shines by itself, so that the map of its light has to be read.
    float hasLamps;
    Fog fog;
};

struct FullscreenVaryings {
    float4 position [[position]];
};

/// One of the six corners that cover the part of an image that something with this reach can get to.
static inline float4 reached(uint id, float3 middle, float reach, constant float4x4 &matrix) {
    constexpr float2 corners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };
    float2 low = 1, high = -1;
    for (int corner = 0; corner < 8; corner++) {
        float3 offset = float3(corner & 1 ? reach : -reach, corner & 2 ? reach : -reach, corner & 4 ? reach : -reach);
        float4 at = matrix * float4(middle + offset, 1);
        // Around the viewer, it can reach everything.
        bool isBehind = at.w < 0.01;
        low = isBehind ? -1 : min(low, at.xy / at.w);
        high = isBehind ? 1 : max(high, at.xy / at.w);
        if (isBehind) break;
    }
    return float4(clamp(mix(low, high, corners[id]), -1.0, 1.0), 0, 1);
}

// MARK: Pictures

/// Turns depth back into a distance from the viewer.
struct Lens {
    float4 parts;
};

static inline float away(float depth, constant Lens &lens) { return (lens.parts.x + lens.parts.y * depth) / (lens.parts.z + lens.parts.w * depth); }

struct OutlineUniforms {
    float4 color;
    /// The size of the whole picture, and where this image begins in it.
    float2 size;
    float2 origin;
    /// In pixels of the distance map.
    float width;
};

/// How much of a pixel the outline covers, and how far away the part of the model is that it belongs to.
static inline float2 outlined(float2 pixel, constant OutlineUniforms &outline, texture2d<float> distances) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float3 distance = distances.sample(linearSampler, (pixel + outline.origin) / outline.size).xyz;
    float perPixel = distances.get_width() / outline.size.x;
    return float2(saturate((outline.width - distance.x) / max(perPixel, 0.5) + 0.5) * saturate(3 - distance.y), distance.z);
}

/// Sixteen evenly spread values that repeat every four pixels.
static inline float spread(uint2 pixel) {
    constexpr float values[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    return (values[(pixel.y & 3) * 4 + (pixel.x & 3)] + 0.5) / 16;
}

// MARK: Fog

/// How much of a place is lost at this distance.
static inline float lost(float distance, constant Fog &fog, float tones) {
    float way = max((distance - fog.range.x) * fog.range.y, 0.0) * fog.range.z, share = 1 - exp(-way * way);
    return tones > 0 ? round(share * tones) / tones : share;
}

/// Something that is partly lost. The color is multiplied with its alpha, and `height` goes from 0 at the top of the image to 1.
static inline half4 mixedWithFog(half4 color, half share, float height, constant Fog &fog) {
    if (fog.range.w > 0) return color * (1 - share);
    return half4(mix(color.rgb, half3(mix(fog.top.rgb, fog.bottom.rgb, height)) * color.a, share), color.a);
}

/// Something at a place in the fog.
static inline half4 inFog(half4 color, float distance, float height, constant Fog &fog, float tones) {
    return fog.range.z <= 0 ? color : mixedWithFog(color, half(lost(distance, fog, tones)), height, fog);
}

/// The outline around a part of the model at a place in the fog. It stays clear for as long as that part can be seen, and only goes away
/// together with what is nearly lost.
static inline half4 outlineInFog(half4 color, float distance, float height, constant Fog &fog) {
    return fog.range.z <= 0 ? color : mixedWithFog(color, half(smoothstep(0.7, 1.0, lost(distance, fog, 0))), height, fog);
}

// MARK: Surfaces

/// Folds a direction into two numbers from 0 to 1.
///
/// Directions that are close to each other always get numbers that are close to each other, except for those that point straight away
/// from the viewer, which nobody ever sees. A seam anywhere else would make shadows flicker, because rounding decides on its side.
static inline float2 folded(float3 direction) { return direction.xy * rsqrt(max(8 + 8 * direction.z, 1e-6)) + 0.5; }

static inline float3 unfolded(float2 flat) {
    flat = flat * 4 - 2;
    float squared = dot(flat, flat);
    return float3(flat * sqrt(max(1 - squared / 4, 0.0)), 1 - squared / 2);
}

/// What a pixel of the surface maps shows. The distance comes first, because many places need nothing else.
/// Where nothing is, both are zero.
struct Surface {
    float distance [[color(0)]];
    /// The direction of the surface, and what light sees there instead when it is smooth.
    uint2 facing [[color(1)]];
};

/// The direction of a surface and whether it is the ground, in one number.
static inline uint packedFacing(float3 normal, bool isGround) {
    uint2 flat = uint2(round(folded(normal) * 32767));
    return 0x80000000 | (isGround ? 0x40000000 : 0) | flat.x << 15 | flat.y;
}

static inline bool isGround(uint facing) { return (facing & 0x40000000) != 0; }
static inline float3 normalOf(uint facing) { return unfolded(float2(facing >> 15 & 0x7FFF, facing & 0x7FFF) / 32767); }

/// The direction of something round that smooth tiles stand for, and how far it is above them, in one number.
static inline uint packedCurve(float3 normal, float rise) {
    uint2 flat = uint2(round(folded(normal) * 2047));
    // Half a number is enough for the rise, without its sign and the last five bits.
    return uint(as_type<ushort>(half(rise)) >> 5) << 22 | flat.x << 11 | flat.y;
}

/// The direction of a surface for light, and the place where it gets there.
///
/// Tiles that are turned away from a light shade themselves. Something round does not end as suddenly, so the light has to go by that and not by
/// the tiles.
static inline float3 lit(uint2 facing, thread float3 &place) {
    if (facing.y == 0) return normalOf(facing.x);
    float3 normal = unfolded(float2(facing.y >> 11 & 0x7FF, facing.y & 0x7FF) / 2047);
    place += normal * float(as_type<half>(ushort(facing.y >> 22 << 5)));
    return normal;
}

/// Tells how far places are from a surface, for many pixels at once.
struct Plane {
    /// What every pixel to the right and down adds, and where that starts.
    float3 rise;
    float slant;
    float level;

    Plane(constant View &view, float3 seen, float3 normal)
        : rise(float3(view.ray.zw * normal.xy, dot(view.ray.xy, normal.xy))), slant(normal.z), level(dot(seen, normal)) {}

    float4 above(constant View &view, float4 x, float4 y, float4 distance) const {
        return (rise.x * x + rise.y * y + rise.z) * (view.spread.x + view.spread.y * distance) - slant * distance - level;
    }
};

// MARK: Sun

/// Averages a circle of the shadow map. Every pixel turns the circle a little, and blurring evens that out.
///
/// The low map has the highest point of every sixteen pixels of the shadow map. Nothing on it that is in the way means full sun, which is -1 here.
static inline float sunlight(float3 place, float3 normal, float turn, bool isFine, constant Light &light, depth2d<float> shadowMap, texture2d<float> lowMap) {
    // Evenly spread places in a circle.
    constexpr float2 few[8] = {
        {0.250, 0.000}, {-0.319, 0.292}, {0.049, -0.557}, {0.402, 0.524}, {-0.739, -0.131}, {0.700, -0.445}, {-0.234, 0.870}, {-0.446, -0.859}
    };
    constexpr float2 many[16] = {
        {0.177, 0.000}, {-0.226, 0.207}, {0.035, -0.394}, {0.285, 0.371},
        {-0.522, -0.092}, {0.495, -0.315}, {-0.165, 0.616}, {-0.316, -0.608},
        {0.685, 0.250}, {-0.712, 0.294}, {0.343, -0.734}, {0.254, 0.809},
        {-0.765, -0.443}, {0.897, -0.197}, {-0.548, 0.779}, {-0.126, -0.976}
    };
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
    for (int index = -2; index < count; index += 2) {
        // Four pixels at once. The first ones are right here, so that nothing thin gets lost between the others.
        float2 step = index < 0 ? float2(0) : search * (isFine ? many[index] : few[index]);
        float4 found = lowMap.gather(nearest, at + step);
        float4 blocks = select(float4(0), float4(1), found < depth + dot(step, tilt) - lowSlack);
        blockers += dot(blocks, 1);
        blockerDepth += dot(blocks, found);
    }
    if (blockers == 0) return -1;
    float gap = max(depth - blockerDepth / blockers, 0.0) * range;
    float2x2 radius = spin * (clamp(gap * light.softness, light.shadowTexel * 1.5, widest) / mapLength);
    float sum = 0;
    for (int index = 0; index < count; index++) {
        float2 step = radius * (isFine ? many[index] : few[index]);
        sum += shadowMap.sample_compare(compare, at + step, saturate(depth + dot(step, tilt) - slack));
    }
    return sum / count;
}

/// Reads how open a surface is and how much sun it gets, from places on the same surface only. `lamps` is the light of everything that
/// shines close by.
///
/// The shadow at the foot of a wall can be thinner than a pixel of the map, above all in a flat view. The map only knows it here and there, and
/// it would look like a broken line. So next to edges, the sun is looked up once more. `inside` is a place that belongs to the surface for sure,
/// while the middle of the pixel may lie behind something else. `curve` is the direction of something round, if it is that, and how far it is
/// above its tiles.
static inline half2 readOcclusion(float2 pixel, float3 seen, float3 inside, float3 across, float3 down, bool onGround, float4 curve, constant Uniforms &uniforms,
                                  constant View &view, texture2d<half> occlusionMap, texture2d<float> distanceMap, texture2d<uint> facingMap,
                                  texture2d<half> lampMap, depth2d<float> shadowMap, texture2d<float> lowMap, thread half3 &lamps) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge, coord::pixel);
    constexpr sampler exact(filter::nearest, address::clamp_to_edge, coord::pixel);
    float2 at = uniforms.occlusionArea.xy + pixel * uniforms.occlusionArea.zw;
    float2 base = floor(at - 0.5), part = at - 0.5 - base, middle = base + 1;
    // Every pixel of the map stands for its upper left corner, because the blur covers an even number of pixels.
    half4 even = occlusionMap.sample(smooth, at + 0.5), suns = occlusionMap.gather(smooth, middle, int2(0), component::y);
    half range = max(max(suns.x, suns.y), max(suns.z, suns.w)) - min(min(suns.x, suns.y), min(suns.z, suns.w)), doubt = smoothstep(0.03h, 0.12h, range);
    half2 result = even.rg;
    // Most places have nothing but their own surface around them.
    if (even.b > 0.99h) {
        if (uniforms.hasLamps > 0) lamps = lampMap.sample(smooth, at).rgb;
        if (doubt <= 0) return result;
    }
    float3 normal = facing(view, seen, across, down);
    if (even.b <= 0.99h) {
        // The closest four pixels at once, in the order that the graphics chip gives them.
        float2 last = view.size - 1;
        float4 x = clamp(base.x + float4(0, 1, 1, 0), 0.0, last.x) + 0.5, y = clamp(base.y + float4(1, 1, 0, 0), 0.0, last.y) + 0.5;
        float4 share = float4(1 - part.x, part.x, part.x, 1 - part.x) * float4(part.y, part.y, 1 - part.y, 1 - part.y);
        uint4 facings = facingMap.gather(exact, middle);
        float2 flat = folded(normal) * 32767;
        float4 turned = max(abs(float4(facings >> 15 & 0x7FFF) - flat.x), abs(float4(facings & 0x7FFF) - flat.y));
        bool4 same = turned < 500 && facings != 0 && ((facings & 0x40000000) != 0) == onGround;
        float4 away = abs(Plane(view, seen, normal).above(view, x, y, distanceMap.gather(exact, middle)));
        float4 weights = 1e-3 + select(float4(0), share, same) * saturate(1.5 - away / (0.004 + unitsPerPixel(view, -seen.z) * 0.75));
        half4 parts = half4(weights / dot(weights, 1));
        if (uniforms.hasLamps > 0) {
            lamps = half3(dot(lampMap.gather(smooth, middle, int2(0), component::x), parts), dot(lampMap.gather(smooth, middle, int2(0), component::y), parts),
                          dot(lampMap.gather(smooth, middle, int2(0), component::z), parts));
        }
        result = half2(dot(occlusionMap.gather(smooth, middle, int2(0), component::x), parts), dot(suns, parts));
    }
    if (doubt > 0) {
        float3 place = view.camera[3].xyz + fromCamera(view, inside) + curve.xyz * curve.w;
        float exactly = sunlight(place, any(curve.xyz != 0) ? curve.xyz : fromCamera(view, normal), 0, true, uniforms.light, shadowMap, lowMap);
        // At the rim of a soft shadow, a few looks can miss what is in the way. The map has more of them.
        if (exactly < 0) doubt = smoothstep(0.12h, 0.3h, range);
        result.y = mix(result.y, half(mix(1.0, abs(exactly), 0.92 * uniforms.light.shadowStrength)), doubt);
    }
    return result;
}

// MARK: Light

static inline half3 withTones(half3 light, float tones) {
    if (tones <= 0) return light;
    half strength = max(light.g, 0.001h);
    return light * (max(round(strength * half(tones)), 1.0h) / half(tones) / strength);
}

/// The light that reaches a surface, as a factor for colors on screen. At night, the moon stands where the sun was.
static inline half3 daylight(half3 normal, constant Light &light, half3 openness, half sun, half night, half3 lamps) {
    half sky = normal.y * 0.5h + 0.5h;
    half fill = max(dot(normal, half3(light.fill.xyz)), 0.0h);
    half key = max(dot(normal, half3(light.sun.xyz)), 0.0h) * sun;
    half3 ambient = half3(0.94h, 0.98h, 1.08h) * (0.22h + 0.24h * sky + 0.16h * fill) * openness;
    // Corners stay readable in bright light, because the openness also weighs a little on the sun.
    half3 direct = half3(1.05h, 1.0h, 0.93h) * 0.70h * key * (0.5h + 0.5h * openness);
    half3 all = ambient * mix(half3(1), half3(0.068h, 0.1h, 0.185h), night) + direct * mix(half3(1), half3(0.12h, 0.2h, 0.36h), night);
    // Close to a lamp there is more light than a color can take. It keeps its hue when all parts of it give way together.
    lamps *= (0.4h + 0.6h * openness) / (1 + max(lamps.r, max(lamps.g, lamps.b)));
    return min(pow(all + lamps, 1.0h / 2.2h), 1.0h);
}
