import SwiftUI
import Testing
@testable import Tile3D

/// Focus Mode hides everything but the canvas, and the tool in hand goes on working.
@MainActor struct FocusModeTests {
    private static let size = CGSize(width: 1210, height: 834)

    private func editor() -> Editor {
        let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        editor.canvasFrame = CGRect(origin: .zero, size: Self.size)
        return editor
    }

    private func touch(_ place: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    /// The canvas looks the same, with the grid, the outline and the handles of what is selected.
    @Test func theCanvasStaysAsItIs() throws {
        let editor = editor()
        editor.modeling.select(objects: [editor.project.activeObjectID])
        func frame() -> SceneFrame { editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: Self.size, isPreview: false) }
        // Its mark goes with the tools.
        editor.pictureCamera.toggle()
        let before = frame()
        editor.hidesTools = true
        let after = frame()
        #expect(before.overlay.showsGrid == after.overlay.showsGrid && before.edgeOpacity == after.edgeOpacity && before.edgeOpacity > 0)
        #expect(!after.overlay.topSolids.isEmpty && after.overlay.topSolids.count == before.overlay.topSolids.count && after.overlay.topLines.count == before.overlay.topLines.count)
    }

    /// Lights and the camera have controls of their own, which nobody would see.
    @Test func whateverNeedsControlsStepsBack() {
        let editor = editor()
        editor.inOneStep { editor.lights.add() }
        #expect(editor.lights.adjusted != nil)
        editor.hidesTools = true
        #expect(editor.lights.adjusted == nil && !editor.pictureCamera.showsMark)
        let light = editor.project.lights[0].place
        #expect(!editor.lights.takes(touch(light, editor)))
        editor.hidesTools = false
        #expect(editor.lights.takes(touch(light, editor)))
        editor.pictureCamera.adjust()
        #expect(editor.pictureCamera.adjusted != nil)
        editor.hidesTools = true
        #expect(editor.pictureCamera.adjusted == nil)
    }

    /// Everything around the canvas is gone, and only one button is left, where it was before.
    @Test func onlyTheButtonStays() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene), window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.frame = CGRect(origin: .zero, size: Self.size)
        let editor = editor()
        window.rootViewController = UIHostingController(rootView: NavigationStack { EditorView(editor: editor, share: URL.temporaryDirectory) {} })
        window.isHidden = false
        defer { window.isHidden = true }
        func covers() async throws -> Int {
            // A look at the whole editor takes a while when other tests keep the machine busy.
            var last = -1, still = 0
            while still < 8 {
                try await Task.sleep(for: .milliseconds(50))
                let now = editor.references.layout.covers.count + editor.references.bars.count
                (last, still) = (now, now == last ? still + 1 : 0)
            }
            return last
        }
        let usual = try await covers(), camera = editor.settledCamera
        #expect(usual > 3)
        editor.hidesTools = true
        #expect(try await covers() == 0)
        // Nothing jumps, neither now nor on the way back.
        #expect(editor.settledCamera == camera)
        editor.hidesTools = false
        #expect(try await covers() == usual && editor.settledCamera == camera)
    }
}
