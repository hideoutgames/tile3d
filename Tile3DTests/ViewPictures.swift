import SwiftUI
import Testing
import UIKit
@testable import Tile3D

/// Pictures of single views for looking at them closely. They only exist when TILE3D_PICTURES names a folder.
@MainActor
enum ViewPicture {
    nonisolated static var folder: String? { ProcessInfo.processInfo.environment["TILE3D_PICTURES"] }

    static func save(_ name: String, size: CGSize, style: UIUserInterfaceStyle = .light, wait: Duration = .milliseconds(900), _ view: some View) async throws {
        guard let folder, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
        host.safeAreaRegions = []
        host.view.backgroundColor = style == .dark ? UIColor(white: 0.16, alpha: 1) : UIColor(white: 0.97, alpha: 1)
        window.rootViewController = host
        window.isHidden = false
        try await Task.sleep(for: wait)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        window.isHidden = true
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try image.pngData()?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}

@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct ViewPictures {
    private func figure() -> Editor {
        var project = Humanoid.project(isRigged: false)
        func id(_ name: String) -> UUID { project.layers.first { $0.name == name }!.id }
        for (child, parent) in [
            ("Forearm.L", "Upper Arm.L"), ("Forearm.R", "Upper Arm.R"), ("Upper Arm.L", "Spine"), ("Upper Arm.R", "Spine"), ("Head", "Spine"),
            ("Foot.L", "Shin.L"), ("Shin.L", "Thigh.L"), ("Foot.R", "Shin.R"), ("Shin.R", "Thigh.R")
        ] { project.setParent(ofLayer: id(child), to: id(parent)) }
        project.layers[project.layerIndex(id("Shin.R"))!].isVisible = false
        project.layers[project.layerIndex(id("Spine"))!].isLocked = true
        let editor = Editor(document: ProjectDocument(project: project))
        editor.activeLayerID = id("Upper Arm.L")
        return editor
    }

    @Test func layers() async throws {
        try await ViewPicture.save("view-layers", size: CGSize(width: 244, height: 420), LayersView(editor: figure()))
        try await ViewPicture.save("view-layers-dark", size: CGSize(width: 244, height: 200), style: .dark, LayersView(editor: figure()))
    }
}
