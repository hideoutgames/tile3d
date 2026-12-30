#include "Scene.h"

// MARK: Ground

struct GroundVaryings {
    float4 position [[position]];
    float3 place;
};

vertex GroundVaryings groundVertex(uint id [[vertex_id]], constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    float2 offset = corners[id] * uniforms.light.contact.w;
    GroundVaryings out;
    out.place = uniforms.light.contact.xyz + float3(offset.x, 0, offset.y);
    out.position = uniforms.viewProjection * float4(out.place, 1);
    // Tiles that lie on the ground stay in front of it.
    out.position.z += 0.003 * uniforms.depthUnit;
    return out;
}

/// The ground as one more surface that hides what is around it.
fragment Surface groundSurfaceFragment(GroundVaryings in [[stage_in]], constant View &view [[buffer(0)]]) {
    return { -seen(view, in.place).z, uint2(packedFacing(toCamera(view, float3(0, 1, 0)), true), 0) };
}

/// How much darker the ground is at a place than it would be without the model, and how much light it gets from everything that shines.
static half groundShade(float2 pixel, float3 place, float3 inside, constant Uniforms &uniforms, constant View &view, texture2d<half> occlusionMap,
                        texture2d<float> distanceMap, texture2d<uint> facingMap, texture2d<half> contactMap, texture2d<half> lampMap, depth2d<float> shadowMap,
                        texture2d<float> lowMap, thread half3 &lamps) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 offset = (place.xz - uniforms.light.contact.xz) / uniforms.light.contact.w;
    float away = length(offset);
    if (away >= 1) return 0;
    float3 across = toCamera(view, float3(0, 0, 1)), down = toCamera(view, float3(1, 0, 0));
    half2 open = readOcclusion(pixel, seen(view, place), seen(view, inside), across, down, true, 0, uniforms, view, occlusionMap, distanceMap, facingMap, lampMap, shadowMap, lowMap, lamps);
    open.x *= 1 - 0.55h * contactMap.sample(linearSampler, offset * 0.5 + 0.5).x;
    half full = daylight(half3(0, 1, 0), uniforms.light, 1, 1, half(uniforms.night), 0).y;
    half now = withTones(daylight(half3(0, 1, 0), uniforms.light, open.x, open.y, half(uniforms.night), 0), uniforms.tones).y, edge = half(1 - smoothstep(0.8, 1.0, away));
    lamps *= edge * (0.4h + 0.6h * open.x);
    return saturate(1 - now / full) * edge;
}

/// The light of lamps on the ground, as a color on screen. The ground is not much brighter than a stone.
static half3 pool(half3 lamps, float2 pixel, float tones) {
    half3 light = min(pow(lamps * 0.22h, 1.0h / 2.2h), 1.0h);
    if (tones <= 0) return light;
    // Flat tones alone would end in a hard edge on a floor that has no pattern of its own. The faintest one would only scatter dots.
    half bright = max(light.r, max(light.g, light.b)), steps = half(tones) * 2;
    return light * (floor(max(bright * steps - 1, 0.0h) + half(spread(uint2(pixel)))) / steps / max(bright, 0.001h));
}

/// Where a whole picture lies in this image, and how softly shadows end at its edges.
struct PictureEdge {
    float2 origin;
    float2 size;
    float fade;
};

/// Darkens whatever is behind the ground. Nothing else of the ground shows.
fragment half4 groundFragment(GroundVaryings in [[stage_in]],
                              constant Uniforms &uniforms [[buffer(1)]],
                              constant float4 &tone [[buffer(2)]],
                              constant View &view [[buffer(3)]],
                              constant PictureEdge &edge [[buffer(4)]],
                              texture2d<half> occlusionMap [[texture(2)]],
                              texture2d<float> distanceMap [[texture(3)]],
                              texture2d<uint> facingMap [[texture(4)]],
                              texture2d<half> contactMap [[texture(5)]],
                              texture2d<half> lampMap [[texture(7)]],
                              depth2d<float> shadowMap [[texture(8)]],
                              texture2d<float> lowMap [[texture(9)]]) {
    half3 lamps = 0;
    half shade = groundShade(in.position.xy, in.place, in.place, uniforms, view, occlusionMap, distanceMap, facingMap, contactMap, lampMap, shadowMap, lowMap, lamps) * half(tone.a);
    // Pictures without a background must not cut a shadow off at their edge.
    if (edge.fade > 0) {
        float2 at = in.position.xy - edge.origin, inside = min(at, edge.size - at) / (edge.size * edge.fade);
        shade *= half(smoothstep(0.0, 1.0, min(inside.x, inside.y)));
    }
    if (uniforms.fog.range.z > 0) {
        half clear = half(1 - lost(-seen(uniforms.view, in.place).z, uniforms.fog, uniforms.tones));
        shade *= clear;
        lamps *= clear;
    }
    half4 dark = half4(half3(tone.rgb), 1) * shade;
    // Without a background there is no floor that light could fall on.
    if (uniforms.hasLamps <= 0 || edge.fade > 0) return dark;
    half3 light = pool(lamps, in.position.xy, uniforms.tones);
    half bright = max(light.r, max(light.g, light.b));
    return half4(light, bright) + dark * (1 - bright);
}

// MARK: Grids

struct Grid {
    float4 origin;
    float4 right;
    float4 up;
    /// The middle of the area that can be seen. The lines themselves never move.
    float4 center;
    /// The place that the grid is seen best at.
    float4 focus;
    float4 lineColor;
    /// Only the floor has axes.
    float4 rightColor;
    float4 upColor;
    /// Fills everything between the lines, for panes.
    float4 paneColor;
    float extent;
    /// The distance from the focus at which little is left.
    float reach;
    /// How long the axes are.
    float axisLength;
    /// Lines per unit for tiles and for the snapping steps in between. Zero hides the steps.
    float tilesPerUnit;
    float stepsPerUnit;
    /// How much shows below the floor.
    float belowFloor;
    int isFloor;
};

struct GridVaryings {
    float4 position [[position]];
    float3 place;
};

vertex GridVaryings gridVertex(uint id [[vertex_id]], constant Grid &grid [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {-1, -1}, {1, -1}, {-1, 1}, {1, -1}, {1, 1}, {-1, 1} };
    float2 offset = corners[id] * grid.extent;
    GridVaryings out;
    out.place = grid.center.xyz + grid.right.xyz * offset.x + grid.up.xyz * offset.y;
    out.position = uniforms.viewProjection * float4(out.place, 1);
    // Tiles on the same plane stay in front.
    out.position.z += 0.002 * uniforms.depthUnit;
    return out;
}

/// How much of a pixel a line covers that is this many pixels away.
static float2 covered(float2 distance, float width) { return clamp(width * 0.5 + 0.5 - distance, 0.0, min(width, 1.0)); }

/// Lines between tiles, stronger ones around every 8 of them and the strongest around 64. Each kind fades before its lines get too close to tell
/// them apart. From farther away there are lines around 512 tiles, then around 4096 and so on, so the grid never ends. One tile is one unit
/// here, and covers the given number of pixels.
static float gridLines(float2 cell, float2 pixels, float scale) {
    // The closest line of the finest kind that shows. Every kind is 8 times as wide as the one before. Most pixels have no line nearby.
    int2 kind = int2(clamp(ceil(log2(4 * scale / pixels) / 3), 0.0, 9.0));
    float2 step = ldexp(float2(1), kind * 3), line = round(cell / step) * step, distance = abs(cell - line) * pixels;
    if (min(distance.x, distance.y) > scale * 0.5 + 0.5) return 0;

    // Where it belongs to a stronger kind as well, that one counts. The next one is always wide enough to be there in full.
    float2 next = step * 8, own = smoothstep(4 * scale, 22 * scale, pixels * step);
    bool2 isFine = kind == 0, isNext = abs(line - round(line / next) * next) < step * 0.5, isWidest = abs(line - round(line / 64) * 64) < 0.5;
    float2 above = select(float2(0), select(float2(0.85), float2(1), isWidest || !isFine), isNext);
    float2 wide = max(select(select(float2(1), float2(0.85), kind == 1) * own, float2(0), isFine), above);
    float2 lines = max(select(float2(0), 0.55 * own, isFine) * covered(distance, scale * 0.5), wide * covered(distance, scale * 0.6));
    return max(lines.x, lines.y);
}

/// Fainter lines for the steps that things snap to.
static float stepLines(float2 cell, float2 pixels, float scale) {
    float2 lines = covered(abs(cell - round(cell)) * pixels, scale * 0.5) * smoothstep(9 * scale, 26 * scale, pixels);
    return 0.16 * max(lines.x, lines.y);
}

/// The color of the floor, not yet multiplied with its alpha.
static float4 floorColor(constant Grid &grid, float3 place, float3 across, float3 down, float scale) {
    float3 offset = place - grid.focus.xyz;
    float strength = exp(-dot(offset, offset) / (grid.reach * grid.reach));
    if (strength <= 0.01) return 0;
    float2 pixels = rsqrt(max(across.xz * across.xz + down.xz * down.xz, 1e-12));
    float lines = gridLines(place.xz * grid.tilesPerUnit, pixels / grid.tilesPerUnit, scale);
    if (grid.stepsPerUnit > grid.tilesPerUnit) lines = max(lines, stepLines(place.xz * grid.stepsPerUnit, pixels / grid.stepsPerUnit, scale));
    float4 color = float4(grid.lineColor.rgb, grid.lineColor.a * lines);

    // The axes show where the middle is, and leave the rest to the grid.
    float2 distance = abs(place.zx) * pixels.yx;
    if (min(distance.x, distance.y) < scale + 0.5) {
        float2 length = place.xz / grid.axisLength, axis = covered(distance, scale) * exp(-length * length);
        color = mix(mix(color, grid.rightColor, axis.x), grid.upColor, axis.y);
    }
    color.a *= strength;
    return color;
}

/// The color of a plane that stands in the scene like a pane of glass, not yet multiplied with its alpha.
static float4 paneColor(constant Grid &grid, float3 place, float3 across, float3 down, float scale) {
    float away = distance(place, grid.focus.xyz) / grid.reach;
    float strength = exp(-away * away) * (place.y < -1e-4 ? grid.belowFloor : 1);
    if (strength <= 0.01) return 0;

    float3 local = place - grid.origin.xyz;
    float2 cell = float2(dot(local, grid.right.xyz), dot(local, grid.up.xyz));
    float2 x = float2(dot(across, grid.right.xyz), dot(down, grid.right.xyz)), y = float2(dot(across, grid.up.xyz), dot(down, grid.up.xyz));
    float2 pixels = rsqrt(max(float2(dot(x, x), dot(y, y)), 1e-12));
    float lines = gridLines(cell * grid.tilesPerUnit, pixels / grid.tilesPerUnit, scale);
    if (grid.stepsPerUnit > grid.tilesPerUnit) lines = max(lines, stepLines(cell * grid.stepsPerUnit, pixels / grid.stepsPerUnit, scale));
    // Where the pane meets the floor.
    float rise = abs(across.y) + abs(down.y);
    if (grid.paneColor.a > 0 && rise > 1e-6) lines = max(lines, 0.9 * covered(abs(place.y) / rise, scale).x);
    float alpha = grid.lineColor.a * lines;
    return float4(grid.lineColor.rgb, (alpha + grid.paneColor.a * (1 - alpha)) * strength);
}

fragment float4 gridFragment(GridVaryings in [[stage_in]], constant Grid &grid [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]]) {
    float3 across = dfdx(in.place), down = dfdy(in.place);
    float4 color = grid.isFloor != 0 ? floorColor(grid, in.place, across, down, uniforms.lineScale) : paneColor(grid, in.place, across, down, uniforms.lineScale);
    return float4(color.rgb, 1) * color.a;
}

// MARK: Setting

struct Setting {
    float4 sky;
    float4 horizon;
    float4 ground;
    /// The size of the pool of light in the middle of the floor.
    float pool;
    /// Whether the floor shows the shadow of the model and the grid. Both can also be drawn on their own.
    int hasShadow;
    int hasGrid;
    float4 shadow;
    Grid grid;
};

/// Hides the steps between colors that are almost the same.
static float dither(float2 pixel) {
    return (fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) - 0.5) / 255;
}

/// Everything behind the model at once: the backdrop, the shadow on the floor and the grid.
fragment float4 settingFragment(FullscreenVaryings in [[stage_in]],
                                uint visible [[sample_mask]],
                                constant Uniforms &uniforms [[buffer(1)]],
                                constant Setting &setting [[buffer(2)]],
                                constant View &occlusionView [[buffer(3)]],
                                texture2d<half> occlusionMap [[texture(2)]],
                                texture2d<float> distanceMap [[texture(3)]],
                                texture2d<uint> facingMap [[texture(4)]],
                                texture2d<half> contactMap [[texture(5)]],
                                texture2d<half> lampMap [[texture(7)]],
                                depth2d<float> shadowMap [[texture(8)]],
                                texture2d<float> lowMap [[texture(9)]]) {
    constant View &view = uniforms.view;
    bool isDeep = view.spread.y > 0;
    float2 ray = view.ray.xy + view.ray.zw * in.position.xy;
    float3 along = fromCamera(view, isDeep ? float3(ray, -1) : float3(0, 0, -1));
    float3 start = view.camera[3].xyz + (isDeep ? float3(0) : fromCamera(view, float3(ray, 0)));
    float slope = along.y * rsqrt(dot(along, along));
    // Without perspective every ray points the same way, so the height on screen takes over.
    float rise = slope + (isDeep ? 0 : 0.3 - in.position.y / view.size.y * 0.6);
    float3 color = mix(setting.horizon.rgb, rise > 0 ? setting.sky.rgb : setting.ground.rgb, smoothstep(0.0, rise > 0 ? 0.7 : 0.9, abs(rise)));

    float far = -start.y / (abs(along.y) > 1e-5 ? along.y : 1e-5);
    float3 place = start + along * far, across = dfdx(place), down = dfdy(place);
    if (far > 0 || !isDeep) {
        float glow = exp(-dot(place.xz, place.xz) / (setting.pool * setting.pool));
        color = mix(color, setting.horizon.rgb, glow * smoothstep(0.02, 0.35, abs(slope)));
        if (setting.hasShadow != 0) {
            half3 lamps = 0;
            float2 shift = 0, count = 0;
            for (uint index = 0; index < 4; index++) if ((visible >> index & 1) != 0) { shift += get_sample_position(index) - 0.5; count += 1; }
            shift /= max(count, 1.0);
            float2 beside = view.ray.zw * shift;
            float3 way = along + (isDeep ? fromCamera(view, float3(beside, 0)) : float3(0)), from = start + (isDeep ? float3(0) : fromCamera(view, float3(beside, 0)));
            float3 inside = from - way * (from.y / (abs(way.y) > 1e-5 ? way.y : 1e-5));
            half shade = groundShade(in.position.xy, place, inside, uniforms, occlusionView, occlusionMap, distanceMap, facingMap, contactMap, lampMap, shadowMap, lowMap, lamps);
            color = mix(color, setting.shadow.rgb, float(shade) * setting.shadow.a);
            if (uniforms.hasLamps > 0) {
                float3 light = float3(pool(lamps, in.position.xy, uniforms.tones));
                color = light + color * (1 - light);
            }
        }
        if (setting.hasGrid != 0) {
            float4 lines = floorColor(setting.grid, place, across, down, uniforms.lineScale);
            color = mix(color, lines.rgb, lines.a);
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
        share = saturate(floor(share * gradient.tones + spread(uint2(in.position.xy))) / gradient.tones);
        noise = 0;
    }
    float4 color = mix(gradient.top, gradient.bottom, share);
    return float4(color.rgb + noise * (any(gradient.top != gradient.bottom) ? 1 : 0), 1) * color.a;
}

struct BackdropUniforms {
    /// Shows where the picture is see-through.
    float4 color;
    /// Where one of its copies is, in pixels of what is made.
    float2 origin;
    float2 size;
    int hasHardPixels;
    int isTiled;
};

/// A picture behind the model, which fills everything or repeats.
fragment float4 backdropFragment(FullscreenVaryings in [[stage_in]], constant BackdropUniforms &backdrop [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler tiled(filter::linear, mip_filter::linear, address::repeat), full(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 count = float2(picture.get_width(), picture.get_height()), step = count / backdrop.size;
    float2 at = (in.position.xy - backdrop.origin) * step;
    if (backdrop.hasHardPixels != 0) {
        // Large pixels get edges that are one pixel soft, so that they are sharp at every size.
        float2 seam = floor(at + 0.5), softness = min(step, 1.0);
        at = seam + clamp((at - seam) / softness, -0.5, 0.5);
    }
    gradient2d change(float2(1 / backdrop.size.x, 0), float2(0, 1 / backdrop.size.y));
    float4 color = backdrop.isTiled != 0 ? picture.sample(tiled, at / count, change) : picture.sample(full, at / count, change);
    return float4(color.rgb + backdrop.color.rgb * (1 - color.a), 1);
}
