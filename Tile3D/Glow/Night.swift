import simd

nonisolated extension CanvasColors {
    /// The sky and the floor at night. Everything drawn on top has to be light then, whatever the interface looks like.
    func at(night: Float) -> CanvasColors {
        guard night > 0 else { return self }
        var result = self
        func mix(_ part: WritableKeyPath<CanvasColors, SIMD4<Float>>, _ value: SIMD4<Float>) { result[keyPath: part] = simd_mix(self[keyPath: part], value, SIMD4(repeating: night)) }
        mix(\.background, SIMD4(0.105, 0.13, 0.225, 1))
        mix(\.sky, SIMD4(0.022, 0.032, 0.085, 1))
        mix(\.ground, SIMD4(0.03, 0.04, 0.085, 1))
        mix(\.shadow, SIMD4(0, 0, 0.02, 1.4))
        mix(\.grid, SIMD4(0.7, 0.8, 1, 0.2))
        mix(\.label, .white)
        return result
    }
}
