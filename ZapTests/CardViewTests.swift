import XCTest
import SwiftUI
import ZapCore
@testable import Zap

@MainActor
final class CardDrawViewTests: XCTestCase {
    private let grid = CardGrid(seed: 0xCAFE)
    private var safeSlots: [Int] { (0..<CardGrid.size).filter { !grid.card(at: $0).isZap } }
    private var zapSlots: [Int] { (0..<CardGrid.size).filter { grid.card(at: $0).isZap } }

    private struct Result: Equatable { var slots: [Int]; var busted: Bool; var pot: Int }

    private func host(wide: Bool = false, preview: [Int]? = nil, flips: Flips = Flips(),
                      done: @escaping (Result) -> Void = { _ in }) -> HostedView<CardDrawView> {
        let view = CardDrawView(grid: grid, accent: .orange,
                                onComplete: { done(Result(slots: $0, busted: $1, pot: $2)) },
                                onFlip: { flips.slots.append($0) },
                                wide: wide, sidebar: wide ? AnyView(Text("SIDEBAR")) : nil, preview: preview)
        return HostedView(view, size: wide ? CGSize(width: 900, height: 500) : CGSize(width: 390, height: 844))
    }

    final class Flips { var slots: [Int] = [] }

    func testFreshBoardOffersSkipAndAZeroPot() {
        let h = host()
        XCTAssertTrue(h.hasLabel("Press your luck"))
        XCTAssertTrue(h.hasLabel("0"))
        XCTAssertNotNil(h.element(identifier: "draw.lock"))
        XCTAssertTrue(h.hasLabel(containing: "Skip"))
    }

    func testSkippingReportsAnEmptyDrawAndLocksTheBoard() {
        var result: Result?
        let h = host { result = $0 }
        XCTAssertTrue(h.tap(identifier: "draw.lock"))
        XCTAssertEqual(result, Result(slots: [], busted: false, pot: 0))
    }

    func testPreviewStartsWithSafeCardsAlreadyBanked() {
        let preview = Array(safeSlots.prefix(3)) + zapSlots   // zap slots in a preview are dropped
        let h = host(preview: preview)
        let pot = safeSlots.prefix(3).reduce(0) { $0 + grid.card(at: $1).value }
        XCTAssertTrue(h.hasLabel("\(pot)"))
        XCTAssertTrue(h.hasLabel(containing: "Lock \(pot)"))
    }

    /// SwiftUI `onTapGesture` cards are not accessibility-activatable, so card
    /// flips (safe, bust, auto-bank) are exercised by the ZapUITests suite
    /// instead; here the board's structure and the Lock/Skip path are pinned.
    func testBoardHasNineFaceDownCards() {
        let h = host()
        for slot in 0..<CardGrid.size { XCTAssertNotNil(h.element(identifier: "draw.card.\(slot)"), "slot \(slot)") }
    }

    func testPreviewFlipsOnlySafeCardsFaceUp() {
        let preview = Array(safeSlots.prefix(2))
        let h = host(preview: preview)
        let faceDown = (0..<CardGrid.size).filter { h.element(identifier: "draw.card.\($0)")?.accessibilityLabel == "Flash" }
        XCTAssertEqual(faceDown.count, CardGrid.size - 2)
        XCTAssertTrue(preview.allSatisfy { !faceDown.contains($0) })
    }

    func testWideLayoutShowsSidebarAndStillLocks() {
        var result: Result?
        let preview = [safeSlots[0]]
        let h = host(wide: true, preview: preview) { result = $0 }
        XCTAssertTrue(h.hasLabel("SIDEBAR"))
        XCTAssertTrue(h.hasLabel("Press your luck"))
        XCTAssertTrue(h.tap(identifier: "draw.lock"))
        XCTAssertEqual(result, Result(slots: preview, busted: false, pot: grid.card(at: safeSlots[0]).value))
    }
}

@MainActor
final class CardSpectatorViewTests: XCTestCase {
    private let grid = CardGrid(seed: 0xBEEF)
    private var safeSlots: [Int] { (0..<CardGrid.size).filter { !grid.card(at: $0).isZap } }
    private var zapSlots: [Int] { (0..<CardGrid.size).filter { grid.card(at: $0).isZap } }

    private func host(revealed: [Int], busted: Bool = false, live: Bool = false,
                      effects: ZapEffectsController? = nil) -> HostedView<CardSpectatorView> {
        HostedView(CardSpectatorView(grid: grid, accent: .cyan, revealed: revealed, busted: busted,
                                     bannerName: "Riley", live: live, effects: effects))
    }

    func testReplayBannerNamesTheOpponent() {
        let h = host(revealed: [])
        XCTAssertTrue(h.hasLabel("Riley's turn"))
        XCTAssertTrue(h.hasLabel("0"))
    }

    func testLiveBannerSaysTheyAreDrawing() {
        XCTAssertTrue(host(revealed: [], live: true).hasLabel("Riley is drawing…"))
    }

    func testRevealedSafeCardsAccumulateIntoTheirPot() {
        let picks = Array(safeSlots.prefix(3))
        let h = host(revealed: picks)
        let pot = picks.reduce(0) { $0 + grid.card(at: $1).value }
        waitUntil("their pot \(pot)") { h.hasLabel("\(pot)") }
    }

    func testReplayStrikesTheZapAndStopsTheirPotThere() {
        let zap = zapSlots[0], safe = safeSlots[0]
        let effects = ZapEffectsController()
        let h = host(revealed: [zap, safe], busted: true, effects: effects)
        // The zap flips first (no points), then the safe card banks its value.
        waitUntil("pot after zap replay") { h.hasLabel("\(self.grid.card(at: safe).value)") }
    }

    func testReplayWithoutAnEffectsControllerStillRevealsAZap() {
        let h = host(revealed: [zapSlots[0], safeSlots[0]], busted: true, effects: nil)
        waitUntil("pot") { h.hasLabel("\(self.grid.card(at: self.safeSlots[0]).value)") }
    }

    func testLiveFlipsArriveIncrementally() {
        final class Box: ObservableObject { @Published var revealed: [Int] = [] }
        struct Wrapper: View {
            @ObservedObject var box: Box
            let grid: CardGrid
            var body: some View {
                CardSpectatorView(grid: grid, accent: .green, revealed: box.revealed, busted: false,
                                  bannerName: "Riley", live: true)
            }
        }
        let box = Box()
        let h = HostedView(Wrapper(box: box, grid: grid))
        let a = safeSlots[0], b = safeSlots[1]
        box.revealed = [a]
        waitUntil("first flip") { h.hasLabel("\(self.grid.card(at: a).value)") }
        box.revealed = [a, b]
        let pot = grid.card(at: a).value + grid.card(at: b).value
        waitUntil("both flips") { h.hasLabel("\(pot)") }
    }
}

@MainActor
final class CardDrawShowcaseTests: XCTestCase {
    private func model() -> AppModel {
        let td = TestDefaults()
        return AppModel(store: ContentStore(config: .init(manifestURL: nil, bundledPacksDirectory: nil)),
                        defaults: td.defaults)
    }

    func testPhoneShowcaseShowsRoundAndScore() {
        let h = HostedView(CardDrawShowcase().environmentObject(model()))
        XCTAssertTrue(h.hasLabel("Round 3 / 7"))
        XCTAssertTrue(h.hasLabel("You"))
        XCTAssertTrue(h.hasLabel("14"))
        XCTAssertTrue(h.hasLabel("Press your luck"))
    }

    func testWideShowcaseUsesTheSplitLayout() {
        let h = HostedView(CardDrawShowcase().environmentObject(model()), size: CGSize(width: 1000, height: 600))
        XCTAssertTrue(h.hasLabel("Round 3 / 7"))
        XCTAssertTrue(h.hasLabel("Press your luck"))
    }
}

@MainActor
final class SoundManagerTests: XCTestCase {
    private let sound = SoundManager.shared
    private var savedSound = true, savedMusic = true

    override func setUp() { savedSound = sound.soundEnabled; savedMusic = sound.musicEnabled }
    override func tearDown() { sound.soundEnabled = savedSound; sound.musicEnabled = savedMusic }

    func testTogglesPersistToDefaults() {
        sound.soundEnabled = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "zap.soundEnabled"))
        sound.soundEnabled = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "zap.soundEnabled"))
        sound.musicEnabled = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "zap.musicEnabled"))
        sound.musicEnabled = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "zap.musicEnabled"))
    }

    func testEverySFXIsPlayableAndHapticsDoNotCrash() {
        sound.soundEnabled = true
        for sfx in SoundManager.SFX.allCases {
            sound.play(sfx, volume: 0)
            XCTAssertNotNil(Bundle.main.url(forResource: sfx.rawValue, withExtension: "wav"), "\(sfx) ships in the app")
        }
        sound.haptic(success: true); sound.haptic(success: false); sound.tap()
    }

    func testMutedPlayIsANoOpAndMusicControlsAreSafeWithoutATrack() {
        sound.soundEnabled = false
        sound.play(.zap, volume: 0)
        sound.musicEnabled = true
        sound.startMusic(); sound.stopMusic()
        sound.musicEnabled = false
        sound.startMusic()   // disabled → returns early
    }
}

@MainActor
final class ZapEffectsTests: XCTestCase {
    func testControllerFiresEveryEffectWithoutAView() {
        let c = ZapEffectsController()
        c.resize(CGSize(width: 0, height: 100))   // ignored
        c.resize(CGSize(width: 400, height: 800))
        c.correct(); c.wrong(); c.zap(); c.zapStrike(atGlobal: CGPoint(x: 100, y: 200)); c.strikeLogo()
    }

    func testEffectsViewHostsAndResizesItsScene() {
        let c = ZapEffectsController()
        let h = HostedView(ZapEffectsView(controller: c), size: CGSize(width: 320, height: 480))
        h.controller.view.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        h.settle()
        c.zap(color: .red)
    }
}
