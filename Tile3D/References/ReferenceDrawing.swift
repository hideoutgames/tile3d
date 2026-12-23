import Metal
import simd

/// A picture in the scene, ready to be drawn.
struct StandingPicture {
    var stand: PictureStand
    var texture: any MTLTexture
    var opacity: Float
    var hasHardPixels: Bool
}

private nonisolated struct ReferenceUniforms {
    var corner: SIMD4<Float>
    var right: SIMD4<Float>
    var down: SIMD4<Float>
    var size: SIMD2<Float>
    var opacity: Float
    var hasHardPixels: Int32
}

extension Renderer {
    /// Draws pictures behind everything solid that is in front of them. Glass comes later, so they shine through it.
    func drawReferences(_ pictures: [StandingPicture], on encoder: MTLRenderCommandEncoder) {
        guard !pictures.isEmpty else { return }
        encoder.setRenderPipelineState(pipelines.reference)
        encoder.setDepthStencilState(pipelines.depthRead)
        for picture in pictures {
            let stand = picture.stand
            var uniforms = ReferenceUniforms(
                corner: SIMD4(stand.corners[3], 1), right: SIMD4(stand.right * stand.size.x, 0), down: SIMD4(-stand.up * stand.size.y, 0),
                size: SIMD2(Float(picture.texture.width), Float(picture.texture.height)), opacity: picture.opacity, hasHardPixels: picture.hasHardPixels ? 1 : 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<ReferenceUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ReferenceUniforms>.stride, index: 0)
            encoder.setFragmentTexture(picture.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
    }
}
