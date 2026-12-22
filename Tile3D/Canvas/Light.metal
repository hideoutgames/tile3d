#include "Scene.h"

vertex FullscreenVaryings fullscreenVertex(uint id [[vertex_id]]) {
    return { float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 1, 1) };
}

/// Averages a circle of the shadow map. Every pixel turns the circle a little, and blurring evens that out.
static float sunlight(float3 place, float3 normal, float turn, constant Light &light, depth2d<float> shadowMap) {
    constexpr sampler compare(filter::linear, address::clamp_to_edge, compare_func::less_equal);
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    float slope = dot(normal, light.sun.xyz);
    if (slope <= 0.001) return 0;

    float3 start = place - light.shadowOrigin.xyz;
    float range = light.shadowOrigin.w;
    float2 at = float2(dot(start, light.shadowRight.xyz), dot(start, light.shadowDown.xyz));
    float depth = -dot(start, light.sun.xyz) / range;
    float mapLength = 1 / length(light.shadowRight.xyz);
    // The surface is flat, so its depth is known everywhere in the circle and it never shades itself.
    float2 tilt = float2(dot(normal, light.shadowRight.xyz), dot(normal, light.shadowDown.xyz)) * mapLength * mapLength / (max(slope, 0.08) * range);
    float slack = (light.shadowTexel * (0.6 + 1.2 * sqrt(1 - slope * slope) / max(slope, 0.08)) + 0.002) / range;

    float widest = 1.6;
    float2 circle[12];
    for (int index = 0; index < 12; index++) {
        float angle = index * 2.39996 + turn;
        circle[index] = float2(cos(angle), sin(angle)) * sqrt((index + 0.5) / 12);
    }
    float blockers = 0, blockerDepth = 0;
    float search = min(widest, max(depth, 0.0) * range * light.softness + light.shadowTexel * 2) / mapLength;
    for (int index = 0; index < 12; index++) {
        float2 step = circle[index] * search;
        float found = shadowMap.sample(nearest, at + step);
        if (found < depth + dot(step, tilt) - slack) {
            blockers++;
            blockerDepth += found;
        }
    }
    if (blockers == 0) return 1;
    float gap = max(depth - blockerDepth / blockers, 0.0) * range;
    float radius = clamp(gap * light.softness, light.shadowTexel * 1.5, widest) / mapLength;
    float sum = 0;
    for (int index = 0; index < 12; index++) {
        float2 step = circle[index] * radius;
        sum += shadowMap.sample_compare(compare, at + step, saturate(depth + dot(step, tilt) - slack));
    }
    return sum / 12;
}

/// The ground lies a little behind tiles that touch it, so its depth does not tell where it really is.
static float3 groundAt(constant View &view, float2 pixel, constant Light &light) {
    float2 at = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    float3 start = rayStart(view, at), along = rayDirection(view, at);
    return start + along * ((light.contact.y - start.y) / min(along.y, -1e-5));
}

/// How open every visible place is, and how much sun it gets.
fragment float4 occlusionFragment(FullscreenVaryings in [[stage_in]],
                                  constant View &view [[buffer(0)]],
                                  constant Light &light [[buffer(1)]],
                                  depth2d<float> depthMap [[texture(0)]],
                                  texture2d<float> normalMap [[texture(1)]],
                                  depth2d<float> shadowMap [[texture(2)]]) {
    uint2 pixel = uint2(in.position.xy);
    float depth = depthMap.read(pixel);
    if (depth >= 1) return 1;
    float4 surface = normalMap.read(pixel);
    float3 normal = normalize(surface.xyz * 2 - 1);
    float3 place = surface.a > 0.5 ? placeAt(view, in.position.xy, depth) : groundAt(view, in.position.xy, light);

    // Sixteen neighbors look in different directions. The blur that follows brings their answers together.
    constexpr float pattern[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    uint2 cell = pixel & 3;
    float turn = (pattern[cell.y * 4 + cell.x] + 0.5) / 16;
    float jitter = (pattern[cell.x * 4 + (3 - cell.y)] + 0.5) / 16;

    float unit = unitsPerPixel(view, depth);
    float reach = min(light.occlusionRadius / unit, view.farthest);
    float closed = 0;
    if (reach > 1.5) {
        float radius = reach * unit;
        constexpr int directions = 4, steps = 7;
        for (int direction = 0; direction < directions; direction++) {
            float angle = (direction + turn) * M_PI_2_F;
            float2 along = float2(cos(angle), sin(angle));
            float highest = 0;
            for (int step = 0; step < steps; step++) {
                float share = (step + jitter) / steps;
                float2 at = in.position.xy + along * max(share * share * reach, step + 1.0);
                if (any(at < 0) || any(at >= view.size)) break;
                at = floor(at) + 0.5;
                float found = depthMap.read(uint2(at));
                if (found >= 1) continue;
                float3 offset = placeAt(view, at, found) - place;
                float squared = max(dot(offset, offset), 1e-8);
                float rise = dot(offset, normal) / sqrt(squared) - 0.04;
                highest = max(highest, rise * saturate(1 - squared / (radius * radius)));
            }
            closed += highest * sqrt(highest);
        }
        closed /= directions;
    }
    float sun = light.shadowStrength > 0 ? mix(1.0, sunlight(place, normal, turn * 2 * M_PI_F, light, shadowMap), 0.92 * light.shadowStrength) : 1;
    float open = 1 - closed;
    return float4(open * open, sun, 0, 1);
}

/// Averages neighbors on the same surface. The area matches the pattern above, so nothing of it remains.
fragment float4 smoothFragment(FullscreenVaryings in [[stage_in]],
                               constant View &view [[buffer(0)]],
                               texture2d<float> occlusionMap [[texture(0)]],
                               depth2d<float> depthMap [[texture(1)]],
                               texture2d<float> normalMap [[texture(2)]]) {
    int2 pixel = int2(in.position.xy);
    float depth = depthMap.read(uint2(pixel));
    if (depth >= 1) return 1;
    float3 place = placeAt(view, in.position.xy, depth);
    float4 surface = normalMap.read(uint2(pixel));
    float3 normal = surface.xyz * 2 - 1;
    float allowed = 0.004 + unitsPerPixel(view, depth);
    int2 last = int2(view.size) - 1;
    float2 sum = 0;
    float total = 0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            int2 other = pixel + int2(x, y);
            if (any(other < 0) || any(other > last)) continue;
            float otherDepth = depthMap.read(uint2(other));
            if (otherDepth >= 1) continue;
            float4 otherSurface = normalMap.read(uint2(other));
            if (abs(otherSurface.a - surface.a) > 0.5) continue;
            float3 offset = placeAt(view, float2(other) + 0.5, otherDepth) - place;
            float weight = (abs(x) == 2 ? 0.5 : 1) * (abs(y) == 2 ? 0.5 : 1)
                * saturate(1.5 - abs(dot(offset, normal)) / allowed)
                * saturate(dot(otherSurface.xyz * 2 - 1, normal) * 8 - 7);
            sum += occlusionMap.read(uint2(other)).xy * weight;
            total += weight;
        }
    }
    return total > 0 ? float4(sum / total, 0, 1) : occlusionMap.read(uint2(pixel));
}

/// One direction of a wide blur.
fragment float4 blurFragment(FullscreenVaryings in [[stage_in]], constant float4 &step [[buffer(0)]], texture2d<float> source [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 size = float2(source.get_width(), source.get_height());
    float4 sum = 0;
    float total = 0;
    for (int index = -12; index <= 12; index++) {
        float weight = exp(-index * index / 50.0);
        sum += source.sample(linearSampler, (in.position.xy + step.xy * index) / size) * weight;
        total += weight;
    }
    return sum / total;
}

// MARK: Ground

struct GroundVaryings {
    float4 position [[position]];
    float3 place;
};

static float3 groundCorner(uint id, constant Light &light) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    float2 offset = corners[id] * light.contact.w;
    return light.contact.xyz + float3(offset.x, 0, offset.y);
}

vertex GroundVaryings groundVertex(uint id [[vertex_id]], constant Uniforms &uniforms [[buffer(1)]]) {
    GroundVaryings out;
    out.place = groundCorner(id, uniforms.light);
    out.position = uniforms.viewProjection * float4(out.place, 1);
    // Tiles that lie on the ground stay in front of it.
    out.position.z += 0.003 * uniforms.depthUnit;
    return out;
}

/// The ground as one more surface that hides what is around it. No alpha tells it apart from the model.
fragment float4 groundSurfaceFragment(GroundVaryings in [[stage_in]]) { return float4(0.5, 1, 0.5, 0); }

/// Darkens whatever is behind the ground. Nothing else of the ground shows.
fragment float4 groundFragment(GroundVaryings in [[stage_in]],
                               constant Uniforms &uniforms [[buffer(1)]],
                               constant float4 &tone [[buffer(2)]],
                               constant float &fade [[buffer(4)]],
                               texture2d<float> occlusionMap [[texture(2)]],
                               depth2d<float> depthMap [[texture(3)]],
                               texture2d<float> normalMap [[texture(4)]],
                               texture2d<float> contactMap [[texture(5)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 at = uniforms.occlusionArea.xy + in.position.xy * uniforms.occlusionArea.zw - 0.5;
    float2 base = floor(at), part = at - base;
    int2 last = int2(occlusionMap.get_width(), occlusionMap.get_height()) - 1;
    float2 sum = 0;
    float total = 0;
    for (int index = 0; index < 4; index++) {
        int2 step = int2(index & 1, index >> 1);
        uint2 texel = uint2(clamp(int2(base) + step, int2(0), last));
        bool isGround = depthMap.read(texel) < 1 && normalMap.read(texel).a < 0.5;
        float weight = 1e-4 + (isGround ? (step.x ? part.x : 1 - part.x) * (step.y ? part.y : 1 - part.y) : 0);
        sum += occlusionMap.read(texel).xy * weight;
        total += weight;
    }
    sum /= total;
    float2 offset = (in.place.xz - uniforms.light.contact.xz) / uniforms.light.contact.w;
    float contact = contactMap.sample(linearSampler, offset * 0.5 + 0.5).x;
    float open = sum.x * (1 - 0.55 * contact);
    float3 full = daylight(float3(0, 1, 0), uniforms.light, 1, 1);
    float3 now = withTones(daylight(float3(0, 1, 0), uniforms.light, open, sum.y), uniforms.tones);
    float edge = 1 - smoothstep(0.8, 1.0, length(offset));
    // Pictures without a background must not cut a shadow off at their edge.
    if (fade > 0) {
        float2 inside = min(in.position.xy, uniforms.viewport - in.position.xy) / (uniforms.viewport * fade);
        edge *= smoothstep(0.0, 1.0, min(inside.x, inside.y));
    }
    float dark = saturate(1 - now.y / full.y) * edge * tone.a * uniforms.lighting;
    return float4(tone.rgb, 1) * dark;
}

// MARK: Backdrop

struct Backdrop {
    float4 sky;
    float4 horizon;
    float4 ground;
    /// The middle of the pool of light on the ground, and its size.
    float4 pool;
};

/// Hides the steps between colors that are almost the same.
static float dither(float2 pixel) {
    return (fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) - 0.5) / 255;
}

fragment float4 backdropFragment(FullscreenVaryings in [[stage_in]], constant Uniforms &uniforms [[buffer(1)]], constant Backdrop &backdrop [[buffer(2)]]) {
    float2 at = float2(in.position.x / uniforms.viewport.x * 2 - 1, 1 - in.position.y / uniforms.viewport.y * 2);
    float3 direction = normalize(rayDirection(uniforms.view, at));
    // Without perspective every ray points the same way, so the height on screen takes over.
    float rise = direction.y + (uniforms.view.isPerspective > 0 ? 0 : at.y * 0.3);
    float3 color = mix(backdrop.horizon.rgb, backdrop.sky.rgb, smoothstep(0.0, 0.7, rise));
    color = mix(color, backdrop.ground.rgb, smoothstep(0.0, 0.9, -rise));
    float3 start = rayStart(uniforms.view, at);
    float slope = direction.y;
    if (abs(slope) > 1e-4) {
        float far = (backdrop.pool.y - start.y) / slope;
        if (far > 0 || uniforms.view.isPerspective <= 0) {
            float2 offset = (start + direction * far).xz - backdrop.pool.xz;
            float glow = exp(-dot(offset, offset) / (backdrop.pool.w * backdrop.pool.w));
            color = mix(color, backdrop.horizon.rgb, glow * smoothstep(0.02, 0.35, abs(slope)));
        }
    }
    return float4(color + dither(in.position.xy), 1);
}

struct GradientUniforms {
    float4 top;
    float4 bottom;
    float height;
    /// Draws this many flat tones with a pattern in between when above zero.
    float tones;
};

/// A plain gradient for pictures.
fragment float4 gradientFragment(FullscreenVaryings in [[stage_in]], constant GradientUniforms &gradient [[buffer(0)]]) {
    float share = in.position.y / gradient.height, noise = dither(in.position.xy);
    if (gradient.tones > 0) {
        constexpr float pattern[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
        uint2 cell = uint2(in.position.xy) & 3;
        share = saturate(floor(share * gradient.tones + (pattern[cell.y * 4 + cell.x] + 0.5) / 16) / gradient.tones);
        noise = 0;
    }
    float4 color = mix(gradient.top, gradient.bottom, share);
    return float4(color.rgb + noise * (any(gradient.top != gradient.bottom) ? 1 : 0), 1) * color.a;
}
