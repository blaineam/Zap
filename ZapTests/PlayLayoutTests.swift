import CoreGraphics
import XCTest
@testable import Zap

/// Which canvases get the two-column layout. The sizes are real ones, so a
/// future tweak to the thresholds has to answer for the devices it moves.
final class PlayLayoutTests: XCTestCase {
    func testWideLandscapeCanvasesSplitIntoTwoColumns() {
        let wide: [(String, CGSize)] = [
            ("iPhone Duo inner, unfolded", CGSize(width: 951, height: 669)),
            ("iPad Pro 13 landscape", CGSize(width: 1376, height: 1032)),
            ("iPhone 17 Pro Max landscape", CGSize(width: 956, height: 440)),
            ("Mac window, wide", CGSize(width: 1100, height: 700)),
        ]
        for (name, size) in wide {
            XCTAssertTrue(PlayLayout.isWide(size), "\(name) should be two columns")
        }
    }

    func testTallOrSquarishCanvasesStayStacked() {
        let stacked: [(String, CGSize)] = [
            ("iPhone Duo cover", CGSize(width: 466, height: 678)),
            ("iPhone 17 Pro Max portrait", CGSize(width: 440, height: 956)),
            ("iPad Pro 13 portrait", CGSize(width: 1032, height: 1376)),
            ("near-square Mac window", CGSize(width: 800, height: 700)),
            ("phone landscape with a sliver of height", CGSize(width: 800, height: 360)),
            ("narrow window", CGSize(width: 560, height: 400)),
        ]
        for (name, size) in stacked {
            XCTAssertFalse(PlayLayout.isWide(size), "\(name) should stay stacked")
        }
    }

    /// The Duo reserves a trailing inset for the OS clock column; the usable
    /// width left must still read as wide.
    func testDuoInnerStaysWideAfterTrailingInset() {
        XCTAssertTrue(PlayLayout.isWide(CGSize(width: 951 - 60, height: 669)))
    }
}
