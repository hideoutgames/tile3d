import Foundation
import simd
import Testing
@testable import Tile3D

/// How long everything takes that has to do with moving tiles, on a model with 20,000 tiles and the tile set.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil))
struct MovingSpeedTests {
    @Test func movingTilesInALargeModel() throws {
        var project = Look.hills(tiles: 20_000)
        var sheet = Sheet.tileSet
        sheet.id = project.sheets[0].id
        project.sheets[0] = sheet
        let editor = Editor(document: ProjectDocument(project: project)), clock = ContinuousClock(), water = Waterside.water
        func measure(_ name: String, _ count: Int = 5, _ body: () -> Void) {
            let time = clock.measure { for _ in 0..<count { body() } } / count
            print("SPEED \(name): \(time.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2))))")
        }
        let trial = try #require(TileMotionTrial(editor, area: water))
        measure("choosing a motion", 6) { trial.choose(trial.choice == .ready(.flow) ? .ready(.ripple) : .ready(.flow)) }
        var speed = 1.0
        measure("a step of the speed", 20) {
            speed = speed == 1 ? 1.1 : 1
            trial.speed = speed
        }
        measure("the first look at the choice") { _ = trial.choice }
        trial.finish()
        measure("a change of the model with moving tiles") { editor.changeMesh { $0.updateVertices([0]) { $1.position.y += 0.01 } } }
        measure("a stroke on a moving tile") { editor.change { $0.sheets[0].layers[0].image[water.x + 1, water.y + 1] = .white } }
        measure("tiles in sight") { _ = ShownTiles(editor.project) }
        measure("rows of the sheet") { _ = editor.project.sheets[0].rowsToChoose }
        for size in [16, 32, 64, 128] {
            let tile = PixelImage(width: size, height: size, pixels: (0..<size * size).map { Sheet.tileSet.composite[48 + $0 % size % 16, $0 / size % 16] })
            measure("all motions of a tile of \(size)", 2) { for motion in TileMotion.allCases { _ = motion.pictures(of: tile, palette: project.palette) } }
        }
    }
}
