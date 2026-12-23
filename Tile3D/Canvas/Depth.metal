#include "Scene.h"

/// How far away the floor is at a pixel, or very far where nobody can see it.
static float floorDistance(constant View &view, float2 pixel, float ground) {
    bool isDeep = view.spread.y > 0;
    float2 ray = view.ray.xy + view.ray.zw * pixel;
    float3 along = fromCamera(view, isDeep ? float3(ray, -1) : float3(0, 0, -1)), start = view.camera[3].xyz + (isDeep ? float3(0) : fromCamera(view, float3(ray, 0)));
    float distance = (ground - start.y) / (abs(along.y) > 1e-5 ? along.y : 1e-5);
    return distance > 0 || !isDeep ? distance : 1e6;
}

/// Fog with a color of its own, on the floor and in the air behind the model.
fragment half4 fogFragment(FullscreenVaryings in [[stage_in]], constant Uniforms &uniforms [[buffer(1)]], constant float &ground [[buffer(2)]]) {
    return half4(half3(uniforms.fog.top.rgb), 1) * half(lost(floorDistance(uniforms.view, in.position.xy, ground), uniforms.fog, uniforms.tones));
}

// MARK: Blur

// Every pixel has a width: how far a single point at its place spreads when it is out of focus. In front of the sharp place it is below zero, so
// the same number tells what covers what.

struct BlurUniforms {
    /// Where this image begins in the picture, and its size.
    float2 origin;
    float2 size;
    /// The distance that is sharp, and one divided by how far the model reaches from its middle.
    float focus;
    float scale;
    /// The width at the end of the model and the widest of all, in pixels.
    float strength;
    float widest;
    float ground;
    /// How bright things are that shine, compared to white.
    float shine;
    /// How many pixels of the model make one of the picture.
    int detail;
    int levels;
    /// How many rings of samples there are around every pixel, and how many samples on each.
    int rings;
    int spokes;
    int hasOutline;
};

/// The width of places where nothing is. They are behind everything else.
constant float nothing = 1e4;

/// Close to the sharp place nearly everything stays sharp.
static float width(float distance, constant BlurUniforms &blur) {
    constexpr float calm = 0.25;
    float away = (distance - blur.focus) * blur.scale, wide = (sqrt(away * away + calm * calm) - calm) / (sqrt(1 + calm * calm) - calm);
    return copysign(min(wide * blur.strength, blur.widest), away);
}

/// How much of something still shows as it is.
static float clarity(float width) { return width >= nothing ? 1 : 1 - smoothstep(0.5, 1.5, abs(width)); }

/// Light adds up, colors on screen do not. Both are multiplied with their alpha.
static float4 toLight(float4 color) { return color.a > 0 ? float4(pow(color.rgb / color.a, 2.2) * color.a, color.a) : 0; }

static float4 onScreen(float4 light) {
    // Something bright covers what is behind it, even when only a little of it is there.
    float alpha = max(light.a, min(max(light.r, max(light.g, light.b)), 1.0));
    return alpha > 0 ? float4(pow(min(light.rgb / alpha, 1.0), 1 / 2.2) * alpha, alpha) : 0;
}

struct BlurSource {
    /// Everything that stays sharp, multiplied with how much of the pixel that is.
    float4 sharp [[color(0)]];
    float4 light [[color(1)]];
    /// The width of what is in front, how much of the pixel has one, and the square of the width. The second is a factor in the others.
    float4 front [[color(2)]];
    /// The width of what is farthest back, and how much of the pixel stays sharp.
    float2 back [[color(3)]];
};

/// Puts together what will be blurred: the model, and the outline and the shadow below it.
fragment BlurSource blurSourceFragment(FullscreenVaryings in [[stage_in]], constant BlurUniforms &blur [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]],
                                       constant Lens &lens [[buffer(2)]], constant OutlineUniforms &outline [[buffer(3)]],
                                       texture2d<float> model [[texture(0)]], depth2d<float> depths [[texture(1)]], texture2d<float> under [[texture(2)]],
                                       texture2d<float> distances [[texture(3)]], texture2d<float> shine [[texture(4)]], depth2d<float> glass [[texture(5)]]) {
    uint2 pixel = uint2(in.position.xy);
    float4 below = under.read(pixel), sum = 0, sharp = 0;
    float lower = nothing;
    if (below.a > 0.002) {
        float2 line = blur.hasOutline != 0 ? outlined(in.position.xy, outline, distances) : 0;
        lower = width(line.x > 0.05 ? line.y : floorDistance(uniforms.view, in.position.xy, blur.ground), blur);
    }
    float3 light = 0;
    float front = nothing, back = -nothing, clear = 0, pane = glass.read(pixel);
    for (int index = 0; index < blur.detail * blur.detail; index++) {
        uint2 at = pixel * blur.detail + uint2(index % blur.detail, index / blur.detail);
        float4 color = model.read(at);
        // Glass counts as soon as nothing solid is behind it.
        float depth = depths.read(at) < 1 || color.a <= 0 ? depths.read(at) : pane, own = depth < 1 ? width(away(depth, lens), blur) : lower, clarity = ::clarity(own);
        color += below * (1 - color.a);
        sum += color;
        light += shine.read(at).rgb;
        sharp += color * clarity;
        clear += clarity;
        front = min(front, own);
        back = max(back, own);
    }
    float share = 1.0 / (blur.detail * blur.detail);
    return { sharp * share, toLight(sum * share) + float4(light * share * blur.shine, 0), front < nothing ? float4(front, 1, front * front, 0) : float4(0), float2(back, clear * share) };
}

struct BlurLevel {
    float4 light [[color(0)]];
    float4 front [[color(1)]];
};

/// Half the size. Where sharp things are next to blurred ones, only the blurred ones are left, or their colors would spill over each other.
fragment BlurLevel blurShrinkFragment(FullscreenVaryings in [[stage_in]], texture2d<float> lights [[texture(0)]], texture2d<float> fronts [[texture(1)]]) {
    uint2 start = uint2(in.position.xy) * 2;
    float4 colors[4];
    float3 labels[4];
    float widest = 0;
    for (int index = 0; index < 4; index++) {
        uint2 at = start + uint2(index & 1, index >> 1);
        colors[index] = lights.read(at);
        labels[index] = fronts.read(at).xyz;
        if (labels[index].y > 0) labels[index].xz /= labels[index].y;
        if (labels[index].y > 0 && abs(labels[index].x) > abs(widest)) widest = labels[index].x;
    }
    float4 light = 0;
    float4 front = 0;
    float total = 0;
    for (int index = 0; index < 4; index++) {
        float3 label = labels[index];
        float kept = abs(widest) < 1 || label.y <= 0 ? 1 : smoothstep(0.25, 0.5, label.x / widest);
        light += colors[index] * kept;
        front += float4(label.x, 1, label.z, 0) * (label.y * kept);
        total += 1 - label.y * (1 - kept);
    }
    return { light / total, front / total };
}

/// The widest of all pixels in a tile.
fragment float blurTileFragment(FullscreenVaryings in [[stage_in]], texture2d<float> fronts [[texture(0)]]) {
    constexpr sampler exact(filter::nearest, address::clamp_to_edge, coord::pixel);
    float2 start = floor(in.position.xy) * 16;
    float widest = 0;
    for (int y = 1; y < 16; y += 2) {
        for (int x = 1; x < 16; x += 2) {
            float4 widths = abs(fronts.gather(exact, start + float2(x, y)));
            widest = max(widest, max(max(widths.x, widths.y), max(widths.z, widths.w)));
        }
    }
    return widest;
}

/// The widest of everything that may reach into a tile or one next to it.
fragment float blurReachFragment(FullscreenVaryings in [[stage_in]], constant BlurUniforms &blur [[buffer(0)]], texture2d<float> tiles [[texture(0)]]) {
    int2 tile = int2(in.position.xy), last = int2(tiles.get_width(), tiles.get_height()) - 1;
    int reach = int(ceil(blur.widest / 16)) + 1;
    float widest = 0;
    for (int y = -reach; y <= reach; y++) {
        for (int x = -reach; x <= reach; x++) {
            float width = tiles.read(uint2(clamp(tile + int2(x, y), 0, last))).x;
            if (length(max(abs(float2(x, y)) - 1.5, 0.0)) * 16 <= width) widest = max(widest, width);
        }
    }
    return widest;
}

/// Lets everything spread as far as it is out of focus.
///
/// Whatever is nearer than a pixel covers it as far as it is wide itself. Whatever is farther away only shows as far as the pixel is wide. So
/// nothing ever spills over the edge of something sharp in front of it.
fragment float4 outOfFocusFragment(FullscreenVaryings in [[stage_in]], constant BlurUniforms &blur [[buffer(0)]], texture2d<float> sharp [[texture(0)]],
                             texture2d<float> lights [[texture(1)]], texture2d<float> fronts [[texture(2)]], texture2d<float> backs [[texture(3)]],
                             texture2d<float> reach [[texture(4)]]) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 at = in.position.xy - blur.origin;
    uint2 pixel = uint2(at);
    float4 own = sharp.read(pixel);
    float2 center = backs.read(pixel).xy, nearest = fronts.read(pixel).xy;
    float wide = center.x < nothing ? abs(center.x) : 0, most = max(wide, reach.sample(smooth, at / blur.size).x);
    if (most < 0.5) return own;

    float4 front = 0, back = 0;
    // How much of the view things in front take up, which is not the same as how much of the background they hide.
    float covered = 0, widths = 0, opened = 0, inner = 0;
    // The area of everything that is not nearer, ring by ring.
    float open[16], radii[16];
    for (int ring = 0; ring <= blur.rings; ring++) {
        // The first rings are closer together, so that narrow things nearby are not missed.
        float outer = most * pow((ring + 0.5) / (blur.rings + 0.5), 1.2), radius = ring == 0 ? 0 : (inner + outer) / 2;
        int count = ring == 0 ? 1 : blur.spokes;
        float area = M_PI_F * (outer * outer - inner * inner) / count, spacing = max(sqrt(area), 1.0), level = clamp(log2(spacing), 0.0, blur.levels - 1.0);
        open[ring] = 0;
        radii[ring] = radius;
        for (int spoke = 0; spoke < count; spoke++) {
            float angle = (spoke + fract(ring * 0.618)) / count * 2 * M_PI_F;
            float2 place = (at + radius * float2(cos(angle), sin(angle))) / blur.size;
            float3 label = fronts.sample(smooth, place, metal::level(level)).xyz;
            float4 light = lights.sample(smooth, place, metal::level(level));
            float width = label.y > 0.004 ? label.x / label.y : 0;
            // Halfway between something sharp and something blurred, there is nothing with a width in between. Its color would leave a halo.
            float mixed = label.y > 0.004 ? sqrt(max(label.z / label.y - width * width, 0.0)) : 0;
            if (mixed > 0.4 + 0.1 * max(abs(width), wide)) continue;
            if (label.y > 0.004 && width < center.x - 0.25) {
                float share = saturate((abs(width) - radius) / spacing + 0.5) * area / (M_PI_F * max(width * width, 0.25)) * step(0.5, abs(width));
                front += light * share;
                covered += label.y * share;
                widths += width * label.y * share;
                open[ring] += (1 - label.y) * area;
                opened += (1 - label.y) * saturate((wide - radius) / spacing + 0.5) * area;
            } else {
                float shown = saturate((wide - radius) / spacing + 0.5) * area;
                open[ring] += area;
                back += light * shown;
                opened += shown;
            }
        }
        inner = outer;
    }
    if (covered > 0) {
        // Some of it may be hidden behind a thing that is even closer. What nobody can see is no hole, so only places count where it is known to end.
        float width = max(abs(widths) / covered, 0.5), ends = 0;
        for (int ring = 0; ring <= blur.rings; ring++) ends += open[ring] * saturate(width - radii[ring] + 0.5);
        float whole = covered > 1 ? covered : min(covered + ends / (M_PI_F * width * width), 1.0);
        front /= whole;
        covered /= whole;
    }
    bool isBehind = widths > 0 && nearest.y > 0 && abs(nearest.x) < 1;
    float4 rest = center.y > 0.004 ? toLight(own / center.y) : 0, behind = wide >= 0.5 && opened > 0 ? back / opened : rest;
    float4 blurred = front + behind * (1 - covered), clear = isBehind ? rest + front * (1 - rest.a) : front + rest * (1 - covered);
    float4 result = onScreen(mix(blurred, clear, center.y));
    // Hides the steps between tones that are almost the same.
    return float4(clamp(result.rgb + (spread(uint2(in.position.xy)) - 0.5) / 255, 0.0, result.a), result.a);
}
