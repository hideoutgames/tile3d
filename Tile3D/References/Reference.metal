#include "../Canvas/Scene.h"

/// A picture that stands in the scene.
struct Reference {
    /// The upper left corner, and the ways from there along the upper and the left edge.
    float4 corner;
    float4 right;
    float4 down;
    /// In pixels.
    float2 size;
    float opacity;
    int hasHardPixels;
};

struct ReferenceVaryings {
    float4 position [[position]];
    float2 share;
};

vertex ReferenceVaryings referenceVertex(uint id [[vertex_id]], constant Reference &reference [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]]) {
    constexpr float2 corners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };
    ReferenceVaryings out;
    out.share = corners[id];
    out.position = uniforms.viewProjection * (reference.corner + reference.right * out.share.x + reference.down * out.share.y);
    // Tiles that are drawn right on it stay in front, and so do the lines of a grid in the same place.
    out.position.z += 0.004 * uniforms.depthUnit;
    return out;
}

/// The colors of the picture without any light. They are already multiplied with their alpha.
fragment half4 referenceFragment(ReferenceVaryings in [[stage_in]], constant Reference &reference [[buffer(0)]], texture2d<half> picture [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
    float2 across = dfdx(in.share), down = dfdy(in.share), at = in.share * reference.size;
    if (reference.hasHardPixels != 0) {
        // Large pixels get edges that are one pixel of the screen soft.
        float2 seam = floor(at + 0.5), softness = min((abs(across) + abs(down)) * reference.size + 1e-4, 1.0);
        at = seam + clamp((at - seam) / softness, -0.5, 0.5);
    }
    return picture.sample(smooth, at / reference.size, gradient2d(across, down)) * half(reference.opacity);
}
