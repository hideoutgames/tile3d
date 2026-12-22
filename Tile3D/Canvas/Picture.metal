#include "Scene.h"

/// The part of a finished picture that a piece of the model covers, and how many pixels of the piece make one of the picture.
struct PieceUniforms {
    float2 origin;
    int detail;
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
        covered += colors[index].a;
    }
    if (covered < count * 0.5) return 0;
    float4 best = 0;
    int most = 0;
    for (int index = 0; index < count; index += 3) {
        float4 color = colors[index];
        if (color.a < 0.3) continue;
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

/// Finds the closest part of the model along a row, how much of its pixel it covers, and the closest empty pixel.
fragment float4 rowDistanceFragment(FullscreenVaryings in [[stage_in]], constant int &reach [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    int2 pixel = int2(in.position.xy);
    float closest = 1e3;
    float3 best = float3(1e3, 1, 1e3);
    for (int step = -reach; step <= reach; step++) {
        int x = pixel.x + step;
        if (x < 0 || x >= int(model.get_width())) continue;
        float covered = model.read(uint2(x, pixel.y)).a;
        float distance = abs(step) + 0.5 - covered;
        if (covered <= 0.02) {
            best.z = min(best.z, float(abs(step)));
        } else if (distance < closest) {
            closest = distance;
            best.xy = float2(abs(step), covered);
        }
    }
    return float4(best, 0);
}

/// The distance to the model, and to the first empty pixel around it.
fragment float4 columnDistanceFragment(FullscreenVaryings in [[stage_in]], constant int &reach [[buffer(0)]], texture2d<float> rows [[texture(0)]]) {
    int2 pixel = int2(in.position.xy);
    float2 closest = 1e3;
    for (int step = -reach; step <= reach; step++) {
        int y = pixel.y + step;
        if (y < 0 || y >= int(rows.get_height())) continue;
        float3 row = rows.read(uint2(pixel.x, y)).xyz;
        closest = min(closest, float2(length(float2(row.x, step)) + 0.5 - row.y, length(float2(row.z, step))));
    }
    return float4(closest, 0, 0);
}

struct OutlineUniforms {
    float4 color;
    float2 size;
    /// In pixels of the distance map.
    float width;
};

/// Everything around the model that is close enough. It ends just below the edge, so that glass stays clear.
fragment float4 outlineFragment(FullscreenVaryings in [[stage_in]], constant OutlineUniforms &outline [[buffer(0)]], texture2d<float> distances [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 distance = distances.sample(linearSampler, in.position.xy / outline.size).xy;
    float perPixel = distances.get_width() / outline.size.x;
    float covered = saturate((outline.width - distance.x) / max(perPixel, 0.5) + 0.5) * saturate(3 - distance.y);
    return float4(outline.color.rgb, 1) * (outline.color.a * covered);
}

/// The same with whole pixels.
fragment float4 pixelOutlineFragment(FullscreenVaryings in [[stage_in]], constant OutlineUniforms &outline [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    int2 pixel = int2(in.position.xy), size = int2(model.get_width(), model.get_height());
    int reach = int(outline.width);
    if (model.read(uint2(pixel)).a > 0) return 0;
    float covered = 0;
    for (int y = -reach; y <= reach; y++) {
        for (int x = -reach; x <= reach; x++) {
            int2 other = pixel + int2(x, y);
            if (abs(x) + abs(y) > reach || any(other < 0) || any(other >= size)) continue;
            covered = max(covered, step(0.1, model.read(uint2(other)).a));
        }
    }
    return float4(outline.color.rgb, 1) * (outline.color.a * covered);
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
