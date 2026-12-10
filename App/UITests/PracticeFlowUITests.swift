import XCTest

/// Main flow on the simulator with the fake audio device: import → phrase → practice take → result.
final class PracticeFlowUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testPhraseIsSavedPractisedAndScored() {
        let app = LaunchUITests.launch()
        XCTAssertTrue(app.staticTexts["Demo Solo"].firstMatch.waitForExistence(timeout: 15))

        let save = app.buttons["song.savePhrase"].firstMatch
        if !save.isHittable { app.swipeUp() }
        save.tap()
        let phrase = app.buttons["song.phrase"].firstMatch
        XCTAssertTrue(phrase.waitForExistence(timeout: 10))
        phrase.tap()

        let start = app.buttons["practice.start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 15)
        start.tap()

        // Count-in (1 bar) + 2 bars at 100 BPM ≈ 7 s; the silent fake guitar misses every note.
        let percentage = app.staticTexts["result.percentage"].firstMatch
        XCTAssertTrue(percentage.waitForExistence(timeout: 40))
        XCTAssertEqual(percentage.label, "0%")
        XCTAssertTrue(app.buttons["practice.start"].firstMatch.waitForExistence(timeout: 5))
    }
}
