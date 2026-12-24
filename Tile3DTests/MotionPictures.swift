import SwiftUI
import Testing
import simd
import UIKit
@testable import Tile3D

/// Every ready made motion as strips of pictures, from the side and from the front. They only exist when TILE3D_PICTURES names a folder.
@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct MotionPictures {
    private static let steps = 10

    @Test(arguments: [WeightStyle.rigid, .smooth]) func people(style: WeightStyle) throws {
        try strips(.person, [Figure.project(rows: 3), Body.small, Body.armed()], style)
    }

    @Test(arguments: [WeightStyle.rigid, .smooth]) func animals(style: WeightStyle) throws {
        try strips(.animal, [Body.dog(), Body.horse] + ["sheep", "pig", "bull"].map { name in
            var project = Project.starter(), mesh = Specimen.animals.first { $0.name == name }!.mesh(.tiled).mesh
            let sheet = project.sheets[0].id
            mesh.updateFaces { $1.sheet = sheet }
            project.layers[0].mesh = mesh
            return project
        }, style)
    }

    @Test(arguments: [WeightStyle.rigid, .smooth]) func birds(style: WeightStyle) throws {
        try strips(.bird, [Body.bird], style)
    }

    /// One file for every motion. Each model has a row from the side and one from the front.
    private func strips(_ kind: SkeletonKind, _ bodies: [Project], _ style: WeightStyle) throws {
        for motion in Motion.all(for: kind) {
            let pictures = try bodies.flatMap { body in
                let project = Self.rigged(body, kind, style)
                let clip = try #require(motion.clip(named: "", skeleton: project.skeleton, meshes: project.layers.map(\.mesh)))
                return [Float.pi / 2, 0.25].flatMap { Self.strip(project, clip, yaw: $0) }
            }
            try Body.save("\(kind)-\(motion)-\(style)", pictures, columns: Self.steps)
        }
    }

    /// The right side is darker, so that nobody has to guess which leg is which.
    private static func rigged(_ project: Project, _ kind: SkeletonKind, _ style: WeightStyle) -> Project {
        var project = project
        project.skeleton = Body.fitted(kind, project)
        project.skeleton.weightStyle = style
        project.addMissingWeights()
        let mesh = project.layers[0].mesh, right = Set(project.skeleton.bones.filter { BoneSide(name: $0.name) == .right }.map(\.id))
        project.layers[0].mesh.updateFaces { index, face in
            guard let bone = face.bone >= 0 ? Int(face.bone) : mesh.strongestBone(at: mesh.center(of: index), on: index), right.contains(bone) else { return }
            for corner in 0..<face.count { face.setTint(RGBA(r: 130, g: 130, b: 150, a: 255), at: corner) }
        }
        return project
    }

    private static func strip(_ project: Project, _ clip: Clip, yaw: Float) -> [PixelImage?] {
        let size = CGSize(width: 200, height: 200), bounds = project.bounds!
        let poses = (0..<steps).map { step in
            { (target: TrackTarget) in clip.pose(of: target, at: Double(clip.frameCount) * Double(step) / Double(clip.loops ? steps : steps - 1)) }
        }
        var camera = OrbitCamera()
        (camera.yaw, camera.pitch) = (yaw, 0.06)
        camera.fit(project.outerPoints(poses), around: (bounds.min + bounds.max) / 2, into: CGRect(origin: .zero, size: size).insetBy(dx: 14, dy: 14), of: size)
        return poses.map { pose in
            var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
            frame.apply(pose)
            return Renderer.pictures?.picture(of: frame, width: Int(size.width), height: Int(size.height), background: RGBA(r: 236, g: 236, b: 236, a: 255))
        }
    }
}
