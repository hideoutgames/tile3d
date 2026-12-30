import Foundation
import simd
import Testing
@testable import Tile3D

/// How far something is turned and scaled, which people can read as numbers.
struct StanceTests {
    private func turn(_ axis: Int, _ degrees: Float) -> simd_float4x4 {
        var way = SIMD3<Float>.zero
        way[axis] = 1
        return simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: way))
    }

    private func part(_ matrix: simd_float4x4) -> simd_float3x3 { simd_float3x3(matrix.columns.0.xyz, matrix.columns.1.xyz, matrix.columns.2.xyz) }

    private func gap(_ a: simd_float3x3, _ b: simd_float3x3) -> Float {
        max(simd_distance(a.columns.0, b.columns.0), simd_distance(a.columns.1, b.columns.1), simd_distance(a.columns.2, b.columns.2))
    }

    /// Steps of a handle read like the steps, all the way around.
    @Test(arguments: 0..<3) func handlesReadLikeTheyAre(axis: Int) {
        var stance: Stance?
        for step in 1...24 {
            stance = stance.after(turn(axis, 15))
            var expected = SIMD3<Float>.zero
            expected[axis] = remainder(Float(step) * 15, 360)
            if step == 12 { expected[axis] = 180 }
            #expect((stance?.turn ?? .zero) == expected && (stance?.scale ?? .one) == .one)
        }
        // Nothing has to be saved for something that stands as it was made.
        #expect(stance == nil && Stance?.none.after(simd_float4x4(translation: SIMD3(1, 2, 3))) == nil)
    }

    @Test func numbersAndTilesSayTheSame() {
        var random = SeededGenerator(seed: 3)
        for _ in 0..<300 {
            var stance = Stance(), real = matrix_identity_float3x3
            for _ in 0..<12 {
                let step = [
                    turn(.random(in: 0..<3, using: &random), [15, 45, 90, -90, 180].randomElement(using: &random)!), turn(.random(in: 0..<3, using: &random), .random(in: -180...180, using: &random)),
                    simd_float4x4(scale: SIMD3(repeating: .random(in: 0.5...2, using: &random))), simd_float4x4(translation: SIMD3(1, 2, 3))
                ].randomElement(using: &random)!
                (stance, real) = (stance.after(step), part(step) * real)
            }
            #expect(gap(stance.directions * simd_float3x3(diagonal: stance.scale), real) / simd_length(real.columns.0) < 1e-3)
        }
    }

    /// Typing a number leads exactly there, and typing the old one leads back.
    @Test func waysLeadThereAndBack() {
        var random = SeededGenerator(seed: 4)
        for _ in 0..<1000 {
            func stance() -> Stance { Stance(turn: .random(in: -200...200, using: &random), scale: .random(in: 0.2...4, using: &random)) }
            let old = stance(), next = stance(), middle = SIMD3<Float>(3, 1, -2), way = old.way(to: next, around: middle)
            #expect(gap(part(way) * old.directions * simd_float3x3(diagonal: old.scale), next.directions * simd_float3x3(diagonal: next.scale)) < 1e-4)
            #expect(gap(part(next.way(to: old, around: .zero) * way), matrix_identity_float3x3) < 1e-4 && simd_distance(way.transform(point: middle), middle) < 1e-4)
        }
        // Right angles are exact.
        #expect(part(Stance().way(to: Stance(turn: SIMD3(0, 90, 0)), around: .zero)) == simd_float3x3(SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0)))
    }

    /// A flipped chair is not a chair with a size below zero. It turns the other way.
    @Test func flippedThingsKeepTheirSize() {
        let turned = Stance(turn: SIMD3(0, 30, 0), scale: SIMD3(1, 2, 1))
        #expect(turned.after(simd_float4x4(scale: SIMD3(-1, 1, 1))) == Stance(turn: SIMD3(0, -30, 0), scale: SIMD3(1, 2, 1)))
        #expect(turned.after(simd_float4x4(scale: SIMD3(1, -1, 1))) == turned)
        for axis in 0..<3 {
            var flip = SIMD3<Float>.one
            flip[axis] = -1
            #expect(Stance?.none.after(simd_float4x4(scale: flip)) == nil)
        }
    }
}

/// The panel with the numbers of a selection.
@MainActor struct NumbersTests {
    private typealias Field = SelectionNumbers.Field
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var project: Project { editor.project }
    private let first: UUID, second: UUID

    /// Two boxes, each an object of its own. A tile has 16 pixels.
    init() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        func box(_ size: SIMD3<Int>, at place: SIMD3<Float>) -> Mesh {
            var mesh = Mesh()
            mesh.addBlocks(at: place, count: size, size: 1, uv: { _, _ in Look.tile(0, 0) }, sheet: sheet)
            return mesh
        }
        project.layers[0].mesh = box(.one, at: .zero)
        project.objects[0].origin = SIMD3(0.5, 0, 0.5)
        var other = SceneObject(name: "Tall", origin: SIMD3(4.5, 0, 0.5), layers: [ModelLayer(name: "")])
        other.layers[0].mesh = box(SIMD3(1, 2, 1), at: SIMD3(4, 0, 0))
        project.add(other)
        (first, second) = (project.objects[0].id, project.objects[1].id)
        editor = Editor(document: ProjectDocument(project: project))
        CanvasSettings.shared.linksScale = false
        CanvasSettings.shared.clipsTexture = false
    }

    private func object(_ id: UUID) -> SceneObject { project.objects.first { $0.id == id }! }

    /// Types a number the way the keys do, digit by digit.
    private func type(_ text: String, _ row: SelectionNumbers.Row, _ axis: Int) async throws {
        modeling.beginNumber()
        for count in 1...text.count {
            if let value = Double(text.prefix(count)) { modeling.setNumber(value, Field(row: row, axis: axis)) }
            try await Task.sleep(for: .milliseconds(5))
        }
        CanvasSettings.shared.linksScale = false
    }

    private func shown(_ row: SelectionNumbers.Row) -> [Double] { (0..<3).map { modeling.number(Field(row: row, axis: $0)) ?? .nan } }

    @Test func objectsGoWhereSomebodyTypes() async throws {
        modeling.select(objects: [second])
        #expect(shown(.location) == [72, 0, 8] && shown(.rotation) == [0, 0, 0] && shown(.scale) == [100, 100, 100])
        let steps = editor.changeCount, before = object(second).bounds!
        try await type("-24.5", .location, 0)
        #expect(shown(.location) == [-24.5, 0, 8] && object(second).origin == SIMD3(-24.5 / 16, 0, 0.5))
        #expect(object(second).bounds!.min.x == before.min.x - 96.5 / 16 && object(second).bounds!.max.y == 2)
        // All of its digits are one step.
        editor.undo()
        #expect(object(second).bounds! == before && shown(.location) == [72, 0, 8] && editor.changeCount > steps)
        #expect(editor.document.history.past.isEmpty && modeling.selection.objects == [second])
    }

    /// Whatever turned or scaled an object, the numbers know it, also after it was saved. Zero brings back how it was made.
    @Test func objectsRememberHowTheyStand() async throws {
        modeling.select(objects: [second])
        let before = object(second).bounds!
        try await type("30", .rotation, 1)
        try await type("250", .scale, 1)
        try await type("400", .rotation, 2)
        #expect(shown(.rotation) == [0, 30, 400] && shown(.scale) == [100, 250, 100] && shown(.location) == [72, 0, 8])
        editor.inOneStep { editor.transformObjects([second], by: .around(object(second).origin, simd_float4x4(simd_quatf(angle: .pi / 12, axis: .up)))) }
        #expect(shown(.rotation) == [0, 45, 40] && shown(.scale) == [100, 250, 100])
        let copy = try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(object(second)))
        #expect(copy.stance == object(second).stance && copy.stance?.turn == SIMD3(0, 45, 40) && object(first).stance == nil)
        for (row, text, axis) in [(SelectionNumbers.Row.rotation, "0", 1), (.rotation, "0", 2), (.scale, "100", 1)] { try await type(text, row, axis) }
        let after = object(second).bounds!
        #expect(object(second).stance == nil && simd_distance(after.min, before.min) < 1e-4 && simd_distance(after.max, before.max) < 1e-4 && object(second).origin == SIMD3(4.5, 0, 0.5))
    }

    /// Files from before know nothing about it.
    @Test func oldFilesStandAsTheyAre() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(object(second))) as? [String: Any])
        #expect(json["stance"] == nil)
        json["stance"] = nil
        #expect(try JSONDecoder().decode(SceneObject.self, from: JSONSerialization.data(withJSONObject: json)).stance == nil)
    }

    /// A turned thing grows along its own sides, so a box stays a box.
    @Test func turnedThingsGrowAlongTheirSides() async throws {
        modeling.select(objects: [second])
        try await type("45", .rotation, 1)
        try await type("300", .scale, 0)
        let mesh = object(second).layers[0].mesh, lengths = Set(mesh.uniqueEdges.map { (simd_distance(mesh.position($0.a), mesh.position($0.b)) * 100).rounded() / 100 })
        #expect(lengths == [1, 3] && shown(.scale) == [300, 100, 100] && shown(.rotation) == [0, 45, 0])
        #expect(mesh.faces.indices.allSatisfy { face in mesh.faces[face].edges.count == 4 })
    }

    @Test func linkedSidesKeepTheirProportions() async throws {
        modeling.select(objects: [second])
        try await type("50", .scale, 0)
        #expect(shown(.scale) == [50, 100, 100])
        CanvasSettings.shared.linksScale = true
        try await type("150", .scale, 0)
        #expect(shown(.scale) == [150, 300, 300])
        let bounds = object(second).bounds!
        #expect(simd_distance(bounds.max - bounds.min, SIMD3(1.5, 6, 3)) < 1e-4 && bounds.min.y == 0)
    }

    @Test func layersHaveNumbersToo() async throws {
        editor.activate(second)
        let layer = project.layers[0].id
        // On its own, it would be the same as its object.
        editor.inOneStep { editor.change { $0.layers.append(ModelLayer(name: "Neighbor")) } }
        modeling.select(layers: [layer])
        #expect(shown(.location) == [72, 0, 8])
        try await type("90", .rotation, 0)
        // The next number goes on from the same point, although the layer lies on its side now.
        #expect(shown(.location) == [72, 0, 8] && shown(.rotation) == [90, 0, 0])
        try await type("0", .rotation, 0)
        #expect(project.layers[0].stance == nil && project.layers[0].mesh.bounds! == (SIMD3(4, 0, 0), SIMD3(5, 2, 1)))
        try await type("32", .location, 1)
        #expect(project.layers[0].mesh.bounds!.min == SIMD3(4, 2, 0) && object(second).origin == SIMD3(4.5, 0, 0.5))
        // As an object of its own, it stands the same way.
        try await type("90", .rotation, 1)
        editor.inOneStep { editor.standAlone([layer]) }
        #expect(project.activeObject.stance?.turn == SIMD3(0, 90, 0))
    }

    /// Several things have no turn of their own. Theirs begins at zero and goes on until something else is done.
    @Test func severalObjectsMoveTogether() async throws {
        modeling.select(objects: [first, second])
        #expect(shown(.location) == [40, 0, 8] && shown(.rotation) == [0, 0, 0])
        try await type("90", .rotation, 1)
        #expect(shown(.rotation) == [0, 90, 0] && shown(.location) == [40, 0, 8])
        #expect(simd_distance(object(first).origin, SIMD3(2.5, 0, 2.5)) < 1e-5 && object(first).stance?.turn == SIMD3(0, 90, 0) && object(second).stance?.turn == SIMD3(0, 90, 0))
        try await type("180", .rotation, 1)
        #expect(simd_distance(object(first).origin, SIMD3(4.5, 0, 0.5)) < 1e-5)
        modeling.clearSelection()
        #expect(modeling.numbers == nil)
        modeling.select(objects: [first, second])
        #expect(shown(.rotation) == [0, 0, 0])
        modeling.select(objects: [first])
        #expect(shown(.rotation) == [0, 180, 0])
    }

    @Test func pointsAndTilesHaveAPlace() async throws {
        editor.activate(first)
        let mesh = project.layers[0].mesh
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: [mesh.vertex(at: SIMD3(1, 1, 1))!])
        #expect(shown(.location) == [16, 16, 16] && !modeling.canType(.rotation) && !modeling.canType(.scale) && modeling.canType(.location))
        try await type("20", .location, 1)
        #expect(project.layers[0].mesh.vertex(at: SIMD3(1, 1.25, 1)) != nil && project.layers[0].mesh.faces.count == 6 && shown(.location) == [16, 20, 16])
        editor.undo()
        #expect(project.layers[0].mesh.vertices == mesh.vertices && modeling.selection.points.count == 1)

        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: [mesh.faces.indices.first { mesh.normal(of: $0).y > 0.9 }!])
        #expect(shown(.location) == [8, 16, 8] && modeling.canType(.scale))
        try await type("50", .scale, 0)
        try await type("45", .rotation, 1)
        #expect(shown(.scale) == [50, 100, 100] && shown(.rotation) == [0, 45, 0] && shown(.location) == [8, 16, 8])
        // Back again in the other order.
        try await type("100", .scale, 0)
        try await type("0", .rotation, 1)
        let back = project.layers[0].mesh
        #expect(back.vertices.count == mesh.vertices.count && mesh.vertices.allSatisfy { old in back.vertices.contains { simd_distance($0.position, old.position) < 1e-4 } })
        // Something else in between begins anew.
        try await type("45", .rotation, 1)
        editor.inOneStep { editor.changeMesh { $0.updateFaces { _, face in face.isSmooth = true } } }
        #expect(shown(.rotation) == [0, 0, 0])
    }

    /// Points on a mirror stay there, and the numbers tell the truth about it.
    @Test func mirrorsAreFollowed() async throws {
        editor.activate(first)
        editor.mirror.isOn = true
        modeling.elementKind = .point
        let mesh = project.layers[0].mesh
        modeling.selection = ModelSelection(points: [mesh.vertex(at: SIMD3(1, 1, 1))!])
        try await type("24", .location, 0)
        #expect(project.layers[0].mesh.bounds! == (SIMD3(-0.5, 0, 0), SIMD3(1.5, 1, 1)) && shown(.location) == [24, 16, 16])
    }

    /// While the handles move the origin, so do the numbers.
    @Test func theOriginHasAPlace() async throws {
        modeling.select(objects: [second])
        modeling.movesOrigin = true
        #expect(modeling.canType(.location) && !modeling.canType(.rotation))
        let bounds = object(second).bounds!
        try await type("64", .location, 0)
        #expect(object(second).origin == SIMD3(4, 0, 0.5) && object(second).bounds! == bounds && shown(.location) == [64, 0, 8])
    }

    @Test(arguments: [1e45, -1e45, 1e12, .infinity, .nan]) func numbersStopSomewhere(_ number: Double) async throws {
        modeling.select(objects: [second])
        for row in SelectionNumbers.Row.allCases {
            modeling.beginNumber()
            modeling.setNumber(number, Field(row: row, axis: 0))
            try await Task.sleep(for: .milliseconds(5))
            let bounds = object(second).bounds!, size = bounds.max - bounds.min
            #expect(simd_abs(object(second).origin).max() <= Transformation.reach && size.max() <= Transformation.reach * 1.01 && size.min() > 0 && shown(row).allSatisfy(\.isFinite), "\(row)")
            modeling.setNumber(row == .scale ? 100 : 0, Field(row: row, axis: 0))
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(object(second).stance == nil && object(second).origin == SIMD3(0, 0, 0.5))
    }

    /// Every linked copy has a stance of its own, and shares everything else.
    @Test func linkedCopiesStandOnTheirOwn() async throws {
        modeling.select(objects: [second])
        editor.inOneStep { modeling.duplicateWhole(linked: true) }
        let copy = try #require(modeling.selection.objects.first)
        #expect(copy != second)
        try await type("90", .rotation, 1)
        editor.activate(second)
        editor.inOneStep { editor.changeMesh { $0.updateFaces { _, face in face.isSmooth = true } } }
        #expect(object(copy).layers[0].mesh.faces.allSatisfy(\.isSmooth) && object(copy).stance?.turn == SIMD3(0, 90, 0) && object(second).stance == nil)
        #expect(object(copy).layers[0].stance?.turn == SIMD3(0, 90, 0) && object(second).layers[0].stance == nil)
    }
}
