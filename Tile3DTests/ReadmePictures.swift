import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// The pictures in the README. They are only drawn when TILE3D_PICTURES names a folder.
@MainActor
@Suite(.enabled(if: ViewPicture.folder != nil))
struct ReadmePictures {
    /// The same castle by day and at night, side by side.
    @Test func castle() throws {
        let side = 800, folder = URL(filePath: ViewPicture.folder!), project = Castle.lit().merged(), size = CGSize(width: side, height: side)
        let bounds = try #require(project.bounds), renderer = try #require(Renderer.pictures)
        var camera = OrbitCamera(), both = PixelImage(width: side * 2, height: side)
        (camera.yaw, camera.pitch) = (0.52, 0.42)
        camera.fit(project.outerPoints([{ _ in .rest }]), around: (bounds.min + bounds.max) / 2, into: CGRect(origin: .zero, size: size).insetBy(dx: 40, dy: 40), of: size)
        let skies: [[SIMD3<Float>]] = [[SIMD3(0.72, 0.85, 0.97), SIMD3(0.97, 0.95, 0.90)], [SIMD3(0.03, 0.05, 0.15), SIMD3(0.18, 0.24, 0.42)]]
        for (half, night) in [Float(0), 1].enumerated() {
            var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), isLit: true, night: night, colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)).at(night: night))
            frame.overlay.showsGrid = false
            let picture = try #require(renderer.picture(of: frame, width: side, height: side))
            both.edit { pixels in
                for y in 0..<side {
                    let color = simd_mix(skies[half][0], skies[half][1], SIMD3(repeating: Float(y) / Float(side))) * 255
                    let sky = RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255)
                    for x in 0..<side { pixels[y * side * 2 + half * side + x] = picture[x, y].over(sky) }
                }
            }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try both.pngData.write(to: folder.appending(path: "Castle.png"))
    }

    /// A level as a map and as a model, side by side, the way the canvas shows both.
    @Test func level() throws {
        let side = 800, folder = URL(filePath: ViewPicture.folder!), village = LevelPictures.village(), bounds = try #require(village.bounds)
        var both = PixelImage(width: side * 2, height: side), flat = LevelFlatPictures(), contour = LevelContour()
        for half in 0..<2 {
            let isMap = half == 0
            var project = village
            if isMap { flat.add(to: &project) }
            var camera = isMap ? LevelController.camera(around: bounds, cell: 1) : OrbitCamera(yaw: 0.5, pitch: 0.7)
            if !isMap { camera.frame(bounds, space: 0.98) }
            var frame = Look.frame(project, camera)
            (frame.isLit, frame.light.castsShadows, frame.overlay.showsGrid) = (!isMap, !isMap, isMap)
            if isMap { frame.overlay.still += contour.overlays(of: project.objects[0].levelStack([0, 1]), frame.colors) }
            let picture = try Look.canvas(frame, width: side / 2, height: side / 2, scale: 2)
            both.stamp(picture, x: half * side, y: 0)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try both.pngData.write(to: folder.appending(path: "Level.png"))
    }
}
