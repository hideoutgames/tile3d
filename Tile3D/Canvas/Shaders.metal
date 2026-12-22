#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 viewProjection;
    float4 cameraPosition;
    float4 lightDirection;
    float2 viewport;
    float lineScale;
    float lighting;
    /// Moves something toward the viewer by a share of its distance, when multiplied with that share.
    float depthUnit;
};

struct MeshVertex {
    float3 position;
    float3 normal;
    float2 uv;
    ushort4 joints;
    float4 weights;
    uchar4 tint;
};

struct MeshUniforms {
    float4x4 transform;
    float opacity;
    /// Joint whose weights are shown as a heat map, or -1.
    int weightJoint;
    /// 1 for the back of a face to look slightly darker.
    float backShade;
    float depthBias;
};

struct MeshVaryings {
    float4 position [[position]];
    float3 normal;
    // Edge pixels must not look past the end of their tile, where the next tile on the sheet begins.
    float2 uv [[centroid_perspective]];
    float weight;
    float3 tint;
};

vertex MeshVaryings meshVertex(uint id [[vertex_id]],
                               const device MeshVertex *vertices [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]],
                               constant MeshUniforms &mesh [[buffer(2)]],
                               const device float4x4 *joints [[buffer(3)]]) {
    MeshVertex in = vertices[id];
    float4 position = float4(in.position, 1);
    float4 normal = float4(in.normal, 0);
    float total = in.weights.x + in.weights.y + in.weights.z + in.weights.w;
    if (total > 0) {
        float4x4 skin = joints[in.joints.x] * in.weights.x + joints[in.joints.y] * in.weights.y
                      + joints[in.joints.z] * in.weights.z + joints[in.joints.w] * in.weights.w;
        position = skin * position;
        normal = skin * normal;
    }
    MeshVaryings out;
    out.position = uniforms.viewProjection * (mesh.transform * position);
    out.position.z -= mesh.depthBias * uniforms.depthUnit;
    out.normal = (mesh.transform * normal).xyz;
    out.uv = in.uv;
    out.tint = float3(in.tint.rgb) / 255.0;
    out.weight = 0;
    if (mesh.weightJoint >= 0) {
        for (int slot = 0; slot < 4; slot++) {
            if (in.weights[slot] > 0 && int(in.joints[slot]) == mesh.weightJoint) out.weight += in.weights[slot];
        }
    }
    return out;
}

static float3 heat(float value) {
    float3 cold = float3(0.16, 0.20, 0.44);
    float3 cool = float3(0.10, 0.62, 0.72);
    float3 warm = float3(0.98, 0.78, 0.25);
    float3 hot = float3(0.96, 0.30, 0.22);
    if (value < 0.33) return mix(cold, cool, value / 0.33);
    if (value < 0.66) return mix(cool, warm, (value - 0.33) / 0.33);
    return mix(warm, hot, (value - 0.66) / 0.34);
}

fragment float4 meshFragment(MeshVaryings in [[stage_in]],
                             bool front [[front_facing]],
                             constant Uniforms &uniforms [[buffer(1)]],
                             constant MeshUniforms &mesh [[buffer(2)]],
                             texture2d<float> sheet [[texture(0)]]) {
    constexpr sampler nearestSampler(filter::nearest, address::clamp_to_edge);
    float4 color = sheet.sample(nearestSampler, in.uv);
    if (color.a < 0.02) discard_fragment();
    color.rgb *= in.tint;
    if (mesh.weightJoint >= 0) {
        float gray = dot(color.rgb, float3(0.3, 0.59, 0.11));
        color = float4(heat(in.weight) * (0.75 + 0.25 * gray), 1);
    }
    float3 normal = normalize(in.normal) * (front ? 1.0 : -1.0);
    float sun = dot(normal, normalize(uniforms.lightDirection.xyz)) * 0.5 + 0.5;
    float sky = normal.y * 0.5 + 0.5;
    float shade = mix(1.0, 0.62 + 0.30 * sun + 0.10 * sky, uniforms.lighting);
    if (!front) shade *= 1.0 - mesh.backShade;
    return float4(color.rgb * min(shade, 1.0), color.a * mesh.opacity);
}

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

fragment float4 solidFragment(SolidVaryings in [[stage_in]]) { return in.color; }

// MARK: Lines with round caps, sized in screen points

struct LineInstance {
    float3 start;
    float3 end;
    float4 color;
    float width;
};

struct LineVaryings {
    float4 position [[position]];
    float4 color;
    float2 pixel [[center_no_perspective]];
    float2 start [[flat]];
    float2 end [[flat]];
    float radius [[flat]];
};

vertex LineVaryings lineVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                               const device LineInstance *lines [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]]) {
    LineInstance line = lines[instance];
    float4 a = uniforms.viewProjection * float4(line.start, 1);
    float4 b = uniforms.viewProjection * float4(line.end, 1);
    const float nearLimit = 0.001;
    if (a.w < nearLimit && b.w < nearLimit) {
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
    float radius = line.width * uniforms.lineScale * 0.5;
    float reach = radius + 1.0;

    bool atEnd = (id == 1 || id == 3 || id == 4);
    float side = (id == 0 || id == 1 || id == 3) ? -1.0 : 1.0;
    // Corner order: 0 start left, 1 end left, 2 start right, 3 end left, 4 end right, 5 start right.
    float2 pixel = (atEnd ? pb + along * reach : pa - along * reach) + across * side * reach;
    float4 anchor = atEnd ? b : a;

    LineVaryings out;
    out.position = float4(pixel / halfView * anchor.w, anchor.z - 0.004 * uniforms.depthUnit, anchor.w);
    out.color = line.color;
    out.pixel = pixel;
    out.start = pa;
    out.end = pb;
    out.radius = radius;
    return out;
}

fragment float4 lineFragment(LineVaryings in [[stage_in]]) {
    float2 along = in.end - in.start;
    float t = saturate(dot(in.pixel - in.start, along) / max(dot(along, along), 0.0001));
    float distance = length(in.pixel - (in.start + along * t));
    float coverage = saturate(in.radius - distance + 0.5);
    if (coverage <= 0) discard_fragment();
    return float4(in.color.rgb, in.color.a * coverage);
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
};

vertex PointVaryings pointVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                 const device PointInstance *points [[buffer(0)]],
                                 constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    PointInstance point = points[instance];
    float4 center = uniforms.viewProjection * float4(point.position, 1);
    float radius = point.size * uniforms.lineScale * 0.5;
    float2 pixel = corners[id] * (radius + 1.0);
    PointVaryings out;
    out.position = center;
    out.position.xy += pixel / (uniforms.viewport * 0.5) * center.w;
    out.position.z -= 0.008 * uniforms.depthUnit;
    out.color = point.color;
    out.border = point.border;
    out.pixel = pixel;
    out.radius = radius;
    out.borderWidth = point.borderWidth * uniforms.lineScale;
    return out;
}

fragment float4 pointFragment(PointVaryings in [[stage_in]]) {
    float distance = length(in.pixel);
    float coverage = saturate(in.radius - distance + 0.5);
    if (coverage <= 0) discard_fragment();
    float inside = saturate(in.radius - in.borderWidth - distance + 0.5);
    float4 color = in.borderWidth > 0 ? mix(in.border, in.color, inside) : in.color;
    return float4(color.rgb, color.a * coverage);
}

// MARK: Work plane grid

struct GridUniforms {
    float4 origin;
    float4 right;
    float4 up;
    float4 center;
    float4 lineColor;
    float4 rightColor;
    float4 upColor;
    float extent;
    /// Lines per unit for tiles and for the snapping steps in between. Zero hides the steps.
    float tilesPerUnit;
    float stepsPerUnit;
};

struct GridVaryings {
    float4 position [[position]];
    float2 cell;
    float2 fromCenter;
};

vertex GridVaryings gridVertex(uint id [[vertex_id]],
                               constant GridUniforms &grid [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    float2 offset = corners[id] * grid.extent;
    float3 world = grid.center.xyz + grid.right.xyz * offset.x + grid.up.xyz * offset.y;
    float3 local = world - grid.origin.xyz;
    GridVaryings out;
    out.position = uniforms.viewProjection * float4(world, 1);
    out.position.z += 0.002 * uniforms.depthUnit;
    out.cell = float2(dot(local, grid.right.xyz), dot(local, grid.up.xyz));
    out.fromCenter = corners[id];
    return out;
}

static float gridLines(float2 cell, float2 change, float width) {
    float2 distance = abs(fract(cell - 0.5) - 0.5) / change;
    float2 coverage = saturate(width * 0.5 + 0.5 - distance);
    return max(coverage.x, coverage.y);
}

fragment float4 gridFragment(GridVaryings in [[stage_in]],
                             constant GridUniforms &grid [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]]) {
    float2 change = max(fwidth(in.cell), 1e-6);
    float width = uniforms.lineScale;
    float tiles = grid.tilesPerUnit;
    float density = max(change.x, change.y) * tiles;
    float fine = gridLines(in.cell * tiles, change * tiles, width * 0.7) * (1.0 - smoothstep(0.08, 0.30, density));
    float coarse = gridLines(in.cell * tiles / 8.0, change * tiles / 8.0, width) * (1.0 - smoothstep(0.08, 0.30, density / 8.0));
    float steps = 0;
    if (grid.stepsPerUnit > tiles) {
        float stepDensity = max(change.x, change.y) * grid.stepsPerUnit;
        steps = gridLines(in.cell * grid.stepsPerUnit, change * grid.stepsPerUnit, width * 0.5) * (1.0 - smoothstep(0.03, 0.09, stepDensity));
    }
    float4 color = grid.lineColor;
    color.a *= max(max(fine * 0.6, coarse), steps * 0.22);

    float2 axis = saturate(width * 0.75 + 0.5 - abs(in.cell) / change);
    if (axis.y > 0) color = mix(color, grid.rightColor, axis.y);
    if (axis.x > 0) color = mix(color, grid.upColor, axis.x);

    color.a *= 1.0 - smoothstep(0.25, 1.0, length(in.fromCenter));
    if (color.a <= 0.002) discard_fragment();
    return color;
}
