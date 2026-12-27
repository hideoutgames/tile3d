#include "Scene.h"

// MARK: Flat triangles

struct SolidVertex {
    float3 position;
    float4 color;
};

struct SolidVaryings {
    float4 position [[position]];
    float4 color;
};

vertex SolidVaryings solidVertex(uint id [[vertex_id]],
                                 const device SolidVertex *vertices [[buffer(0)]],
                                 constant Uniforms &uniforms [[buffer(1)]]) {
    SolidVaryings out;
    out.position = uniforms.viewProjection * float4(vertices[id].position, 1);
    out.position.z -= 0.002 * uniforms.depthUnit;
    out.color = vertices[id].color;
    return out;
}

fragment float4 solidFragment(SolidVaryings in [[stage_in]]) { return float4(in.color.rgb, 1) * in.color.a; }

// MARK: Lines with round caps, sized in screen points

struct LineInstance {
    float3 start;
    float3 end;
    float4 color;
    float width;
    /// Another line ends here and has already drawn the round end.
    int continues;
};

struct LineVaryings {
    float4 position [[position]];
    float4 color;
    float2 pixel [[center_no_perspective]];
    float2 start [[flat]];
    float2 end [[flat]];
    float radius [[flat]];
    float softness [[flat]];
    int continues [[flat]];
};

/// A dark rim keeps bright lines visible on bright tiles, and a bright rim helps dark lines.
static float4 rim(float4 color, float strength) {
    float brightness = dot(color.rgb, float3(0.3, 0.59, 0.11));
    return float4(float3(brightness < 0.25 ? 1 : 0), color.a * strength);
}

vertex LineVaryings lineVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                               const device LineInstance *lines [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]],
                               constant int &isRim [[buffer(2)]]) {
    LineInstance line = lines[instance];
    float4 a = uniforms.viewProjection * float4(line.start, 1);
    float4 b = uniforms.viewProjection * float4(line.end, 1);
    const float nearLimit = 0.001;
    if ((a.w < nearLimit && b.w < nearLimit) || (isRim != 0 && line.width < 1.5)) {
        LineVaryings hidden = {};
        hidden.position = float4(2, 2, 2, 1);
        return hidden;
    }
    if (a.w < nearLimit) a = mix(b, a, (b.w - nearLimit) / (b.w - a.w));
    if (b.w < nearLimit) b = mix(a, b, (a.w - nearLimit) / (a.w - b.w));

    float2 halfView = uniforms.viewport * 0.5;
    float2 pa = a.xy / a.w * halfView, pb = b.xy / b.w * halfView;
    float2 along = pb - pa;
    float span = length(along);
    along = span > 0.0001 ? along / span : float2(1, 0);
    float2 across = float2(-along.y, along.x);
    float radius = (line.width * 0.5 + (isRim != 0 ? 1.0 : 0.0)) * uniforms.lineScale;
    float softness = isRim != 0 ? uniforms.lineScale : 0.5;
    float reach = radius + softness + 0.5;

    bool atEnd = (id == 1 || id == 3 || id == 4);
    float side = (id == 0 || id == 1 || id == 3) ? -1.0 : 1.0;
    // Corner order: 0 start left, 1 end left, 2 start right, 3 end left, 4 end right, 5 start right.
    float2 pixel = (atEnd ? pb + along * reach : pa - along * reach) + across * side * reach;
    float4 anchor = atEnd ? b : a;

    LineVaryings out;
    out.position = float4(pixel / halfView * anchor.w, anchor.z - 0.004 * uniforms.depthUnit, anchor.w);
    out.color = isRim != 0 ? rim(line.color, 0.3) : line.color;
    out.pixel = pixel;
    out.start = pa;
    out.end = pb;
    out.radius = radius;
    out.softness = softness;
    out.continues = line.continues;
    return out;
}

fragment float4 lineFragment(LineVaryings in [[stage_in]]) {
    float2 along = in.end - in.start;
    float t = saturate(dot(in.pixel - in.start, along) / max(dot(along, along), 0.0001));
    float distance = length(in.pixel - (in.start + along * t));
    float coverage = saturate((in.radius - distance) / (2 * in.softness) + 0.5);
    // Two see through lines that meet would show their round ends twice.
    if (in.continues != 0) coverage *= 1 - saturate((in.radius - length(in.pixel - in.start)) / (2 * in.softness) + 0.5);
    if (coverage <= 0) discard_fragment();
    return float4(in.color.rgb, 1) * (in.color.a * coverage);
}

// MARK: Small numbers, sized in screen points

struct DigitInstance {
    float3 corner;
    float3 right;
    float3 down;
    float4 color;
    float2 place;
    float2 size;
    float2 least;
    int picture;
};

struct DigitUniforms {
    /// What the picture of a digit measures in points, and how many of them stand in a row.
    float2 size;
    float count;
    int isRim;
};

struct DigitVaryings {
    float4 position [[position]];
    float4 color;
    float2 place;
    int isRim [[flat]];
};

vertex DigitVaryings digitVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                 const device DigitInstance *digits [[buffer(0)]],
                                 constant Uniforms &uniforms [[buffer(1)]],
                                 constant DigitUniforms &pictures [[buffer(2)]]) {
    constexpr float2 corners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };
    DigitInstance digit = digits[instance];
    float4 at = uniforms.viewProjection * float4(digit.corner, 1);
    float2 halfView = uniforms.viewport * 0.5;
    float2 right = (uniforms.viewProjection * float4(digit.right, 0)).xy * halfView / at.w;
    float2 down = (uniforms.viewProjection * float4(digit.down, 0)).xy * halfView / at.w;
    float2 room = float2(length(right), length(down)) / uniforms.lineScale;
    // Something thin needs as much room from the side as from above, so that all numbers around a corner come and go together.
    float2 needed = float2(max(digit.size.x, digit.size.y), digit.size.y) + 5;
    float2 fit = room / max(needed, digit.least);
    float closeness = saturate((min(fit.x, fit.y) - 1) * 6);
    if (at.w < 0.001 || closeness <= 0) {
        DigitVaryings hidden = {};
        hidden.position = float4(2, 2, 2, 1);
        return hidden;
    }
    // It keeps clear of the lines around it, and stands in the middle of anything thin.
    float2 inset = min((room - digit.size) * 0.5, float2(4.5, 5));
    float2 place = inset + digit.place + corners[id] * pictures.size;
    float2 pixel = right / room.x * place.x + down / room.y * place.y;
    DigitVaryings out;
    out.position = float4(at.xy + pixel / halfView * at.w, at.z - 0.006 * uniforms.depthUnit, at.w);
    out.color = pictures.isRim != 0 ? rim(digit.color, 0.55) : digit.color;
    out.color.a *= closeness;
    out.place = float2((digit.picture + corners[id].x) / pictures.count, corners[id].y);
    out.isRim = pictures.isRim;
    return out;
}

fragment float4 digitFragment(DigitVaryings in [[stage_in]], texture2d<float> pictures [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_zero);
    float2 found = pictures.sample(smooth, in.place).rg;
    float coverage = in.isRim != 0 ? found.g : found.r;
    if (coverage <= 0) discard_fragment();
    return float4(in.color.rgb, 1) * (in.color.a * coverage);
}

// MARK: Round points, sized in screen points

struct PointInstance {
    float3 position;
    float4 color;
    float4 border;
    float size;
    float borderWidth;
};

struct PointVaryings {
    float4 position [[position]];
    float4 color;
    float4 border;
    float2 pixel [[center_no_perspective]];
    float radius [[flat]];
    float borderWidth [[flat]];
    float shade [[flat]];
};

vertex PointVaryings pointVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                 const device PointInstance *points [[buffer(0)]],
                                 constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    PointInstance point = points[instance];
    float4 center = uniforms.viewProjection * float4(point.position, 1);
    float radius = point.size * uniforms.lineScale * 0.5;
    float shade = 2.5 * uniforms.lineScale;
    float2 pixel = corners[id] * (radius + shade + 1.0);
    PointVaryings out;
    out.position = center;
    out.position.xy += pixel / (uniforms.viewport * 0.5) * center.w;
    out.position.z -= 0.008 * uniforms.depthUnit;
    out.color = point.color;
    out.border = point.border;
    out.pixel = pixel;
    out.radius = radius;
    out.borderWidth = point.borderWidth * uniforms.lineScale;
    out.shade = shade;
    return out;
}

fragment float4 pointFragment(PointVaryings in [[stage_in]]) {
    float distance = length(in.pixel);
    float coverage = saturate(in.radius - distance + 0.5);
    float inside = saturate(in.radius - in.borderWidth - distance + 0.5);
    float4 color = in.borderWidth > 0 ? mix(in.border, in.color, inside) : in.color;
    float4 dot = float4(color.rgb, 1) * color.a * coverage;
    // A soft shadow lifts handles off the tiles below them.
    float around = saturate(1 - (distance - in.radius) / in.shade);
    float strength = in.borderWidth > 0 ? in.border.a : in.color.a;
    float shadow = around * around * 0.28 * strength * (1 - coverage);
    float4 out = dot + float4(0, 0, 0, shadow);
    if (out.a <= 0.002) discard_fragment();
    return out;
}
