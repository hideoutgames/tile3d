import Foundation
import Testing
import simd
@testable import Tile3D

/// Runs files from other apps through the import, such as a kit from the web. Only when TILE3D_MODELS names a folder. Every folder in it with
/// models is read on its own. With TILE3D_PICTURES, a report, a picture and a file of every model go to that folder.
@MainActor @Suite(.serialized, .enabled(if: ModelKit.folder != nil))
struct RealFiles {
    @Test func everyModelComesIn() async throws {
        let folder = URL(filePath: ModelKit.folder!, directoryHint: .isDirectory), out = ViewPicture.folder.map { URL(filePath: $0, directoryHint: .isDirectory) }
        let kinds = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path() < $1.path() }
        var report = "kind\tmodel\tms\tfaces\ttriangles\tsheets\tsize\tnote\n"
        for kind in kinds {
            for source in await ModelImport.sources(in: [kind]) {
                let start = ContinuousClock.now
                do {
                    let model = try await ModelImport.read(source), time = (ContinuousClock.now - start) / .milliseconds(1), project = model.project
                    try Importing.expectUsable(project, "\(kind.lastPathComponent)/\(source.name)")
                    let meshes = project.allLayers.map(\.mesh), bounds = try #require(project.sceneBounds), size = bounds.max - bounds.min
                    let sheets = project.sheets.map { "\($0.name) \($0.width)x\($0.height)@\($0.tileSize)" }.joined(separator: ", ")
                    report += [
                        kind.lastPathComponent, source.name, String(format: "%.1f", time), "\(meshes.reduce(0) { $0 + $1.faces.count })", "\(meshes.reduce(0) { $0 + $1.triangleCount })", sheets,
                        String(format: "%.3f %.3f %.3f", size.x, size.y, size.z), model.note ?? ""
                    ].joined(separator: "\t") + "\n"
                    guard let out else { continue }
                    let name = "\(kind.lastPathComponent)-\(source.name)"
                    if let picture = await Renderer.picture(of: project, size: 160) { try picture.pngData.write(to: out.appending(path: "\(name).png")) }
                    // Exactly what came in, for tools that compare it with the original.
                    try GLBExporter.data(for: project, name: source.name, options: ExportOptions(hasCleanEdges: false)).write(to: out.appending(path: "\(name).glb"))
                } catch {
                    Issue.record("\(kind.lastPathComponent)/\(source.name): \(error.localizedDescription)")
                    report += "\(kind.lastPathComponent)\t\(source.name)\t\t\t\t\t\t\(error.localizedDescription)\n"
                }
            }
        }
        if let out { try report.write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8) }
    }
}

nonisolated enum ModelKit {
    static var folder: String? { ProcessInfo.processInfo.environment["TILE3D_MODELS"] }
}
