import XCTest
import StoreKitTest
import ZapCore

/// Base class for the functional UI suite. Every test launches the app in
/// DEBUG-only UI-test mode (`-UITestMode YES`): a fixture bank of 3 categories
/// × 10 questions whose correct answer is always labelled "Right n", a stub
/// Game Center player, wiped defaults, no animations and a fixed match seed —
/// so card grids are computed here from ZapCore rather than guessed.
///
/// No sleeps: every wait is a predicate expectation on visible state.
class ZapUITestCase: XCTestCase {

    /// The scheme's StoreKit configuration applies to Run only, so each UI test opens the local store itself.
    private var store: SKTestSession?

    private func openStore() {
        do {
            let session = try SKTestSession(configurationFileNamed: "Zap")
            session.resetToDefaultState()
            session.disableDialogs = true
            session.clearTransactions()
            store = session
        } catch { XCTFail("the local store did not open: \(error)") }
    }
    var app: XCUIApplication!

    /// Match seed passed to the app; Play Again uses seed + 1.
    static let seed: UInt64 = 0xCAFE
    /// Generous ceiling for state changes on a loaded CI machine; waits return
    /// as soon as the state appears.
    let timeout: TimeInterval = 20

    /// Fixture categories as the app sorts them (by title).
    static let categories = [("ui-history", "UI History"), ("ui-science", "UI Science"), ("ui-sports", "UI Sports")]

    enum GameCenter: String { case signedIn, signedOut }

    override func setUpWithError() throws {
        openStore()
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Launch

    /// How long the app holds transient states (answer reveal, Zap bust).
    enum Reveals { case normal, slow, fast }

    @discardableResult
    func launch(gameCenter: GameCenter = .signedOut, scene: String? = nil,
                reveals: Reveals = .normal, free: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestMode", "YES",
            "-UITestGameCenter", gameCenter.rawValue,
            "-UITestSeed", String(Self.seed),
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        switch reveals {
        case .normal: break
        case .slow: app.launchArguments += ["-UITestRevealSeconds", "4"]
        case .fast: app.launchArguments += ["-UITestRevealSeconds", "0.2"]
        }
        if let scene { app.launchArguments += ["-zapScene", scene] }
        // The hermetic app runs with every pack unlocked; `free` shows the free app (ui-sports is in a pack).
        if free { app.launchArguments += ["-ZapUITestFree", "1"] }
        app.launch()
        self.app = app
        return app
    }

    /// Launch and wait until the fixture bank has loaded into the menu.
    @discardableResult
    func launchToMenu(gameCenter: GameCenter = .signedOut, reveals: Reveals = .normal, free: Bool = false) -> XCUIApplication {
        let app = launch(gameCenter: gameCenter, reveals: reveals, free: free)
        assertMenuShown()
        return app
    }

    func assertMenuShown(file: StaticString = #filePath, line: UInt = #line) {
        waitForLabel(element("menu.footer.counts"), "3 categories · 30 questions", file: file, line: line)
        waitForEnabled(app.buttons["menu.solo"], file: file, line: line)
    }

    // MARK: - Elements

    /// First element of any type carrying `id`.
    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    var rightAnswer: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'game.answer.' AND label BEGINSWITH 'Right '")).firstMatch
    }

    var wrongAnswer: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'game.answer.' AND label BEGINSWITH 'Wrong '")).firstMatch
    }

    // MARK: - Waits

    func waitUntil(_ element: XCUIElement, _ format: String, args: [Any] = [], timeout: TimeInterval? = nil,
                   what: @autoclosure () -> String, file: StaticString, line: UInt) {
        let predicate = NSPredicate(format: format, argumentArray: args)
        let limit = timeout ?? self.timeout
        // waitForExistence returns as soon as the element appears, where a
        // predicate expectation only re-polls once a second — so settle
        // existence first, then check the rest (usually already true).
        if format.hasPrefix("exists == true"), !element.waitForExistence(timeout: limit) {
            XCTFail("Timed out waiting for \(what()); actual <missing>", file: file, line: line)
            return
        }
        if predicate.evaluate(with: element) { return }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: limit)
        if result != .completed {
            let actual = element.exists ? "label='\(element.label)' value='\(element.value ?? "nil")'" : "<missing>"
            XCTFail("Timed out waiting for \(what()); actual \(actual)", file: file, line: line)
        }
    }

    func waitForExists(_ e: XCUIElement, timeout: TimeInterval? = nil, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(e, "exists == true", timeout: timeout, what: "\(e) to exist", file: file, line: line)
    }

    func waitForGone(_ e: XCUIElement, timeout: TimeInterval? = nil, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(e, "exists == false", timeout: timeout, what: "\(e) to disappear", file: file, line: line)
    }

    func waitForLabel(_ e: XCUIElement, _ label: String, timeout: TimeInterval? = nil,
                      file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(e, "exists == true AND label == %@", args: [label], timeout: timeout,
                  what: "\(e) label '\(label)'", file: file, line: line)
    }

    func waitForValue(_ e: XCUIElement, _ value: String, timeout: TimeInterval? = nil,
                      file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(e, "exists == true AND value == %@", args: [value], timeout: timeout,
                  what: "\(e) value '\(value)'", file: file, line: line)
    }

    func waitForEnabled(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(e, "exists == true AND enabled == true", what: "\(e) enabled", file: file, line: line)
    }

    // MARK: - Interaction

    /// Tap once the element has a real on-screen hit point. Under heavy
    /// machine load an element can briefly report no frame (XCUITest then taps
    /// at {-1,-1} and the tap is lost), so wait for hittability first.
    func tap(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(e, "exists == true AND hittable == true", what: "\(e) hittable", file: file, line: line)
        e.tap()
    }

    /// Set a SwiftUI Toggle row to `on`: tap its switch at the trailing edge
    /// (a tap on the row's label does not toggle it). A switch tap can be
    /// dropped while a sheet is still settling, so re-tap — only while the
    /// value is still wrong — up to three times.
    func setToggle(_ toggle: XCUIElement, on: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let want = on ? "1" : "0"
        for _ in 0..<3 {
            waitUntil(toggle, "exists == true AND hittable == true", what: "\(toggle) hittable", file: file, line: line)
            if toggle.value as? String == want { return }
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -45, dy: 0)).tap()
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", want), object: toggle)
            if XCTWaiter().wait(for: [settled], timeout: 5) == .completed { return }
        }
        XCTFail("\(toggle) never reached value \(want); actual '\(toggle.value ?? "nil")'", file: file, line: line)
    }

    // MARK: - Game flow

    /// Menu → mode → category tile → first question on screen.
    func startGame(mode: String = "menu.solo", category: String = "ui-science",
                   file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons[mode])
        let tile = app.buttons["category.tile.\(category)"]
        waitForExists(tile, file: file, line: line)
        tap(tile)
        waitForRound(1, file: file, line: line)
    }

    /// The round label reads `n / 7` and the answers are live.
    func waitForRound(_ n: Int, file: StaticString = #filePath, line: UInt = #line) {
        waitForLabel(element("game.round"), "Round \(n) / 7", file: file, line: line)
        waitForEnabled(rightAnswer, file: file, line: line)
    }

    /// Answer the current question wrong; the game moves on with no draw.
    func answerWrong(file: StaticString = #filePath, line: UInt = #line) {
        tap(wrongAnswer)
    }

    /// Answer right, then wait for the press-your-luck phase.
    func answerRightIntoDraw(file: StaticString = #filePath, line: UInt = #line) {
        tap(rightAnswer)
        waitForLabel(app.buttons["draw.lock"], "Skip", file: file, line: line)
    }

    // MARK: - Card grids (computed exactly as the app does)

    /// The grid for a player's `round` (1-based) in a match seeded `seed`.
    func grid(round: Int, seed: UInt64 = ZapUITestCase.seed) -> CardGrid {
        CardGrid(seed: Match.gridSeed(rangeSeed: seed, round: round - 1))
    }

    func firstSafeSlot(round: Int) -> (slot: Int, value: Int) {
        let g = grid(round: round)
        let slot = (0..<CardGrid.size).first { !g.card(at: $0).isZap }!
        return (slot, g.card(at: slot).value)
    }

    func firstZapSlot(round: Int) -> Int {
        let g = grid(round: round)
        return (0..<CardGrid.size).first { g.card(at: $0).isZap }!
    }
}
