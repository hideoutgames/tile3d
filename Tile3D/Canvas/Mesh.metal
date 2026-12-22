#include "Scene.h"

struct FaceData {
    int4 corners;
    float2 uv[4];
    uchar4 tint[4];
};

struct PointData {
    float4 position;
    float4 weights;
    ushort4 joints;
};

struct MeshUniforms {
    float4x4 transform;
    /// Drawn on top of the tiles along their edges.
    float4 edgeColor;
    float opacity;
    float edgeWidth;
    /// Joint whose weights are shown as a heat map, or -1.
    int weightJoint;
    int hasJoints;
    /// 1 for the back of a face to look black.
    float backShade;
    float depthBias;
    /// Whether the occlusion map knows about these faces.
    float isGrounded;
    /// The smallest copy of the sheet whose pixels never cross from one tile to the next.
    float lastLevel;
    /// Whether the sheet has pixels that let light through.
    int hasGlass;
};

constant int cornerOrder[6] = { 0, 1, 2, 0, 2, 3 };

static float3 place(PointData point, constant MeshUniforms &mesh, const device float4x4 *joints) {
    float4 position = float4(point.position.xyz, 1);
    if (mesh.hasJoints != 0 && dot(point.weights, 1) > 0) {
        position = (joints[point.joints.x] * point.weights.x + joints[point.joints.y] * point.weights.y
                  + joints[point.joints.z] * point.weights.z + joints[point.joints.w] * point.weights.w) * position;
    }
    return (mesh.transform * position).xyz;
}

/// A face with its corners where the pose puts them.
struct PlacedFace {
    float3 corners[4];
    float3 normal;
    /// The part of the sheet that it shows.
    float4 area;
    int count;
};

static PlacedFace placed(FaceData face, const device PointData *points, constant MeshUniforms &mesh, const device float4x4 *joints) {
    PlacedFace out;
    out.count = face.corners.w < 0 ? 3 : 4;
    float2 low = face.uv[0], high = low;
    for (int index = 0; index < out.count; index++) {
        out.corners[index] = place(points[face.corners[index]], mesh, joints);
        low = min(low, face.uv[index]);
        high = max(high, face.uv[index]);
    }
    float3 normal = out.count == 4 ? cross(out.corners[2] - out.corners[0], out.corners[3] - out.corners[1])
                                   : cross(out.corners[1] - out.corners[0], out.corners[2] - out.corners[0]);
    out.normal = length_squared(normal) > 0 ? normalize(normal) : float3(0, 1, 0);
    out.area = float4(low, high);
    return out;
}

/// Follows the texture without mixing in pixels of the next tile. The result is multiplied with its alpha.
///
/// Large pixels get edges that are exactly one screen pixel soft. Small ones are averaged over the area that a screen pixel covers.
static float4 sampleTile(texture2d<float> sheet, float2 uv, float4 area, float lastLevel) {
    constexpr sampler linearSampler(filter::linear, mip_filter::nearest, address::clamp_to_edge);
    constexpr float mostTaps = 4;
    float2 across = dfdx(uv), down = dfdy(uv);
    float2 reach = max(float2(length(across), length(down)), 1e-5);
    float level = clamp(ceil(log2(max(reach.x, reach.y) / mostTaps)), 0.0, lastLevel);
    float shrink = exp2(-level);
    uv *= shrink;
    area *= shrink;
    float2 taps = clamp(ceil(reach * shrink), 1.0, mostTaps);
    across *= shrink / taps.x;
    down *= shrink / taps.y;
    float2 softness = clamp(abs(across) + abs(down), 1e-4, 1.0);
    float2 middle = (area.xy + area.zw) * 0.5, inner = max((area.zw - area.xy) * 0.5 - 0.5, 0.0);
    float2 size = float2(sheet.get_width(uint(level)), sheet.get_height(uint(level)));
    float4 sum = 0;
    for (float y = 0; y < taps.y; y++) {
        for (float x = 0; x < taps.x; x++) {
            float2 at = uv + across * (x - (taps.x - 1) * 0.5) + down * (y - (taps.y - 1) * 0.5);
            float2 seam = floor(at + 0.5);
            at = seam + clamp((at - seam) / softness, -0.5, 0.5);
            at = clamp(at, middle - inner, middle + inner);
            sum += sheet.sample(linearSampler, at / size, metal::level(level));
        }
    }
    return sum / (taps.x * taps.y);
}

// MARK: Color

struct MeshVaryings {
    float4 position [[position, invariant]];
    float3 place;
    float2 uv;
    float3 tint;
    float weight;
    /// How far away the four sides are, in space.
    float4 sides;
    /// The same for the corner that is farthest from each side.
    float4 span [[flat]];
    float3 normal [[flat]];
    float4 area [[flat]];
};

vertex MeshVaryings meshVertex(uint id [[vertex_id]],
                               const device FaceData *faces [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]],
                               constant MeshUniforms &mesh [[buffer(2)]],
                               const device float4x4 *joints [[buffer(3)]],
                               const device PointData *points [[buffer(4)]],
                               const device uint *order [[buffer(5)]]) {
    FaceData data = faces[order[id / 6]];
    PlacedFace face = placed(data, points, mesh, joints);
    int corner = min(cornerOrder[id % 6], face.count - 1);

    MeshVaryings out;
    out.place = face.corners[corner];
    out.position = uniforms.viewProjection * float4(out.place, 1);
    out.position.z -= mesh.depthBias * uniforms.depthUnit;
    out.normal = face.normal;
    out.uv = data.uv[corner];
    out.area = face.area;
    out.tint = float3(data.tint[corner].rgb) / 255.0;
    out.sides = 1e4;
    out.span = 1e4;
    if (mesh.edgeColor.a > 0) {
        for (int side = 0; side < face.count; side++) {
            float3 along = face.corners[(side + 1) % face.count] - face.corners[side];
            float3 inward = length_squared(along) > 0 ? normalize(cross(face.normal, along)) : float3(0);
            out.sides[side] = dot(out.place - face.corners[side], inward);
            out.span[side] = 0;
            for (int index = 0; index < face.count; index++) {
                out.span[side] = max(out.span[side], dot(face.corners[index] - face.corners[side], inward));
            }
        }
    }
    out.weight = 0;
    if (mesh.weightJoint >= 0) {
        PointData point = points[data.corners[corner]];
        for (int slot = 0; slot < 4; slot++) {
            if (point.weights[slot] > 0 && int(point.joints[slot]) == mesh.weightJoint) out.weight += point.weights[slot];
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

/// Reads how open a surface is and how much sun it gets, from places on the same surface only.
static float2 readOcclusion(float2 pixel, float3 place, float3 normal, constant Uniforms &uniforms, constant View &view,
                            texture2d<float> occlusionMap, depth2d<float> depthMap, texture2d<float> normalMap) {
    float2 at = uniforms.occlusionArea.xy + pixel * uniforms.occlusionArea.zw - 0.5;
    float2 base = floor(at), part = at - base;
    int2 last = int2(occlusionMap.get_width(), occlusionMap.get_height()) - 1;
    float2 sum = 0;
    float total = 0;
    for (int index = 0; index < 4; index++) {
        int2 corner = int2(index & 1, index >> 1);
        uint2 texel = uint2(clamp(int2(base) + corner, int2(0), last));
        float depth = depthMap.read(texel);
        float weight = 1e-4;
        if (depth < 1) {
            float3 other = placeAt(view, float2(texel) + 0.5, depth);
            float4 surface = normalMap.read(texel);
            float allowed = 0.004 + unitsPerPixel(view, depth) * 0.75;
            float same = step(0.5, surface.a) * saturate(1.5 - abs(dot(other - place, normal)) / allowed)
                       * saturate(dot(surface.xyz * 2 - 1, normal) * 8 - 7);
            weight += same * (corner.x ? part.x : 1 - part.x) * (corner.y ? part.y : 1 - part.y);
        }
        sum += occlusionMap.read(texel).xy * weight;
        total += weight;
    }
    return sum / total;
}

/// The shadow at one place without help from its surroundings, for faces that let light through.
static float quickShadow(float3 place, float3 normal, constant Light &light, depth2d<float> shadowMap) {
    constexpr sampler compare(filter::linear, address::clamp_to_edge, compare_func::less_equal);
    float3 start = place + normal * light.shadowTexel * 2 - light.shadowOrigin.xyz;
    float2 at = float2(dot(start, light.shadowRight.xyz), dot(start, light.shadowDown.xyz));
    float depth = saturate(-dot(start, light.sun.xyz) / light.shadowOrigin.w - 0.002);
    float sum = 0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) sum += shadowMap.sample_compare(compare, at + float2(x, y) * 1.5 / shadowMap.get_width(), depth);
    }
    return mix(1.0, sum / 9, 0.92 * light.shadowStrength);
}

static float3 shaded(float3 color, float3 normal, bool front, float2 open, constant Uniforms &uniforms, constant MeshUniforms &mesh) {
    // Light that bounces between bright surfaces keeps their corners colorful.
    float3 bounced = ((open.x * (2.0404 * color - 0.3324) - (4.7951 * color - 0.6417)) * open.x + (2.7552 * color + 0.6903)) * open.x;
    float3 light = daylight(normal, uniforms.light, mix(float3(open.x), max(float3(open.x), bounced), 0.5), open.y);
    if (!front) light *= 1 - mesh.backShade;
    light = withTones(light, uniforms.tones);
    return color * mix(float3(1), light, uniforms.lighting);
}

static float3 withEdges(float3 color, MeshVaryings in, constant MeshUniforms &mesh) {
    if (mesh.edgeColor.a <= 0) return color;
    float4 change = max(fwidth(in.sides), 1e-6);
    float4 lines = saturate(mesh.edgeWidth * 0.5 + 0.5 - in.sides / change) * smoothstep(5, 24, in.span / change);
    return mix(color, mesh.edgeColor.rgb, mesh.edgeColor.a * max(max(lines.x, lines.y), max(lines.z, lines.w)));
}

/// The color of a tile in the light, without its holes.
static float3 tileColor(MeshVaryings in, float4 texel, bool front, constant Uniforms &uniforms, constant MeshUniforms &mesh, constant View &view,
                        texture2d<float> occlusionMap, depth2d<float> depthMap, texture2d<float> normalMap) {
    float3 color = texel.rgb / max(texel.a, 0.001) * in.tint;
    if (mesh.weightJoint >= 0) color = heat(in.weight) * (0.75 + 0.25 * dot(color, float3(0.3, 0.59, 0.11)));
    float3 normal = in.normal * (front ? 1.0 : -1.0);
    float2 open = 1;
    if (mesh.isGrounded * uniforms.lighting > 0) {
        open = readOcclusion(in.position.xy, in.place, normal, uniforms, view, occlusionMap, depthMap, normalMap);
    }
    return withEdges(shaded(color, normal, front, open, uniforms, mesh), in, mesh);
}

/// Tiles without any holes. The graphics chip can skip those that are hidden behind others.
fragment float4 tileFragment(MeshVaryings in [[stage_in]],
                             bool front [[front_facing]],
                             constant Uniforms &uniforms [[buffer(1)]],
                             constant MeshUniforms &mesh [[buffer(2)]],
                             constant View &occlusionView [[buffer(3)]],
                             texture2d<float> sheet [[texture(0)]],
                             texture2d<float> occlusionMap [[texture(2)]],
                             depth2d<float> depthMap [[texture(3)]],
                             texture2d<float> normalMap [[texture(4)]]) {
    float4 texel = sampleTile(sheet, in.uv, in.area, mesh.lastLevel);
    return float4(tileColor(in, texel, front, uniforms, mesh, occlusionView, occlusionMap, depthMap, normalMap), 1) * mesh.opacity;
}

struct CutoutFragment {
    float4 color [[color(0)]];
    uint mask [[sample_mask]];
};

/// The edges of painted holes cover only some samples of a pixel, the same as the edges of the model.
static uint coverage(float alpha) {
    constexpr uint masks[5] = { 0x0, 0x1, 0x9, 0xD, 0xF };
    return masks[int(saturate(alpha) * 4 + 0.5)];
}

fragment CutoutFragment cutoutFragment(MeshVaryings in [[stage_in]],
                                       bool front [[front_facing]],
                                       constant Uniforms &uniforms [[buffer(1)]],
                                       constant MeshUniforms &mesh [[buffer(2)]],
                                       constant View &occlusionView [[buffer(3)]],
                                       texture2d<float> sheet [[texture(0)]],
                                       texture2d<float> occlusionMap [[texture(2)]],
                                       depth2d<float> depthMap [[texture(3)]],
                                       texture2d<float> normalMap [[texture(4)]]) {
    float4 texel = sampleTile(sheet, in.uv, in.area, mesh.lastLevel);
    if (texel.a < 0.125) discard_fragment();
    float3 color = tileColor(in, texel, front, uniforms, mesh, occlusionView, occlusionMap, depthMap, normalMap);
    return { float4(color, 1) * mesh.opacity, coverage(texel.a) };
}

/// Pixels that let light through. They come after everything solid, from back to front.
fragment float4 glassFragment(MeshVaryings in [[stage_in]],
                              bool front [[front_facing]],
                              constant Uniforms &uniforms [[buffer(1)]],
                              constant MeshUniforms &mesh [[buffer(2)]],
                              texture2d<float> sheet [[texture(0)]],
                              depth2d<float> shadowMap [[texture(1)]]) {
    float4 texel = sampleTile(sheet, in.uv, in.area, mesh.lastLevel);
    if (texel.a < 0.004) discard_fragment();
    float3 color = texel.rgb / max(texel.a, 0.001) * in.tint;
    float3 normal = in.normal * (front ? 1.0 : -1.0);
    float sun = mesh.isGrounded * uniforms.lighting > 0 ? quickShadow(in.place, normal, uniforms.light, shadowMap) : 1;
    color = withEdges(shaded(color, normal, front, float2(1, sun), uniforms, mesh), in, mesh);
    return float4(color, 1) * texel.a * mesh.opacity;
}

/// Fills in the depth of see through objects, so that only their outer side shows.
fragment CutoutFragment depthFragment(MeshVaryings in [[stage_in]],
                                      constant MeshUniforms &mesh [[buffer(2)]],
                                      texture2d<float> sheet [[texture(0)]]) {
    float alpha = sampleTile(sheet, in.uv, in.area, mesh.lastLevel).a;
    if (alpha < 0.125) discard_fragment();
    return { float4(0), coverage(alpha) };
}

// MARK: Maps that light needs

struct MapVaryings {
    float4 position [[position]];
    float2 uv;
    float height;
    float3 normal [[flat]];
    float4 area [[flat]];
};

vertex MapVaryings mapVertex(uint id [[vertex_id]],
                             const device FaceData *faces [[buffer(0)]],
                             constant float4x4 &matrix [[buffer(1)]],
                             constant MeshUniforms &mesh [[buffer(2)]],
                             const device float4x4 *joints [[buffer(3)]],
                             const device PointData *points [[buffer(4)]],
                             const device uint *order [[buffer(5)]]) {
    FaceData data = faces[order[id / 6]];
    PlacedFace face = placed(data, points, mesh, joints);
    int corner = min(cornerOrder[id % 6], face.count - 1);
    MapVaryings out;
    out.position = matrix * float4(face.corners[corner], 1);
    out.uv = data.uv[corner];
    out.height = face.corners[corner].y;
    out.normal = face.normal;
    out.area = face.area;
    return out;
}

static float4 texelAt(texture2d<float> sheet, float2 uv, float4 area) {
    float2 at = clamp(uv, area.xy + 0.01, max(area.zw - 0.01, area.xy + 0.01));
    return sheet.read(uint2(clamp(at, 0.0, float2(sheet.get_width(), sheet.get_height()) - 1)));
}

fragment float4 surfaceFragment(MapVaryings in [[stage_in]], bool front [[front_facing]]) {
    return float4(in.normal * (front ? 0.5 : -0.5) + 0.5, 1);
}

/// Only solid pixels hide what is around them.
fragment float4 surfaceCutoutFragment(MapVaryings in [[stage_in]], bool front [[front_facing]], texture2d<float> sheet [[texture(0)]]) {
    if (texelAt(sheet, in.uv, in.area).a < 0.5) discard_fragment();
    return float4(in.normal * (front ? 0.5 : -0.5) + 0.5, 1);
}

fragment void shadowCutoutFragment(MapVaryings in [[stage_in]],
                                   constant MeshUniforms &mesh [[buffer(2)]],
                                   texture2d<float> solid [[texture(0)]],
                                   texture2d<float> glass [[texture(1)]]) {
    float alpha = texelAt(solid, in.uv, in.area).a;
    if (mesh.hasGlass != 0 && alpha < 0.5) {
        // Clear pixels block a share of the map that matches their alpha. Soft shadows turn that into an even tone.
        if (texelAt(glass, in.uv, in.area).a * 0.8 > spread(uint2(in.position.xy))) alpha = 1;
    }
    if (alpha < 0.5) discard_fragment();
}

/// How close to the ground the lowest part above it is.
fragment float4 contactFragment(MapVaryings in [[stage_in]], constant float2 &ground [[buffer(0)]], texture2d<float> sheet [[texture(0)]]) {
    if (texelAt(sheet, in.uv, in.area).a < 0.5) discard_fragment();
    float close = saturate(1 - (in.height - ground.x) / ground.y);
    return close * close;
}
