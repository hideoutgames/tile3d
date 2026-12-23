#include "../Canvas/Scene.h"

// MARK: Lamps

/// Something that shines, as a single light.
struct Lamp {
    /// Its middle, and the square of how wide it is.
    float4 place;
    /// How much light it gives off, and one divided by the square of its reach.
    float4 power;
    /// Where the light goes. The shorter this is, the more of it goes everywhere. Then how much of the floor the lamp can see.
    float4 facing;
};

struct LampVaryings {
    float4 position [[position]];
    uint number [[flat]];
};

/// Covers the part of the image that a lamp can reach.
vertex LampVaryings lampVertex(uint id [[vertex_id]], uint number [[instance_id]], const device Lamp *lamps [[buffer(0)]], constant float4x4 &matrix [[buffer(1)]]) {
    constexpr float2 corners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };
    Lamp lamp = lamps[number];
    float reach = rsqrt(lamp.power.w);
    float2 low = 1, high = -1;
    for (int corner = 0; corner < 8; corner++) {
        float3 offset = float3(corner & 1 ? reach : -reach, corner & 2 ? reach : -reach, corner & 4 ? reach : -reach);
        float4 at = matrix * float4(lamp.place.xyz + offset, 1);
        // Around the viewer, it can reach everything.
        bool isBehind = at.w < 0.01;
        low = isBehind ? -1 : min(low, at.xy / at.w);
        high = isBehind ? 1 : max(high, at.xy / at.w);
        if (isBehind) break;
    }
    return { float4(clamp(mix(low, high, corners[id]), -1.0, 1.0), 0, 1), number };
}

/// The light of one lamp at every visible place. All lamps add up.
fragment half4 lampFragment(LampVaryings in [[stage_in]],
                            constant View &view [[buffer(0)]],
                            const device Lamp *lamps [[buffer(1)]],
                            texture2d<float> distanceMap [[texture(0)]],
                            texture2d<uint> facingMap [[texture(1)]]) {
    uint2 pixel = uint2(in.position.xy);
    uint surface = facingMap.read(pixel).x;
    if (surface == 0) return 0;
    Lamp lamp = lamps[in.number];
    float3 place = view.camera[3].xyz + fromCamera(view, seenAt(view, in.position.xy, distanceMap.read(pixel).x)), way = lamp.place.xyz - place;
    float squared = dot(way, way), share = squared * lamp.power.w;
    if (share >= 1) return 0;
    way *= rsqrt(squared + 1e-6);
    // A lamp is no point, so light reaches a little around the horizon close to it.
    float slope = dot(fromCamera(view, normalOf(surface)), way), soft = lamp.place.w / (squared + lamp.place.w) * 0.35;
    float received = saturate((slope + soft) / (1 + soft));
    float sent = max(-dot(way, lamp.facing.xyz), 0.0) + 0.3 * (1 - length(lamp.facing.xyz));
    float end = 1 - share * share;
    if (isGround(surface)) sent *= lamp.facing.w;
    return half4(half3(lamp.power.rgb * (received * sent * end * end / (squared + lamp.place.w))), 0);
}

// MARK: Halo

/// Half the size, with every pixel twice as wide as before.
fragment half4 haloDownFragment(FullscreenVaryings in [[stage_in]], constant float2 &size [[buffer(0)]], texture2d<half> source [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 at = in.position.xy / size, step = 1 / float2(source.get_width(), source.get_height());
    half4 sum = source.sample(smooth, at) * 4;
    sum += source.sample(smooth, at + step * float2(-1, -1)) + source.sample(smooth, at + step * float2(1, -1));
    sum += source.sample(smooth, at + step * float2(-1, 1)) + source.sample(smooth, at + step * float2(1, 1));
    return sum / 8;
}

struct HaloStep {
    float2 size;
    /// How much of its own light a size adds to what comes from the smaller ones, and how much of theirs it keeps.
    float own;
    float rest;
};

/// Back to twice the size, together with the light that is only this wide.
fragment half4 haloUpFragment(FullscreenVaryings in [[stage_in]], constant HaloStep &halo [[buffer(0)]], texture2d<half> wide [[texture(0)]], texture2d<half> source [[texture(1)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 at = in.position.xy / halo.size, step = 1 / float2(wide.get_width(), wide.get_height());
    half4 sum = wide.sample(smooth, at + step * float2(-1, 0)) + wide.sample(smooth, at + step * float2(1, 0));
    sum += wide.sample(smooth, at + step * float2(0, -1)) + wide.sample(smooth, at + step * float2(0, 1));
    sum += (wide.sample(smooth, at + step * float2(-0.5, -0.5)) + wide.sample(smooth, at + step * float2(0.5, -0.5))
          + wide.sample(smooth, at + step * float2(-0.5, 0.5)) + wide.sample(smooth, at + step * float2(0.5, 0.5))) * 2;
    half4 result = sum / 12 * half(halo.rest);
    return halo.own > 0 ? result + source.sample(smooth, at) * half(halo.own) : result;
}

/// Turns light into a color on screen. Unlike a plain power, this ends softly where there is almost no light left.
static half3 onScreen(half3 light) { return select(light * 12.92h, 1.055h * pow(light, 1 / 2.4h) - 0.055h, light > 0.0031h); }

struct HaloUniforms {
    float2 size;
    float strength;
    /// Draws this many flat tones with a pattern in between when above zero.
    float tones;
};

/// The light in the air, on top of the finished image. It covers what is behind it only as far as it is bright.
fragment half4 haloFragment(FullscreenVaryings in [[stage_in]], constant HaloUniforms &halo [[buffer(0)]], texture2d<half> map [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    half3 light = onScreen(map.sample(smooth, in.position.xy / halo.size).rgb * half(halo.strength));
    half bright = max(light.r, max(light.g, light.b)), noise = half(spread(uint2(in.position.xy)));
    // Around a lamp the halo stays strong, but on the lamp itself it must not wash out the colors.
    half soft = 1 / (1 + 1.6h * bright);
    light *= soft;
    bright *= soft;
    if (halo.tones > 0) {
        half shown = floor(max(bright * half(halo.tones) - 0.5h, 0.0h) + noise) / half(halo.tones);
        light *= shown / max(bright, 0.001h);
        bright = shown;
    } else if (bright > 0.002h) {
        // Hides the steps between tones that are almost the same.
        light = max(light + (noise - 0.5h) / 255, 0.0h);
    }
    return half4(light, bright);
}
