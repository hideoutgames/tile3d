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

// MARK: Grids

struct GridUniforms {
    float4 origin;
    float4 right;
    float4 up;
    /// The middle of the area that can be seen. The lines themselves never move.
    float4 center;
    /// The place that the grid is seen best at, and the distance from it at which little is left.
    float4 focus;
    float4 lineColor;
    /// Clear where a grid has no axes.
    float4 rightColor;
    float4 upColor;
    /// Fills the grid like a pane of glass, and marks where it meets the floor.
    float4 paneColor;
    float extent;
    float reach;
    /// How long the axes are.
    float axisLength;
    /// Lines per unit for tiles and for the snapping steps in between. Zero hides the steps.
    float tilesPerUnit;
    float stepsPerUnit;
    /// How much shows below the floor.
    float belowFloor;
};

struct GridVaryings {
    float4 position [[position]];
    float3 place;
    float2 cell;
};

vertex GridVaryings gridVertex(uint id [[vertex_id]],
                               constant GridUniforms &grid [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    float2 offset = corners[id] * grid.extent;
    GridVaryings out;
    out.place = grid.center.xyz + grid.right.xyz * offset.x + grid.up.xyz * offset.y;
    out.position = uniforms.viewProjection * float4(out.place, 1);
    // Tiles on the same plane stay in front.
    out.position.z += 0.002 * uniforms.depthUnit;
    float3 local = out.place - grid.origin.xyz;
    out.cell = float2(dot(local, grid.right.xyz), dot(local, grid.up.xyz));
    return out;
}

/// Lines in both directions. Each direction fades on its own before its lines get too close to tell apart.
static float gridLines(float2 cell, float2 change, float width, float2 spacing) {
    float2 distance = abs(fract(cell - 0.5) - 0.5) / change;
    float2 lines = clamp(width * 0.5 + 0.5 - distance, 0.0, min(width, 1.0)) * smoothstep(spacing.x, spacing.y, 1 / change);
    return max(lines.x, lines.y);
}

fragment float4 gridFragment(GridVaryings in [[stage_in]],
                             constant GridUniforms &grid [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]]) {
    float2 across = dfdx(in.cell), down = dfdy(in.cell);
    float rise = fwidth(in.place.y), away = distance(in.place, grid.focus.xyz) / grid.reach;
    float strength = exp(-away * away) * (in.place.y < -1e-4 ? grid.belowFloor : 1);
    if (strength <= 0.01) discard_fragment();

    float2 change = max(sqrt(across * across + down * down), 1e-6);
    float scale = uniforms.lineScale;
    float tiles = grid.tilesPerUnit;
    float lines = 0.55 * gridLines(in.cell * tiles, change * tiles, scale * 0.5, float2(4, 22) * scale);
    lines = max(lines, 0.85 * gridLines(in.cell * tiles / 8, change * tiles / 8, scale * 0.6, float2(4, 22) * scale));
    lines = max(lines, gridLines(in.cell * tiles / 64, change * tiles / 64, scale * 0.6, float2(4, 22) * scale));
    if (grid.stepsPerUnit > tiles) {
        lines = max(lines, 0.16 * gridLines(in.cell * grid.stepsPerUnit, change * grid.stepsPerUnit, scale * 0.5, float2(9, 26) * scale));
    }
    float4 color = float4(grid.lineColor.rgb, grid.lineColor.a * lines);

    // The axes show where the middle is, and leave the rest to the grid.
    float2 length = in.cell.yx / grid.axisLength;
    float2 axis = saturate(scale * 0.5 + 0.5 - abs(in.cell) / change) * exp(-length * length);
    if (grid.rightColor.a > 0) color = mix(color, grid.rightColor, axis.y);
    if (grid.upColor.a > 0) color = mix(color, grid.upColor, axis.x);
    if (grid.paneColor.a > 0) {
        if (rise > 1e-6) color.a = max(color.a, grid.lineColor.a * 0.9 * saturate(scale * 0.5 + 0.5 - abs(in.place.y) / rise));
        color.a += grid.paneColor.a * (1 - color.a);
    }

    color.a *= strength;
    if (color.a <= 0.002) discard_fragment();
    return float4(color.rgb, 1) * color.a;
}
