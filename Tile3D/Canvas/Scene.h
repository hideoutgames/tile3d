#pragma once
#include <metal_stdlib>
using namespace metal;

/// Turns places in an image and their depth back into places in the scene.
struct View {
    /// Linear in x and y from -1 to 1: a constant, a part for x and a part for y.
    float4 origin[3];
    float4 direction[3];
    float2 depthTerms;
    float2 size;
    float isPerspective;
    /// The farthest that anything looks around on this image, in pixels.
    float farthest;
};

static inline float distanceAt(constant View &view, float depth) {
    return view.isPerspective > 0 ? view.depthTerms.x / (depth + view.depthTerms.y) : (view.depthTerms.x - depth) / view.depthTerms.y;
}

static inline float3 rayStart(constant View &view, float2 at) {
    return view.origin[0].xyz + view.origin[1].xyz * at.x + view.origin[2].xyz * at.y;
}

static inline float3 rayDirection(constant View &view, float2 at) {
    return view.direction[0].xyz + view.direction[1].xyz * at.x + view.direction[2].xyz * at.y;
}

static inline float3 placeAt(constant View &view, float2 pixel, float depth) {
    float2 at = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    return rayStart(view, at) + rayDirection(view, at) * distanceAt(view, depth);
}

/// Units in space that one pixel covers at a depth.
static inline float unitsPerPixel(constant View &view, float depth) {
    return view.isPerspective > 0 ? length(view.direction[1].xyz) * 2 / view.size.x * distanceAt(view, depth)
                                  : length(view.origin[1].xyz) * 2 / view.size.x;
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
    /// Limits light to this many tones when above zero.
    float tones;
};

struct FullscreenVaryings {
    float4 position [[position]];
};

/// Sixteen evenly spread values that repeat every four pixels.
static inline float spread(uint2 pixel) {
    constexpr float values[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    return (values[(pixel.y & 3) * 4 + (pixel.x & 3)] + 0.5) / 16;
}

static inline float3 withTones(float3 light, float tones) {
    if (tones <= 0) return light;
    float strength = max(light.g, 0.001);
    return light * (max(round(strength * tones), 1.0) / tones / strength);
}

/// The light that reaches a surface, as a factor for colors on screen.
static inline float3 daylight(float3 normal, constant Light &light, float3 openness, float sun) {
    float sky = normal.y * 0.5 + 0.5;
    float fill = max(dot(normal, light.fill.xyz), 0.0);
    float key = max(dot(normal, light.sun.xyz), 0.0) * sun;
    float3 ambient = float3(0.94, 0.98, 1.08) * (0.22 + 0.24 * sky + 0.16 * fill) * openness;
    // Corners stay readable in bright light, because the openness also weighs a little on the sun.
    float3 direct = float3(1.05, 1.0, 0.93) * 0.70 * key * mix(float3(1), openness, 0.5);
    return min(pow(ambient + direct, 1.0 / 2.2), 1.0);
}
