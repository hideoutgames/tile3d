import CoreGraphics

/// How a sheet sits in the panel while nobody zooms: every column from side to side, and as many whole rows as fit.
nonisolated struct SheetFit: Equatable {
    /// Room around the sheet, so that the outline of a tile at its rim is never cut off.
    static let margin: CGFloat = 8
    /// A sheet with only one or two columns does not have to fill the panel.
    private static let largestTile: CGFloat = 128

    /// Points per pixel.
    let scale: CGFloat
    /// The size of all whole tiles together, in pixels.
    let pixels: CGSize
    /// Height of the view, with margins.
    let height: CGFloat

    init(columns: Int, rows: Int, tileSize: Int, width: CGFloat, maxHeight: CGFloat) {
        pixels = CGSize(width: columns * tileSize, height: rows * tileSize)
        scale = min(max(width - Self.margin * 2, 1) / pixels.width, Self.largestTile / CGFloat(tileSize))
        let tile = scale * CGFloat(tileSize), whole = tile * CGFloat(rows), room = maxHeight - Self.margin * 2
        // A long strip gets enough height to be useful once someone zooms in.
        let least = min(CGFloat(rows) * 32, 64)
        height = (whole <= room ? max(whole, least) : max((room / tile).rounded(.down), 1) * tile) + Self.margin * 2
    }

    init(_ sheet: Sheet, width: CGFloat, maxHeight: CGFloat) {
        self.init(columns: sheet.columns, rows: sheet.rowsToChoose, tileSize: sheet.tileSize, width: width, maxHeight: maxHeight)
    }
}
