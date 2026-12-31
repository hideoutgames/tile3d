#include <metal_stdlib>
using namespace metal;

/// Everything about the flat sheet is drawn by one shader, so that moving and zooming costs nothing but this.
struct SheetUniforms {
    /// Top left corner in device pixels, device pixels per sheet pixel, device pixels per point.
    float4 place;
    /// Width and height of the sheet, size of its tiles or 0 without any, and whether the tile in focus has a frame.
    float4 size;
    /// The tile that is being worked on.
    float4 focus;
    /// How much everything else is dimmed, how much the tile repeats, the height of the bar at the top, and whether the grid shows.
    float4 look;
    /// Sheet pixels per square of the checkerboard, and how much of it is left before squares of twice that size take over.
    float4 squares;
    float4 background;
    float4 lightSquare;
    float4 darkSquare;
    float4 frame;
    /// How far away the picture is that shows instead of the tile in focus, and then the one that shines through it.
    float4 picture;
    /// How far away the part of the sheet is that shows around the tile in focus.
    float4 home;
    /// From 0 by day to 1 at night.
    float night;
};

struct SheetVaryings {
    float4 position [[position]];
};

vertex SheetVaryings sheetVertex(uint id [[vertex_id]]) {
    SheetVaryings out;
    out.position = float4(float2((id << 1) & 2, id & 2) * 2.0 - 1.0, 0, 1);
    return out;
}

/// One pixel of the sheet with its color multiplied by its opacity.
static float4 texel(texture2d<float> sheet, int2 place, int4 tile, bool wraps) {
    if (wraps) {
        int2 inside = (place - tile.xy) % tile.zw;
        place = tile.xy + select(inside, inside + tile.zw, inside < 0);
    }
    if (any(place < 0) || place.x >= int(sheet.get_width()) || place.y >= int(sheet.get_height())) return 0;
    float4 color = sheet.read(uint2(place));
    return float4(color.rgb * color.a, color.a);
}

/// Sharp pixels whose edges are smooth on screen, no matter how far the sheet is zoomed in.
static float4 sheetColor(texture2d<float> sheet, float2 point, float scale, int4 tile, bool wraps) {
    if (scale < 1.0) {
        int count = min(int(ceil(1.0 / scale)), 8);
        float4 sum = 0;
        for (int y = 0; y < count; y++) {
            for (int x = 0; x < count; x++) {
                float2 offset = (float2(x, y) + 0.5) / float(count) - 0.5;
                sum += texel(sheet, int2(floor(point + offset / scale)), tile, wraps);
            }
        }
        return sum / float(count * count);
    }
    float2 shifted = point - 0.5;
    int2 base = int2(floor(shifted));
    float2 blend = saturate((shifted - floor(shifted) - 0.5) * scale + 0.5);
    float4 top = mix(texel(sheet, base, tile, wraps), texel(sheet, base + int2(1, 0), tile, wraps), blend.x);
    float4 bottom = mix(texel(sheet, base + int2(0, 1), tile, wraps), texel(sheet, base + int2(1, 1), tile, wraps), blend.x);
    return mix(top, bottom, blend.y);
}

/// Coverage of lines at whole numbers, `width` device pixels wide.
static float sheetLines(float2 point, float scale, float width) {
    float2 distance = abs(fract(point - 0.5) - 0.5) * scale;
    float2 coverage = saturate(width * 0.5 + 0.5 - distance);
    return max(coverage.x, coverage.y);
}

/// The pattern that stands for empty pixels, from 0 to 1. It is a part of the sheet and moves and grows with it.
static float checkerboard(float2 point, float side, float scale) {
    // The distance to the next change in device pixels, positive on one kind of square and negative on the other.
    float2 wave = (abs(fract(point / (2.0 * side) - 0.25) - 0.5) - 0.25) * 2.0 * side * scale;
    float2 sign = clamp(wave * 2.0, -1.0, 1.0);
    return 0.5 + 0.5 * sign.x * sign.y;
}

fragment float4 sheetFragment(SheetVaryings in [[stage_in]],
                              constant SheetUniforms &view [[buffer(0)]],
                              texture2d<float> sheet [[texture(0)]],
                              texture2d<float> glow [[texture(1)]]) {
    float scale = view.place.z, unit = view.place.w, tileSize = view.size.z;
    float2 screen = in.position.xy - view.place.xy;
    float2 point = screen / scale;
    float2 fromFocus = point - view.focus.xy;
    bool hasFocus = view.focus.z > 0;
    bool inFocus = hasFocus && all(fromFocus >= 0) && all(fromFocus < view.focus.zw);
    bool repeats = hasFocus && !inFocus && view.look.y > 0 && all(fromFocus >= -view.focus.zw) && all(fromFocus < 2.0 * view.focus.zw);

    float3 color = view.background.rgb;
    float2 place = point + view.home.xy;
    bool isInside = all(place >= 0) && all(place < view.size.xy);
    if (isInside || repeats) {
        float squares = mix(checkerboard(place, view.squares.x * 2.0, scale), checkerboard(place, view.squares.x, scale), view.squares.y);
        color = mix(view.darkSquare.rgb, view.lightSquare.rgb, squares);
        // The focused tile reads across its own border too, so that a seam looks the same from both sides.
        bool wraps = repeats || (inFocus && view.look.y > 0);
        float2 shift = inFocus || repeats ? view.picture.xy : view.home.xy;
        float4 ink = sheetColor(sheet, point + shift, scale, int4(view.focus + float4(shift, 0, 0)), wraps);
        if (inFocus && any(view.picture.zw != 0)) {
            // Behind clear pixels, the picture before is faint. On top of others, only what is different shows, and even less of it.
            float4 ghost = sheetColor(sheet, point + view.picture.zw, scale, int4(view.focus + float4(view.picture.zw, 0, 0)), wraps);
            color = mix(color, ghost.rgb + color * (1.0 - ghost.a), 0.35);
            ink.rgb = mix(ink.rgb, ghost.rgb * ink.a, 0.18 * ghost.a);
        }
        color = ink.rgb + color * (1.0 - ink.a);
        if (view.night > 0) {
            // Even a faint light has to be told apart from none at all.
            float light = pow(sheetColor(glow, point + shift, scale, int4(view.focus + float4(shift, 0, 0)), wraps).a, 0.6);
            float3 dark = mix(color, float3(dot(color, float3(0.3, 0.59, 0.11))), 0.4) * float3(0.24, 0.29, 0.42);
            color = mix(color, mix(dark, color, light), view.night);
        }

        float3 line = dot(color, float3(0.3, 0.59, 0.11)) > 0.45 ? float3(0) : float3(1);
        float fine = sheetLines(point, scale, 1.0) * smoothstep(7.0, 16.0, scale / unit) * 0.14;
        if (hasFocus && !inFocus) fine = 0;
        float coarse = tileSize > 0 ? sheetLines(point / tileSize, scale * tileSize, unit) * smoothstep(5.0, 12.0, scale * tileSize / unit) * 0.4 : 0;
        if (hasFocus && (inFocus || repeats)) coarse = 0;
        color = mix(color, line, max(fine, coarse) * view.look.w);
    }
    if (hasFocus && !inFocus) {
        float dim = repeats ? mix(1.0, 0.0, view.look.y) : 1.0;
        color = mix(color, view.background.rgb, 0.74 * view.look.x * dim);
    }

    if (hasFocus) {
        // A frame just outside of the tile. While the tile repeats only its corners stay, because a line would hide the seams.
        float2 beyond = max(-fromFocus, fromFocus - view.focus.zw) * scale;
        float distance = max(beyond.x, beyond.y), width = 1.5 * unit;
        float coverage = saturate(distance + 0.5) * saturate(width - distance + 0.5);
        float2 toCorner = min(abs(fromFocus), abs(fromFocus - view.focus.zw)) / view.focus.zw;
        float corners = step(max(toCorner.x, toCorner.y), 0.14);
        color = mix(color, view.frame.rgb, coverage * view.size.w * view.look.x * mix(1.0, corners, view.look.y) * 0.85);
    }
    // Fades out below the title, which has to stay readable on any drawing.
    color = mix(color, view.background.rgb, 0.85 * (1.0 - smoothstep(0.45, 1.15, in.position.y / max(view.look.z, 1.0))));
    return float4(color, 1);
}
