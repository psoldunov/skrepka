/// Where each picture of a file stack sits in its tile — the geometry of the
/// macOS `FileIconStackView`: the front one upright and full size, the ones
/// behind it smaller, lifted, and tilted to alternating sides.
enum FileStackLayout {
    /// One picture's square and how it is placed.
    struct Layer: Equatable {
        /// Side of the square the picture is fitted into.
        let side: Int32
        /// Where the middle of the square's bottom edge lands in the tile.
        let pivotX: Double
        let pivotY: Double
        /// Clockwise tilt about that point.
        let degrees: Double
    }

    private static let frontSide = 34.0
    private static let scaleStep = 0.12
    private static let riseStep = 4.0
    private static let tiltStep = 8.0

    /// The layer `depth` places behind the front.
    ///
    /// - Parameters:
    ///   - depth: 0 for the front picture.
    ///   - metrics: The sizes in force.
    /// - Returns: Its placement in a tile of ``PaletteMetrics/stackSize``.
    static func layer(depth: Int, metrics: PaletteMetrics) -> Layer {
        let depthValue = Double(depth)
        let side = (metrics.scale.scaled(frontSide) * (1 - scaleStep * depthValue)).rounded()
        let rise = metrics.scale.scaled(riseStep) * depthValue
        let tile = metrics.stackSize
        let tilt = depth == 0 ? 0 : (depth.isMultiple(of: 2) ? -tiltStep : tiltStep)
        return Layer(
            side: Int32(side),
            pivotX: Double(tile.width) / 2,
            pivotY: (Double(tile.height) + side) / 2 - rise,
            degrees: tilt
        )
    }
}
