import CoreGraphics

/// How a screen divides its canvas. The phone layouts are tall single columns;
/// on a wide, landscape canvas — an iPhone Duo unfolded, an iPad held sideways,
/// any phone on its side — a single column stretches the question card and the
/// answer bars across the whole width while height is scarce. Wide canvases get
/// two columns instead: the question and score on the left, the thing you touch
/// (a 2x2 answer grid, the card grid) on the right.
///
/// Decided from the size the screen is actually given rather than the size
/// class, because the Duo's inner panel, a Mac window, and an iPad in Split
/// View all report `.regular` while being very different shapes.
enum PlayLayout {
    /// Landscape enough, and big enough, for two columns. 1.25 clears the
    /// squarish canvases that read better stacked; the floors keep a phone on
    /// its side with a sliver of height from being split into columns too
    /// narrow to use.
    static func isWide(_ size: CGSize) -> Bool {
        size.width >= size.height * 1.25 && size.height >= 400 && size.width >= 600
    }
}
