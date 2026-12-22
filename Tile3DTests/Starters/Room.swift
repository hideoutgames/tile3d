import simd
@testable import Tile3D

/// A corner of a cozy room, open to the front.
enum Room {
    static func project() -> Project {
        var shell = Sculptor(), fireplace = Sculptor(), rug = Sculptor(), book = Sculptor()
        let size: Float = 80, tall: Float = 48, thick: Float = 5
        let near = size / 2, far = -size / 2
        // Floor with a stone edge
        shell.box(SIMD3(far, -6, far), SIMD3(size, 6, size)) { $0 == .top ? Tile.floor : $0 == .bottom ? Tile.cobble : $0 == .front || $0 == .right ? Tile.stoneCap : nil }

        // Two walls: the back one along x and the left one along z.
        shell.panel(SIMD3(far, 0, far), right: .right, up: .up, width: Int(size), height: Int(tall)) { column, row in
            Tile.plaster(column == 0 ? 0 : column == 4 ? 2 : 1, row)
        }
        shell.panel(SIMD3(far, 0, near), right: -.forward, up: .up, width: Int(size), height: Int(tall)) { column, row in
            switch (column, row) {
            case (1, 1): Tile.greenDoorTop
            case (1, 2): Tile.greenDoorBottom
            case (3, 1): Tile.litWindow
            default: Tile.plaster(column == 0 ? 0 : column == 4 ? 2 : 1, row)
            }
        }
        // The outside is stone, and the cut shows how thick the walls are.
        shell.panel(SIMD3(near, -6, far - thick), right: -.right, up: .up, width: Int(size + thick), height: Int(tall) + 6) { _, _ in Tile.stoneBrick }
        shell.panel(SIMD3(far - thick, -6, far - thick), right: .forward, up: .up, width: Int(size + thick), height: Int(tall) + 6) { _, _ in Tile.stoneBrick }
        shell.panel(SIMD3(near, -6, far), right: -.forward, up: .up, width: Int(thick), height: Int(tall) + 6) { _, _ in Skin(3, 4, 8, 0) }
        shell.panel(SIMD3(far - thick, -6, near), right: .right, up: .up, width: Int(thick), height: Int(tall) + 6) { _, _ in Skin(3, 4, 8, 0) }
        shell.panel(SIMD3(far - thick, tall, far), right: .right, up: -.forward, width: Int(size + thick), height: Int(thick)) { _, _ in Skin(0, 6, 0, 0) }
        shell.panel(SIMD3(far - thick, tall, near), right: .right, up: -.forward, width: Int(thick), height: Int(size)) { _, _ in Skin(0, 7, 0, 0) }

        // Fireplace in the back wall
        fireplace.box(SIMD3(-16, 0, -5), SIMD3(8, 22, 10)) { $0 == .back || $0 == .bottom || $0 == .top ? nil : Tile.stoneBrick }
        fireplace.box(SIMD3(8, 0, -5), SIMD3(8, 22, 10)) { $0 == .back || $0 == .bottom || $0 == .top ? nil : Skin(3, 4, 8, 0) }
        fireplace.box(SIMD3(-18, 22, -5), SIMD3(36, 4, 12)) { $0 == .back ? nil : Tile.stoneCap }
        fireplace.box(SIMD3(-12, 26, -5), SIMD3(24, 22, 8)) { $0 == .back || $0 == .bottom ? nil : $0 == .top ? Tile.stoneCap : Tile.stoneBrick }
        fireplace.quad([SIMD3(-8, 0, -4), SIMD3(8, 0, -4), SIMD3(8, 22, -4), SIMD3(-8, 22, -4)], x: 50, y: 162, width: 2, height: 2)
        for z in [Float(-1), 3] { fireplace.add(Piece.log(1, radius: 2), at: SIMD3(0, 0, z)) }
        // Tall flames behind, bright ones in front.
        for (x, z, height, skin) in [(Float(-3), Float(-1), Float(13), Skin(4, 9, 3, 3)), (3, 0, 10, Skin(4, 9, 3, 3)), (0, 2, 7, Skin(3, 11, 6, 6)), (-5, 2, 5, Skin(4, 9, 4, 4)), (6, 2, 4, Skin(4, 9, 4, 4))] {
            fireplace.taper(SIMD3(x, 3, z), bottom: SIMD2(5, 3), top: SIMD2(1, 1), height: height, lean: SIMD2(x < 0 ? 1 : -1, 0), skin: skin)
        }

        // A lantern and a book on the table
        book.box(SIMD3(6, 15, -5), SIMD3(6, 2, 6)) { $0 == .bottom ? nil : Tile.iron }
        book.taper(SIMD3(9, 17, -2), bottom: SIMD2(4, 4), top: SIMD2(4, 4), height: 6, skin: Skin(3, 11, 6, 5), cap: Skin(3, 11, 6, 6))
        book.box(SIMD3(-9, 15, 0), SIMD3(8, 2, 6)) { $0 == .bottom ? nil : $0 == .top ? Skin(2, 14, 3, 5) : Skin(7, 9, 11, 9) }
        book.box(SIMD3(-8, 17, 1), SIMD3(7, 2, 5)) { $0 == .bottom ? nil : $0 == .top ? Skin(4, 14, 2, 3) : Skin(4, 14, 2, 3) }
        rug.box(SIMD3(-8, 1, -8), SIMD3(16, 0, 16)) { $0 == .top ? Tile.rug : nil }
        return Scene.project("room", [
            Thing("Room", shell),
            Thing("Fireplace", at: SIMD3(24, 0, far + 5), fireplace),
            Thing("Bed", at: SIMD3(far + 12, 0, far + 17), Piece.bed()),
            Thing("Bookshelf", at: SIMD3(-5, 0, far), Piece.bookshelf()),
            Thing("Table", at: SIMD3(18, 0, 14), [.init("Table", Piece.table()), .init("Things", book)]),
            Thing("Stool", at: SIMD3(18, 0, 31), Piece.stool()),
            .chest(at: SIMD3(-28, 0, 6), quarters: 1),
            Thing("Rug", at: SIMD3(-6, 0, 10), rug),
            Thing("Plant", at: SIMD3(far + 8, 0, near - 9), Piece.pot())
        ])
    }
}
