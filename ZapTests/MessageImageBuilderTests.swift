import XCTest
import UIKit
import ZapCore
@testable import Zap

final class MessageImageBuilderTests: XCTestCase {

    private func match(p1: String = "Ava", p2: String = "Ben", rounds: Int = 3) -> Match {
        Match(categoryID: "science", totalRounds: rounds,
              player1: Player(id: "a", displayName: p1, colorHex: "FF0000"),
              player2: Player(id: "b", displayName: p2, colorHex: "00FF00"),
              rangeSeed: 7)
    }

    private func finished(_ s1: Int, _ s2: Int, rounds: Int = 1) -> Match {
        var m = match(rounds: rounds)
        for r in 0..<rounds {
            m.recordAnswer(Fixtures.answer(true, pts: s1, round: r), by: .one)
            m.recordAnswer(Fixtures.answer(true, pts: s2, round: r), by: .two)
        }
        return m
    }

    /// RGBA of the pixel at a point (in the image's point space).
    private func pixel(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) {
        let cg = image.cgImage!
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: -x * image.scale, y: -(CGFloat(cg.height) - y * image.scale))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return (Int(px[0]), Int(px[1]), Int(px[2]))
    }

    func testImageIsTheDocumentedBubbleSize() {
        let img = MessageImageBuilder.image(for: match())
        XCTAssertEqual(img.size, CGSize(width: 600, height: 360))
        XCTAssertNotNil(img.cgImage)
    }

    func testRenderingIsDeterministic() throws {
        let m = match()
        let a = try XCTUnwrap(MessageImageBuilder.image(for: m).pngData())
        let b = try XCTUnwrap(MessageImageBuilder.image(for: m).pngData())
        XCTAssertEqual(a, b, "Same match must always draw the same bubble (the decor bolts use a fixed seed)")
    }

    func testPlayerColoursDrawTheirDots() {
        let img = MessageImageBuilder.image(for: match())
        let left = pixel(img, 62, 150), right = pixel(img, 538, 150)
        XCTAssertGreaterThan(left.r, 200); XCTAssertLessThan(left.g, 80); XCTAssertLessThan(left.b, 80)
        XCTAssertGreaterThan(right.g, 200); XCTAssertLessThan(right.r, 80); XCTAssertLessThan(right.b, 80)
    }

    func testBackgroundIsTheDarkStormGradient() {
        let img = MessageImageBuilder.image(for: match())
        let corner = pixel(img, 590, 350)
        XCTAssertLessThan(corner.r + corner.g + corner.b, 330, "Margins stay dark so the badge/text read")
    }

    func testEachMatchStateDrawsADifferentBubble() throws {
        let inProgress = try XCTUnwrap(MessageImageBuilder.image(for: match()).pngData())
        let p1Wins = try XCTUnwrap(MessageImageBuilder.image(for: finished(3, 1)).pngData())
        let p2Wins = try XCTUnwrap(MessageImageBuilder.image(for: finished(1, 3)).pngData())
        let tie = try XCTUnwrap(MessageImageBuilder.image(for: finished(2, 2)).pngData())
        XCTAssertEqual(Set([inProgress, p1Wins, p2Wins, tie]).count, 4)
    }

    func testScoresAndRoundChangeTheImage() throws {
        var a = match(rounds: 3)
        a.recordAnswer(Fixtures.answer(true, pts: 3, round: 0), by: .one)
        var b = a
        b.recordAnswer(Fixtures.answer(true, pts: 2, round: 0), by: .two)
        let ia = try XCTUnwrap(MessageImageBuilder.image(for: a).pngData())
        let ib = try XCTUnwrap(MessageImageBuilder.image(for: b).pngData())
        XCTAssertNotEqual(ia, ib)
    }

    func testOverlongNamesAreTruncatedNotOverflowed() throws {
        let long = String(repeating: "W", count: 60)
        let img = MessageImageBuilder.image(for: match(p1: long, p2: long))
        XCTAssertEqual(img.size, CGSize(width: 600, height: 360))
        let short = try XCTUnwrap(MessageImageBuilder.image(for: match()).pngData())
        XCTAssertNotEqual(try XCTUnwrap(img.pngData()), short)
    }
}
