#include "Scene.h"

/// Where one corner of a tile is. Tiles never share corners, because each has a direction, texture and color of its own.
struct Point {
    packed_float3 position;
    /// Points away from the front, for tiles that do not follow joints. The highest bits tell whether it is a smooth tile, whose corners each have
    /// a direction of their own.
    uint normal;
};

/// What a corner looks like.
struct Corner {
    packed_float2 uv;
    /// The part of the sheet that the whole tile shows.
    packed_float4 area;
    /// A color, and then the number of the corner. Triangles add 4.
    uchar4 tint;
};

/// The joints that a corner follows.
struct Influences {
    packed_float4 weights;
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
    /// Brings something that is not a part of the model yet toward the viewer, by a share of its distance.
    float depthBias;
    /// Whether the occlusion map knows about these faces.
    float isGrounded;
    /// In pixels of the sheet.
    float tileSize;
    /// Whether the sheet has pixels that let light through.
    int hasGlass;
    /// Whether the sheet has pixels that shine by themselves.
    int hasGlow;
    /// Whether some tiles lie on others, so that it has to be looked up how many are below each one.
    int hasLevels;
    /// One more than the most tiles that any tile of the scene lies on.
    float steps;
    /// Where this layer comes among all others, from 0 to 1.
    float order;
    /// How far the last layer may come toward the viewer for that, in space.
    float reach;
    /// Whether smooth tiles have edges as well.
    int showsSmoothEdges;
    /// How far away the picture is that a moving tile shows, in pixels of the sheet.
    float2 shift;
};

/// Moves a place along with the joints that a corner follows, or a direction with a 0 at its end.
static float3 moved(float4 position, uint id, constant MeshUniforms &mesh, const device float4x4 *joints, const device Influences *influences) {
    if (mesh.hasJoints != 0) {
        Influences in = influences[id];
        float4 weights = in.weights;
        if (dot(weights, 1) > 0) {
            position = (joints[in.joints.x] * weights.x + joints[in.joints.y] * weights.y
                      + joints[in.joints.z] * weights.z + joints[in.joints.w] * weights.w) * position;
        }
    }
    return (mesh.transform * position).xyz;
}

static float3 place(uint id, constant MeshUniforms &mesh, const device Point *points, const device float4x4 *joints,
                    const device Influences *influences) {
    return moved(float4(points[id].position, 1), id, mesh, joints, influences);
}

static float3 direction(uint normal) { return unpack_unorm10a2_to_float(normal).xyz * 2 - 1; }
static bool isSmooth(uint normal) { return normal >> 30 != 0; }

/// Something round that a smooth tile stands for: its direction at a corner, and how far it is above the middle of the tile. Nothing for others.
static float4 curve(uint id, constant MeshUniforms &mesh, const device Point *points, const device float4x4 *joints, const device Influences *influences) {
    if (!isSmooth(points[id].normal)) return 0;
    uint first = id & ~3u;
    float3 middle = 0;
    for (uint index = first; index < first + 4; index++) middle += points[index].position / 4;
    float rise = 0;
    for (uint index = first; index < first + 4; index++) rise += max(dot(points[index].position - middle, direction(points[index].normal)), 0.0) / 8;
    return float4(moved(float4(direction(points[id].normal), 0), id, mesh, joints, influences), rise * length(mesh.transform[0].xyz));
}

/// How far every tile reaches over its edges, in pixels of the screen.
///
/// The chip rounds each corner to 1/256 of a pixel. Where the corner of one tile meets the edge of another one, they would not
/// quite touch, and whatever is behind them would flash through in single pixels. This is just enough to prevent that.
constant float overlap = 1.0 / 400;

/// How far a corner moves on the screen so that both edges that meet in it move outward a little, in pixels to the right and up.
static float2 reachingOut(float4 corner, float4 before, float4 after, float2 viewport) {
    // Corners behind the viewer have no place on the screen.
    if (min(corner.w, min(before.w, after.w)) <= 1e-4) return 0;
    float2 at = corner.xy / corner.w, scale = viewport * 0.5, along = (at - before.xy / before.w) * scale, back = (at - after.xy / after.w) * scale;
    if (length_squared(along) * length_squared(back) <= 0) return 0;
    along = normalize(along);
    back = normalize(back);
    // Very sharp corners would go far, and show up beside whatever covers their tile.
    float2 way = along + back;
    way *= min(1 / max(abs(along.x * back.y - along.y * back.x), 1e-3), 2.5 * rsqrt(max(length_squared(way), 1e-6)));
    return way * overlap;
}

/// How far tiles that lie on each other are apart, for every one below them.
///
/// The chip rounds depth, and it rounds where corners are on the screen. On a tile that is seen from the side, that changes its depth as well, and
/// all the more the flatter the view is. So one part of the step is in depth, and the other one in pixels along the slope of the tile.
constant float depthStep = 5e-7, slopeStep = 0.01;
/// The same for all layers together. Things that are being moved or posed can come to lie on others that they did not lie on before.
constant float orderStep = 1e-5;

/// Where a corner is drawn. Of all tiles in one plane those that face the viewer are in front, and then whatever comes later.
static float4 drawn(float3 at, float3 before, float3 after, float level, float4x4 matrix, constant View &view, float depthUnit, float depthRate, constant MeshUniforms &mesh) {
    float4 corner = matrix * float4(at, 1);
    float2 moved = reachingOut(corner, matrix * float4(before, 1), matrix * float4(after, 1), view.size);
    // How much depth changes from pixel to pixel, to the right and down. Seen from the very edge there would be no end to it.
    float3 way = toCamera(view, cross(at - before, after - at));
    float toward = view.spread.y > 0 ? -dot(way, seen(view, at)) : way.z, least = length(way) * depthRate * 0.02 + 1e-12;
    float2 slope = way.xy * view.ray.zw * depthRate / (toward < 0 ? min(toward, -least) : max(toward, least));

    // Tiles that show their back make way, by more than any of the others can come forward.
    float step = depthStep + slopeStep * (abs(slope.x) + abs(slope.y)), most = corner.w > 0 ? 0.01 * depthUnit / corner.w : INFINITY;
    // From far away, the same step in depth is a long way in space. Later layers must never get in front of what is really above them.
    float rate = view.spread.y > 0 ? depthRate / max(corner.w * corner.w, 1e-6) : depthRate, ahead = min(orderStep, mesh.reach * rate);
    float closer = min(level * step, most) + mesh.order * ahead - (toward > 0 ? 0 : min(mesh.steps * step, most) + ahead);
    // On its way outward the corner stays in the plane of its tile.
    float3 change = float3(moved / (view.size * 0.5), dot(slope, float2(moved.x, -moved.y)) - closer);
    return corner + float4(change * corner.w - float3(0, 0, mesh.depthBias * depthUnit), 0);
}

/// Moves toward the middle of a pixel of the sheet, except for a soft edge.
static float2 sharpened(float2 at, float2 sharpness) {
    float2 seam = floor(at + 0.5);
    return seam + clamp((at - seam) * sharpness, -0.5, 0.5);
}

/// Follows the texture without mixing in pixels of the next tile. The result is multiplied with its alpha.
///
/// Large pixels get edges that are exactly one screen pixel soft. Small ones are averaged over the area that a screen
/// pixel covers. There are no loops in here, because this runs for every pixel and they make it twice as slow.
/// The area has whole pixels.
static half4 sampleTile(texture2d<half> sheet, float2 uv, float4 area, float tileSize) {
    constexpr sampler pixels(filter::linear, address::clamp_to_edge, coord::pixel);
    constexpr sampler copies(filter::linear, mip_filter::nearest, address::clamp_to_edge);
    float2 across = dfdx(uv), down = dfdy(uv), softness = abs(across) + abs(down) + 1e-4;
    float2 reach = float2(length_squared(across), length_squared(down));
    if (max(reach.x, reach.y) <= 1) {
        return sheet.sample(pixels, clamp(sharpened(uv, 1 / softness), area.xy + 0.5, area.zw - 0.5));
    }
    // Four samples along the longer side of what a screen pixel covers. A smaller copy of the sheet does the rest.
    // Tiles have whole pixels in every copy, so their edges stay where they are.
    float widest = max(min(reach.x, reach.y), max(reach.x, reach.y) / 9);
    uint copy = uint(clamp(round(log2(widest) * 0.5), 0.0, float(sheet.get_num_mip_levels() - 1)));
    // In whole numbers. Some chips make a little less than a half out of exp2(-1), and rounded down, all tiles would show the colors beside them.
    float shrink = float(uint(tileSize) >> copy) / tileSize;
    float2 scale = 1 / float2(sheet.get_width(copy), sheet.get_height(copy));
    // Only the pixels of a copy that the area is in, and those never belong to two tiles.
    float2 low = floor(area.xy * shrink + 0.01) + 0.5, high = max(ceil(area.zw * shrink - 0.01) - 0.5, low), sharpness = 1 / min(softness * shrink, 1.0);
    float2 along = (reach.x > reach.y ? across : down) * shrink * 0.25;
    uv = uv * shrink - along * 1.5;
    half4 sum = sheet.sample(copies, clamp(sharpened(uv, sharpness), low, high) * scale, metal::level(float(copy)));
    sum += sheet.sample(copies, clamp(sharpened(uv + along, sharpness), low, high) * scale, metal::level(float(copy)));
    sum += sheet.sample(copies, clamp(sharpened(uv + along * 2, sharpness), low, high) * scale, metal::level(float(copy)));
    sum += sheet.sample(copies, clamp(sharpened(uv + along * 3, sharpness), low, high) * scale, metal::level(float(copy)));
    return sum * 0.25h;
}

/// Makes a smaller copy of a sheet from the next larger one. Every pixel is the average of exactly the area that it covers.
fragment float4 shrinkFragment(FullscreenVaryings in [[stage_in]], constant float2 &ratio [[buffer(0)]], texture2d<float> source [[texture(0)]]) {
    float2 from = floor(in.position.xy) * ratio, to = from + ratio;
    float4 sum = 0;
    for (float y = floor(from.y); y < to.y - 1e-3; y++) {
        for (float x = floor(from.x); x < to.x - 1e-3; x++) {
            float2 covered = min(to, float2(x, y) + 1) - max(from, float2(x, y));
            sum += source.read(uint2(x, y)) * (covered.x * covered.y);
        }
    }
    return sum / (ratio.x * ratio.y);
}

// MARK: Color

struct MeshVaryings {
    float4 position [[position, invariant]];
    float3 seen;
    /// The same in the middle of what is visible of the tile, for pixels at its edge.
    float3 inside [[centroid_perspective]];
    float2 uv;
    /// How far away the sides are, from 0 to 1 across the whole tile.
    float4 sides;
    half3 tint;
    half weight;
    float4 area [[flat]];
    /// Nothing for smooth tiles, which have the other one.
    half3 normal [[flat]];
    half3 smoothNormal;
    half rise [[flat]];

    /// Where it looks here. Halfway between two corners that look opposite ways there is no such thing.
    half3 direction(bool front) const {
        half3 way = any(normal != 0) ? normal : smoothNormal * rsqrt(max(length_squared(smoothNormal), 1e-3h));
        return front ? way : -way;
    }
};

vertex MeshVaryings meshVertex(uint id [[vertex_id]],
                               const device Point *points [[buffer(0)]],
                               constant Uniforms &uniforms [[buffer(1)]],
                               constant MeshUniforms &mesh [[buffer(2)]],
                               const device float4x4 *joints [[buffer(3)]],
                               const device Influences *influences [[buffer(4)]],
                               const device Corner *corners [[buffer(5)]],
                               const device uchar *levels [[buffer(6)]]) {
    Corner corner = corners[id];
    uint first = id & ~3u, number = id & 3, count = (corner.tint.a & 4) == 0 ? 4 : 3, next = (number + 1) % count, last = (number + count - 1) % count;
    float4 curve = ::curve(id, mesh, points, joints, influences);
    float3 at, before, after, normal;
    if (mesh.hasJoints != 0) {
        // Every corner may go its own way, so the direction only shows once all of them are in place.
        float3 all[4];
        for (uint index = 0; index < 4; index++) all[index] = place(first + index, mesh, points, joints, influences);
        at = all[number];
        before = all[last];
        after = all[next];
        normal = cross(all[2] - all[0], all[3] - all[1]);
    } else {
        at = place(id, mesh, points, joints, influences);
        before = place(first + last, mesh, points, joints, influences);
        after = place(first + next, mesh, points, joints, influences);
        normal = (mesh.transform * float4(direction(points[id].normal), 0)).xyz;
    }

    MeshVaryings out;
    float level = mesh.hasLevels != 0 ? levels[id >> 2] : 0;
    out.position = drawn(at, before, after, level, uniforms.viewProjection, uniforms.view, uniforms.depthUnit, uniforms.depthRate, mesh);
    out.seen = seen(uniforms.view, at);
    out.inside = out.seen;
    out.normal = any(curve.xyz != 0) ? 0 : half3(length_squared(normal) > 0 ? normalize(normal) : float3(0, 1, 0));
    out.smoothNormal = half3(curve.xyz);
    out.rise = half(curve.w);
    out.uv = corner.uv + mesh.shift;
    out.area = corner.area + mesh.shift.xyxy;
    out.tint = half3(corner.tint.rgb) / 255;
    // Corners go around from the lower left. The third side of a triangle runs back to where it began.
    constexpr float2 grid[4] = { {0, 0}, {1, 0}, {1, 1}, {0, 1} };
    float2 share = grid[corner.tint.a & 3];
    out.sides = (corner.tint.a & 4) == 0 ? float4(share, 1 - share) : float4(share.x - share.y, share.y, 1 - share.x, 1);
    // Sides that only divide a tile for its modifiers are never close.
    out.sides = select(out.sides, float4(1), (uint4(corner.tint.a) >> uint4(3, 4, 5, 6) & 1) != 0);
    out.weight = 0;
    if (mesh.weightJoint >= 0 && mesh.hasJoints != 0) {
        Influences in = influences[id];
        for (int slot = 0; slot < 4; slot++) {
            if (in.weights[slot] > 0 && int(in.joints[slot]) == mesh.weightJoint) out.weight += half(in.weights[slot]);
        }
    }
    return out;
}

static half3 heat(half value) {
    constexpr half3 cold = half3(0.16h, 0.20h, 0.44h);
    constexpr half3 cool = half3(0.10h, 0.62h, 0.72h);
    constexpr half3 warm = half3(0.98h, 0.78h, 0.25h);
    constexpr half3 hot = half3(0.96h, 0.30h, 0.22h);
    if (value < 0.33h) return mix(cold, cool, value / 0.33h);
    if (value < 0.66h) return mix(cool, warm, (value - 0.33h) / 0.33h);
    return mix(warm, hot, (value - 0.66h) / 0.34h);
}

/// The shadow at one place without help from its surroundings, for faces that let light through.
static half quickShadow(float3 place, float3 normal, constant Light &light, depth2d<float> shadowMap) {
    constexpr sampler compare(filter::linear, address::clamp_to_edge, compare_func::less_equal);
    float3 start = place + normal * light.shadowTexel * 2 - light.shadowOrigin.xyz;
    float2 at = float2(dot(start, light.shadowRight.xyz), dot(start, light.shadowDown.xyz));
    float depth = saturate(-dot(start, light.sun.xyz) / light.shadowOrigin.w - 0.002);
    float sum = 0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) sum += shadowMap.sample_compare(compare, at + float2(x, y) * 1.5 / shadowMap.get_width(), depth);
    }
    return half(mix(1.0, sum / 9, 0.92 * light.shadowStrength));
}

static half3 shaded(half3 color, half3 normal, bool front, half2 open, half3 lamps, constant Uniforms &uniforms, constant MeshUniforms &mesh) {
    if (uniforms.night > 0) {
        // Nobody sees much color in the dark, except where a lamp brings it back.
        half bright = max(lamps.r, lamps.g);
        color = mix(color, dot(color, half3(0.3h, 0.59h, 0.11h)), half(uniforms.night) * 0.4h * (1 - bright / (bright + 0.06h)));
    }
    // Light that bounces between bright surfaces keeps their corners colorful.
    half3 bounced = ((open.x * (2.0404h * color - 0.3324h) - (4.7951h * color - 0.6417h)) * open.x + (2.7552h * color + 0.6903h)) * open.x;
    half3 light = daylight(normal, uniforms.light, 0.5h * (open.x + max(half3(open.x), bounced)), open.y, half(uniforms.night), lamps);
    if (!front) light *= 1 - half(mesh.backShade);
    return color * withTones(light, uniforms.tones);
}

/// Pixels that shine keep the color that they were painted with, however dark it is around them.
static half3 shining(half3 color, MeshVaryings in, half alpha, constant MeshUniforms &mesh, texture2d<half> glowSheet) {
    if (mesh.hasGlow == 0) return color;
    half4 glow = sampleTile(glowSheet, in.uv, in.area, mesh.tileSize) / max(alpha, 0.004h);
    return min(color * (1 - saturate(glow.a)) + glow.rgb * in.tint, 1.0h);
}

static half3 withEdges(half3 color, MeshVaryings in, constant MeshUniforms &mesh, float scale) {
    if (mesh.edgeColor.a <= 0 || (mesh.showsSmoothEdges == 0 && all(in.normal == 0))) return color;
    float4 sides = in.sides;
    float4 across = dfdx(sides), down = dfdy(sides);
    float4 pixels = rsqrt(max(across * across + down * down, 1e-12));
    half4 lines = half4(saturate(mesh.edgeWidth * 0.5 + 0.5 - sides * pixels) * smoothstep(2.5 * scale, 12 * scale, pixels));
    return mix(color, half3(mesh.edgeColor.rgb), half(mesh.edgeColor.a) * max(max(lines.x, lines.y), max(lines.z, lines.w)));
}

/// The color of a tile in the light, without its holes.
static half3 tileColor(MeshVaryings in, half4 texel, bool front, constant Uniforms &uniforms, constant MeshUniforms &mesh, constant View &view,
                       texture2d<half> occlusionMap, texture2d<float> distanceMap, texture2d<uint> facingMap, texture2d<half> glowSheet,
                       texture2d<half> lampMap, depth2d<float> shadowMap, texture2d<float> lowMap) {
    float3 across = dfdx(in.seen), down = dfdy(in.seen);
    half3 color = texel.rgb / max(texel.a, 0.004h) * in.tint;
    if (mesh.weightJoint >= 0) color = heat(in.weight) * (0.75h + 0.25h * dot(color, half3(0.3h, 0.59h, 0.11h)));
    if (uniforms.lighting > 0) {
        half2 open = 1;
        half3 lamps = 0, normal = in.direction(front);
        float4 curve = any(in.normal != 0) ? 0 : float4(float3(normal), in.rise);
        if (mesh.isGrounded > 0) open = readOcclusion(in.position.xy, in.seen, in.inside, across, down, false, curve, uniforms, view, occlusionMap, distanceMap, facingMap, lampMap, shadowMap, lowMap, lamps);
        color = shaded(color, normal, front, open, lamps, uniforms, mesh);
        color = shining(color, in, texel.a, mesh, glowSheet);
        // Hides the steps between tones that are almost the same, which show in the light of a lamp. Too little to change a painted color.
        if (uniforms.hasLamps > 0) color += (half(spread(uint2(in.position.xy))) - 0.5h) / 255;
    }
    return withEdges(color, in, mesh, uniforms.lineScale);
}

static half4 inFog(half4 color, MeshVaryings in, constant Uniforms &uniforms) {
    return inFog(color, -in.seen.z, in.position.y / uniforms.viewport.y, uniforms.fog, uniforms.tones);
}

/// Tiles without any holes. The graphics chip skips those that are hidden behind others.
fragment half4 tileFragment(MeshVaryings in [[stage_in]],
                            bool front [[front_facing]],
                            constant Uniforms &uniforms [[buffer(1)]],
                            constant MeshUniforms &mesh [[buffer(2)]],
                            constant View &occlusionView [[buffer(3)]],
                            texture2d<half> sheet [[texture(0)]],
                            texture2d<half> occlusionMap [[texture(2)]],
                            texture2d<float> distanceMap [[texture(3)]],
                            texture2d<uint> facingMap [[texture(4)]],
                            texture2d<half> glowSheet [[texture(6)]],
                            texture2d<half> lampMap [[texture(7)]],
                            depth2d<float> shadowMap [[texture(8)]],
                            texture2d<float> lowMap [[texture(9)]]) {
    half4 texel = sampleTile(sheet, in.uv, in.area, mesh.tileSize);
    half3 color = tileColor(in, texel, front, uniforms, mesh, occlusionView, occlusionMap, distanceMap, facingMap, glowSheet, lampMap, shadowMap, lowMap);
    return inFog(half4(color, 1), in, uniforms) * half(mesh.opacity);
}

struct CutoutFragment {
    half4 color [[color(0)]];
    uint mask [[sample_mask]];
};

/// The edges of painted holes cover only some samples of a pixel, the same as the edges of the model.
static uint coverage(half alpha) {
    constexpr uint masks[5] = { 0x0, 0x1, 0x9, 0xD, 0xF };
    return masks[int(saturate(alpha) * 4 + 0.5h)];
}

fragment CutoutFragment cutoutFragment(MeshVaryings in [[stage_in]],
                                       bool front [[front_facing]],
                                       constant Uniforms &uniforms [[buffer(1)]],
                                       constant MeshUniforms &mesh [[buffer(2)]],
                                       constant View &occlusionView [[buffer(3)]],
                                       texture2d<half> sheet [[texture(0)]],
                                       texture2d<half> occlusionMap [[texture(2)]],
                                       texture2d<float> distanceMap [[texture(3)]],
                                       texture2d<uint> facingMap [[texture(4)]],
                                       texture2d<half> glowSheet [[texture(6)]],
                                       texture2d<half> lampMap [[texture(7)]],
                                       depth2d<float> shadowMap [[texture(8)]],
                                       texture2d<float> lowMap [[texture(9)]]) {
    half4 texel = sampleTile(sheet, in.uv, in.area, mesh.tileSize);
    half3 color = tileColor(in, texel, front, uniforms, mesh, occlusionView, occlusionMap, distanceMap, facingMap, glowSheet, lampMap, shadowMap, lowMap);
    if (texel.a < 0.125h) discard_fragment();
    return { inFog(half4(color, 1), in, uniforms) * half(mesh.opacity), coverage(texel.a) };
}

/// Pixels that let light through. They come after everything solid, from back to front.
fragment half4 glassFragment(MeshVaryings in [[stage_in]],
                             bool front [[front_facing]],
                             constant Uniforms &uniforms [[buffer(1)]],
                             constant MeshUniforms &mesh [[buffer(2)]],
                             texture2d<half> sheet [[texture(0)]],
                             depth2d<float> shadowMap [[texture(1)]],
                             texture2d<half> glowSheet [[texture(6)]],
                             texture2d<half> lampMap [[texture(7)]]) {
    half4 texel = sampleTile(sheet, in.uv, in.area, mesh.tileSize);
    half3 color = texel.rgb / max(texel.a, 0.004h) * in.tint, normal = in.direction(front);
    if (uniforms.lighting > 0) {
        float3 place = uniforms.view.camera[3].xyz + fromCamera(uniforms.view, in.seen);
        half sun = mesh.isGrounded > 0 ? quickShadow(place, float3(normal), uniforms.light, shadowMap) : 1;
        half3 lamps = 0;
        if (uniforms.hasLamps > 0 && mesh.isGrounded > 0) {
            // The map only knows solid surfaces. What is behind the glass gets about as much light as the glass itself.
            constexpr sampler smooth(filter::linear, address::clamp_to_edge, coord::pixel);
            lamps = lampMap.sample(smooth, uniforms.occlusionArea.xy + in.position.xy * uniforms.occlusionArea.zw).rgb;
        }
        color = shaded(color, normal, front, half2(1, sun), lamps, uniforms, mesh);
        color = shining(color, in, texel.a, mesh, glowSheet);
    }
    color = withEdges(color, in, mesh, uniforms.lineScale);
    if (texel.a < 0.004h) discard_fragment();
    return inFog(half4(color, 1) * texel.a, in, uniforms) * half(mesh.opacity);
}

/// Fills in the depth of see through objects, so that only their outer side shows.
fragment CutoutFragment depthFragment(MeshVaryings in [[stage_in]],
                                      constant MeshUniforms &mesh [[buffer(2)]],
                                      texture2d<half> sheet [[texture(0)]]) {
    half alpha = sampleTile(sheet, in.uv, in.area, mesh.tileSize).a;
    if (alpha < 0.125h) discard_fragment();
    return { half4(0), coverage(alpha) };
}

// MARK: Maps that light needs

/// Only where a tile is, for those without holes.
vertex float4 shadowVertex(uint id [[vertex_id]],
                           const device Point *points [[buffer(0)]],
                           constant float4x4 &matrix [[buffer(1)]],
                           constant MeshUniforms &mesh [[buffer(2)]],
                           const device float4x4 *joints [[buffer(3)]],
                           const device Influences *influences [[buffer(4)]]) {
    return matrix * float4(place(id, mesh, points, joints, influences), 1);
}

struct SurfaceVaryings {
    float4 position [[position]];
    float3 place;
    /// See `curve`.
    float3 normal;
    float rise [[flat]];
};

vertex SurfaceVaryings surfaceVertex(uint id [[vertex_id]],
                                     const device Point *points [[buffer(0)]],
                                     constant float4x4 &matrix [[buffer(1)]],
                                     constant MeshUniforms &mesh [[buffer(2)]],
                                     const device float4x4 *joints [[buffer(3)]],
                                     const device Influences *influences [[buffer(4)]]) {
    float3 at = place(id, mesh, points, joints, influences);
    float4 curve = ::curve(id, mesh, points, joints, influences);
    return { matrix * float4(at, 1), at, curve.xyz, curve.w };
}

struct CutoutVaryings {
    float4 position [[position]];
    float3 place;
    float3 normal;
    float rise [[flat]];
    float2 uv;
    float4 area [[flat]];
};

vertex CutoutVaryings cutoutVertex(uint id [[vertex_id]],
                                   const device Point *points [[buffer(0)]],
                                   constant float4x4 &matrix [[buffer(1)]],
                                   constant MeshUniforms &mesh [[buffer(2)]],
                                   const device float4x4 *joints [[buffer(3)]],
                                   const device Influences *influences [[buffer(4)]],
                                   const device Corner *corners [[buffer(5)]]) {
    float3 at = place(id, mesh, points, joints, influences);
    float4 curve = ::curve(id, mesh, points, joints, influences);
    return { matrix * float4(at, 1), at, curve.xyz, curve.w, corners[id].uv + mesh.shift, corners[id].area + mesh.shift.xyxy };
}

static half4 texelAt(texture2d<half> sheet, float2 uv, float4 area) {
    float2 at = clamp(uv, area.xy + 0.01, max(area.zw - 0.01, area.xy + 0.01));
    return sheet.read(uint2(clamp(at, 0.0, float2(sheet.get_width(), sheet.get_height()) - 1)));
}

static Surface surface(float3 place, float3 normal, float rise, constant View &view) {
    float3 at = seen(view, place), own = facing(view, at, dfdx(at), dfdy(at)), round = toCamera(view, normal);
    float size = length_squared(round);
    return { -at.z, uint2(packedFacing(own, false), size > 1e-3 ? packedCurve(round * rsqrt(size) * (dot(round, own) < 0 ? -1 : 1), rise) : 0) };
}

fragment Surface surfaceFragment(SurfaceVaryings in [[stage_in]], constant View &view [[buffer(0)]]) { return surface(in.place, in.normal, in.rise, view); }

/// Only solid pixels hide what is around them.
fragment Surface surfaceCutoutFragment(CutoutVaryings in [[stage_in]], constant View &view [[buffer(0)]], texture2d<half> sheet [[texture(0)]]) {
    Surface result = surface(in.place, in.normal, in.rise, view);
    if (texelAt(sheet, in.uv, in.area).a < 0.5h) discard_fragment();
    return result;
}

fragment void shadowCutoutFragment(CutoutVaryings in [[stage_in]],
                                   constant MeshUniforms &mesh [[buffer(2)]],
                                   texture2d<half> solid [[texture(0)]],
                                   texture2d<half> glass [[texture(1)]]) {
    half alpha = texelAt(solid, in.uv, in.area).a;
    // Clear pixels block a share of the map that matches their alpha. Soft shadows turn that into an even tone.
    if (mesh.hasGlass != 0 && alpha < 0.5h && texelAt(glass, in.uv, in.area).a * 0.8h > half(spread(uint2(in.position.xy)))) alpha = 1;
    if (alpha < 0.5h) discard_fragment();
}

/// The depth of everything that can be seen, however little of it there is.
fragment void glassDepthFragment(CutoutVaryings in [[stage_in]],
                                 constant MeshUniforms &mesh [[buffer(2)]],
                                 texture2d<half> solid [[texture(0)]],
                                 texture2d<half> glass [[texture(1)]]) {
    if (max(texelAt(solid, in.uv, in.area).a, mesh.hasGlass != 0 ? texelAt(glass, in.uv, in.area).a : 0.0h) < 0.02h) discard_fragment();
}

/// How close to the ground the lowest part above it is.
static half closeness(float height, constant float2 &ground) {
    float close = saturate(1 - (height - ground.x) / ground.y);
    return half(close * close);
}

fragment half4 contactFragment(SurfaceVaryings in [[stage_in]], constant float2 &ground [[buffer(0)]]) { return closeness(in.place.y, ground); }

fragment half4 contactCutoutFragment(CutoutVaryings in [[stage_in]], constant float2 &ground [[buffer(0)]], texture2d<half> sheet [[texture(0)]]) {
    if (texelAt(sheet, in.uv, in.area).a < 0.5h) discard_fragment();
    return closeness(in.place.y, ground);
}

// MARK: Light of its own

/// The view that light is drawn in.
struct GlowView {
    float4x4 matrix;
    View view;
    Fog fog;
    float depthUnit;
    float depthRate;
};

struct GlowVaryings {
    float4 position [[position]];
    float2 uv;
    /// Darker where fog is in between.
    half3 tint;
    float4 area [[flat]];
};

vertex GlowVaryings glowVertex(uint id [[vertex_id]],
                               const device Point *points [[buffer(0)]],
                               constant GlowView &view [[buffer(1)]],
                               constant MeshUniforms &mesh [[buffer(2)]],
                               const device float4x4 *joints [[buffer(3)]],
                               const device Influences *influences [[buffer(4)]],
                               const device Corner *corners [[buffer(5)]],
                               const device uchar *levels [[buffer(6)]]) {
    Corner corner = corners[id];
    uint first = id & ~3u, number = id & 3, count = (corner.tint.a & 4) == 0 ? 4 : 3;
    float3 at = place(id, mesh, points, joints, influences);
    float3 before = place(first + (number + count - 1) % count, mesh, points, joints, influences), after = place(first + (number + 1) % count, mesh, points, joints, influences);
    float level = mesh.hasLevels != 0 ? levels[id >> 2] : 0;
    half clear = half(1 - lost(-seen(view.view, at).z, view.fog, 0));
    return { drawn(at, before, after, level, view.matrix, view.view, view.depthUnit, view.depthRate, mesh), corner.uv + mesh.shift, half3(corner.tint.rgb) / 255 * clear, corner.area + mesh.shift.xyxy };
}

/// How much light a tile gives off. It adds up in linear light, unlike colors on screen.
static half4 emitted(GlowVaryings in, constant MeshUniforms &mesh, texture2d<half> glowSheet) {
    if (mesh.hasGlow == 0) return half4(0, 0, 0, 1);
    half3 light = pow(sampleTile(glowSheet, in.uv, in.area, mesh.tileSize).rgb * in.tint, 2.2h);
    // People paint a lamp almost white where it is brightest. Its light is more colorful than that.
    half most = max(light.r, max(light.g, light.b));
    return half4(most * pow(light / max(most, 1e-4h), 1.5h) * half(mesh.opacity), 1);
}

/// Everything that does not shine is black here, and still hides what is behind it.
fragment half4 glowFragment(GlowVaryings in [[stage_in]], constant MeshUniforms &mesh [[buffer(2)]], texture2d<half> glowSheet [[texture(6)]]) {
    return emitted(in, mesh, glowSheet);
}

fragment half4 glowCutoutFragment(GlowVaryings in [[stage_in]], constant MeshUniforms &mesh [[buffer(2)]], texture2d<half> sheet [[texture(0)]],
                                  texture2d<half> glowSheet [[texture(6)]]) {
    half4 light = emitted(in, mesh, glowSheet);
    if (sampleTile(sheet, in.uv, in.area, mesh.tileSize).a < 0.5h) discard_fragment();
    return light;
}

/// Glass that shines adds to whatever is behind it.
fragment half4 glowGlassFragment(GlowVaryings in [[stage_in]], constant MeshUniforms &mesh [[buffer(2)]], texture2d<half> sheet [[texture(0)]],
                                 texture2d<half> glowSheet [[texture(6)]]) {
    half4 light = emitted(in, mesh, glowSheet);
    if (mesh.hasGlow == 0 || mesh.hasGlass == 0 || sampleTile(sheet, in.uv, in.area, mesh.tileSize).a >= 0.5h) discard_fragment();
    return light;
}
