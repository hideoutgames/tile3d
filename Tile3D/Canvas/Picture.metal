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

/// Picks one color that is really there instead of an average, so that pictures keep the palette of the tiles.
fragment float4 pixelFragment(FullscreenVaryings in [[stage_in]], constant PieceUniforms &piece [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    uint2 start = uint2(in.position.xy) * piece.detail;
    float4 sum = 0;
    for (int y = 0; y < piece.detail; y++) {
        for (int x = 0; x < piece.detail; x++) sum += model.read(start + uint2(x, y));
    }
    float covered = sum.a / (piece.detail * piece.detail);
    if (covered < 0.4) return 0;
    float3 average = sum.rgb / sum.a;
    float4 best = 0;
    float closest = INFINITY;
    for (int y = 0; y < piece.detail; y++) {
        for (int x = 0; x < piece.detail; x++) {
            float4 color = model.read(start + uint2(x, y));
            if (color.a < 0.4) continue;
            float3 difference = color.rgb / color.a - average;
            float distance = dot(difference, difference);
            if (distance < closest) {
                closest = distance;
                best = color;
            }
        }
    }
    // Glass stays clear, everything else is fully solid.
    return best.a > 0.9 ? float4(best.rgb / best.a, 1) : best;
}

// MARK: Outline

/// Finds the closest part of the model along a row, and how much of its pixel it covers.
fragment float4 rowDistanceFragment(FullscreenVaryings in [[stage_in]], constant int &reach [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    int2 pixel = int2(in.position.xy);
    float closest = 1e3;
    float2 best = float2(1e3, 1);
    for (int step = -reach; step <= reach; step++) {
        int x = pixel.x + step;
        if (x < 0 || x >= int(model.get_width())) continue;
        float covered = model.read(uint2(x, pixel.y)).a;
        float distance = abs(step) + 0.5 - covered;
        if (covered > 0.02 && distance < closest) {
            closest = distance;
            best = float2(abs(step), covered);
        }
    }
    return float4(best, 0, 0);
}

fragment float4 columnDistanceFragment(FullscreenVaryings in [[stage_in]], constant int &reach [[buffer(0)]], texture2d<float> rows [[texture(0)]]) {
    int2 pixel = int2(in.position.xy);
    float closest = 1e3;
    for (int step = -reach; step <= reach; step++) {
        int y = pixel.y + step;
        if (y < 0 || y >= int(rows.get_height())) continue;
        float2 row = rows.read(uint2(pixel.x, y)).xy;
        closest = min(closest, length(float2(row.x, step)) + 0.5 - row.y);
    }
    return closest;
}

struct OutlineUniforms {
    float4 color;
    float2 size;
    /// In pixels of the distance map.
    float width;
};

/// Everything that is close enough to the model. The model itself comes on top later.
fragment float4 outlineFragment(FullscreenVaryings in [[stage_in]], constant OutlineUniforms &outline [[buffer(0)]], texture2d<float> distances [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float distance = distances.sample(linearSampler, in.position.xy / outline.size).x;
    float perPixel = distances.get_width() / outline.size.x;
    float covered = saturate((outline.width - distance) / max(perPixel, 0.5) + 0.5);
    return float4(outline.color.rgb, 1) * (outline.color.a * covered);
}

/// The same with whole pixels.
fragment float4 pixelOutlineFragment(FullscreenVaryings in [[stage_in]], constant OutlineUniforms &outline [[buffer(0)]], texture2d<float> model [[texture(0)]]) {
    int2 pixel = int2(in.position.xy), size = int2(model.get_width(), model.get_height());
    int reach = int(outline.width);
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

struct CopyUniforms {
    /// Where the picture goes, in pixels.
    float4 area;
    float isSharp;
};

fragment float4 copyFragment(FullscreenVaryings in [[stage_in]], constant CopyUniforms &copy [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 at = (in.position.xy - copy.area.xy) / copy.area.zw;
    if (copy.isSharp > 0) {
        float2 size = float2(picture.get_width(), picture.get_height());
        return picture.read(uint2(clamp(at * size, 0.0, size - 1)));
    }
    return picture.sample(linearSampler, at);
}

/// Stands for places that stay empty in the saved file.
fragment float4 checkerFragment(FullscreenVaryings in [[stage_in]], constant float4 *colors [[buffer(0)]], constant float4 &area [[buffer(1)]]) {
    int2 cell = int2(floor((in.position.xy - area.xy) / area.z));
    return colors[(cell.x + cell.y) & 1];
}
