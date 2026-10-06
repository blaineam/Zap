import XCTest

/// Category picker for both local modes.
final class CategoryPickerTests: ZapUITestCase {

    func testSoloPickerListsFixtureCategories() {
        launchToMenu()
        tap(app.buttons["menu.solo"])
        waitForLabel(element("category.title"), "Solo Play")
        for (id, title) in Self.categories {
            let tile = app.buttons["category.tile.\(id)"]
            waitForExists(tile)
            XCTAssertTrue(tile.label.contains(title), "tile \(id) label '\(tile.label)'")
            XCTAssertTrue(tile.label.contains("10 Qs"), "tile \(id) label '\(tile.label)'")
        }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'category.tile.'")).count, 3)
    }

    func testPassAndPlayHeaderAndBack() {
        launchToMenu()
        tap(app.buttons["menu.passAndPlay"])
        waitForLabel(element("category.title"), "Pass N' Play")
        waitForExists(app.buttons["category.tile.ui-history"])
        tap(app.buttons["category.back"])
        assertMenuShown()
        XCTAssertFalse(element("category.title").exists)
    }
}
