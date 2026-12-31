#include "Scene.h"

/// The part of a finished picture that a piece of the model covers, and how many pixels of the piece make one of the picture.
struct PieceUniforms {
    float2 origin;
    int detail;
    /// Whether far parts of the model fade into nothing. Then something faint is not the same as only a little of something.
    int vanishes;
};

/// Averages the finer pixels of a piece.
fragment float4 pieceFragment(FullscreenVaryings in [[stage_in]], constant PieceUniforms &piece [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    uint2 start = uint2(in.position.xy - piece.origin) * piece.detail;
    float4 sum = 0;
    for (int y = 0; y < piece.detail; y++) {
        for (int x = 0; x < piece.detail; x++) sum += model.read(start + uint2(x, y));
    }
    return sum / (piece.detail * piece.detail);
}

/// Picks the color that covers most of a pixel instead of an average, so that pictures keep the palette of the tiles.
fragment float4 pixelFragment(FullscreenVaryings in [[stage_in]], constant PieceUniforms &piece [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    uint2 start = uint2(in.position.xy) * piece.detail;
    int count = min(piece.detail * piece.detail, 64);
    float4 colors[64];
    float covered = 0;
    for (int index = 0; index < count; index++) {
        colors[index] = model.read(start + uint2(index % piece.detail, index / piece.detail));
        covered += piece.vanishes != 0 ? step(0.1, colors[index].a) : colors[index].a;
    }
    if (covered < count * 0.5) return 0;
    float4 best = 0;
    int most = 0;
    for (int index = 0; index < count; index += 3) {
        float4 color = colors[index];
        if (color.a < (piece.vanishes != 0 ? 0.1 : 0.3)) continue;
        int alike = 0;
        for (int other = 0; other < count; other++) alike += length_squared(colors[other] - color) < 0.003;
        if (alike > most) {
            most = alike;
            best = color;
        }
    }
    // Glass stays clear, everything else is fully solid.
    return best.a > 0.9 ? float4(best.rgb / best.a, 1) : best;
}

// MARK: Outline

/// Finds the closest part of the model along a row, how much of its pixel it covers, the closest empty pixel, and how far away that part
/// is from the viewer.
fragment float4 rowDistanceFragment(FullscreenVaryings in [[stage_in]], constant int &reach [[buffer(0)]], constant Lens &lens [[buffer(1)]],
                                    texture2d<float> model [[texture(0)]], depth2d<float> depths [[texture(1)]]) {
    int2 pixel = int2(in.position.xy);
    float closest = 1e3, known = 1e3;
    float4 best = float4(1e3, 1, 1e3, 0);
    for (int step = -reach; step <= reach; step++) {
        int x = pixel.x + step;
        if (x < 0 || x >= int(model.get_width())) continue;
        float covered = model.read(uint2(x, pixel.y)).a;
        float distance = abs(step) + 0.5 - covered;
        if (covered <= 0.02) {
            best.z = min(best.z, float(abs(step)));
            continue;
        }
        if (distance < closest) {
            closest = distance;
            best.xy = float2(abs(step), covered);
        }
        // Thin edges of glass have a color, but no depth.
        float depth = depths.read(uint2(x, pixel.y));
        if (depth < 1 && distance < known) {
            known = distance;
            best.w = away(depth, lens);
        }
    }
    return best;
}

/// The distance to the model, to the first empty pixel around it, and from there to the viewer.
fragment float4 columnDistanceFragment(FullscreenVaryings in [[stage_in]], constant int &reach [[buffer(0)]], texture2d<float> rows [[texture(0)]]) {
    int2 pixel = int2(in.position.xy);
    float3 closest = float3(1e3, 1e3, 0);
    float known = 1e3;
    for (int step = -reach; step <= reach; step++) {
        int y = pixel.y + step;
        if (y < 0 || y >= int(rows.get_height())) continue;
        float4 row = rows.read(uint2(pixel.x, y));
        float distance = length(float2(row.x, step)) + 0.5 - row.y;
        closest.xy = min(closest.xy, float2(distance, length(float2(row.z, step))));
        if (row.w > 0 && distance < known) {
            known = distance;
            closest.z = row.w;
        }
    }
    return float4(closest, 0);
}

/// Everything around the model that is close enough. It ends just below the edge, so that glass stays clear.
fragment half4 outlineFragment(FullscreenVaryings in [[stage_in]], constant OutlineUniforms &outline [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]],
                               texture2d<float> distances [[texture(0)]]) {
    float2 found = outlined(in.position.xy, outline, distances);
    half4 color = half4(half3(outline.color.rgb), 1) * half(outline.color.a * found.x);
    return outlineInFog(color, found.y, in.position.y / uniforms.viewport.y, uniforms.fog);
}

/// The same with whole pixels.
fragment half4 pixelOutlineFragment(FullscreenVaryings in [[stage_in]], constant OutlineUniforms &outline [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]],
                                    constant Lens &lens [[buffer(2)]], texture2d<float> model [[texture(0)]], depth2d<float> depths [[texture(1)]]) {
    int2 pixel = int2(in.position.xy), size = int2(model.get_width(), model.get_height());
    int reach = int(outline.width), detail = int(depths.get_width()) / size.x, closest = reach + 1;
    if (model.read(uint2(pixel)).a > 0) return 0;
    float distance = 0;
    for (int y = -reach; y <= reach; y++) {
        for (int x = -reach; x <= reach; x++) {
            int2 other = pixel + int2(x, y);
            if (abs(x) + abs(y) >= closest || any(other < 0) || any(other >= size) || model.read(uint2(other)).a < 0.1) continue;
            closest = abs(x) + abs(y);
            float depth = 1;
            for (int index = 0; index < detail * detail; index++) depth = min(depth, depths.read(uint2(other * detail + int2(index % detail, index / detail))));
            distance = away(depth, lens);
        }
    }
    if (closest > reach) return 0;
    return outlineInFog(half4(half3(outline.color.rgb), 1) * half(outline.color.a), distance, in.position.y / uniforms.viewport.y, uniforms.fog);
}

// MARK: Copies

/// Enlarges a picture without blurring it. `area` is where it goes, in pixels.
fragment float4 copyFragment(FullscreenVaryings in [[stage_in]], constant float4 &area [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 size = float2(picture.get_width(), picture.get_height()), change = size / area.zw;
    float2 at = (in.position.xy - area.xy) * change;
    float2 seam = floor(at + 0.5);
    at = seam + clamp((at - seam) / min(change, 1.0), -0.5, 0.5);
    return picture.sample(linearSampler, at / size);
}

struct CardUniforms {
    /// What is behind a sheet with holes in it.
    float4 color;
    float2 origin;
    float2 size;
    float2 sheet;
    float radius;
    /// How far the shadow reaches. Without one, every pixel is either there or not.
    float shadow;
    float opacity;
};

/// A sheet on a card with round corners, for the corner of a picture.
fragment float4 cardFragment(FullscreenVaryings in [[stage_in]], constant CardUniforms &card [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 middle = card.origin + card.size / 2, beyond = abs(in.position.xy - middle) - card.size / 2 + card.radius;
    float away = length(max(beyond, 0.0)) + min(max(beyond.x, beyond.y), 0.0) - card.radius;
    float inside = card.shadow > 0 ? saturate(0.5 - away) : step(away, 0.0);
    float shade = card.shadow > 0 ? 0.2 * exp(-pow(max(away, 0.0) / card.shadow, 1.4)) : 0;

    // Large pixels get edges that are one pixel soft, so that they are sharp at every size.
    float2 count = float2(picture.get_width(), picture.get_height()), change = count / card.sheet, at = (in.position.xy - middle + card.sheet / 2) * change;
    float2 seam = floor(at + 0.5), place = seam + clamp((at - seam) / min(change, 1.0), -0.5, 0.5);
    float4 color = picture.sample(smooth, place / count, gradient2d(float2(1 / card.sheet.x, 0), float2(0, 1 / card.sheet.y)));
    if (any(at < 0) || any(at > count)) color = 0;
    float4 face = float4(color.rgb * color.a, color.a);
    face += card.color * (1 - face.a);
    return mix(float4(0, 0, 0, shade), face, inside) * card.opacity;
}

/// Stands for places that stay empty in the saved file.
fragment float4 checkerFragment(FullscreenVaryings in [[stage_in]], constant float4 *colors [[buffer(0)]], constant float4 &area [[buffer(1)]]) {
    int2 cell = int2(floor((in.position.xy - area.xy) / area.z));
    return colors[(cell.x + cell.y) & 1];
}

/// Fills the screen with an image that has fewer pixels.
fragment half4 enlargeFragment(FullscreenVaryings in [[stage_in]], constant float2 &size [[buffer(0)]], texture2d<half> image [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    return image.sample(linearSampler, in.position.xy / size);
}
