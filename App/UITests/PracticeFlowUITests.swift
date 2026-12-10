import XCTest

/// Main flow on the simulator with the fake audio device: import → phrase → practice take → result.
final class PracticeFlowUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testPhraseIsSavedPractisedAndScored() {
        let app = LaunchUITests.launch()
        XCTAssertTrue(LaunchUITests.text(of: "song.title", in: app).contains("Demo Solo"))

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

    /// Backing track: attached at import, alignment screen opens and saves, a take with the backing is scored.
    @MainActor
    func testBackingTrackIsAlignedAndPlayedWithATake() {
        let app = LaunchUITests.launch(backing: LaunchUITests.backingFile)
        XCTAssertTrue(LaunchUITests.text(of: "song.title", in: app).contains("Demo Solo"))

        let align = app.buttons["backing.align"].firstMatch
        for _ in 0..<3 where !align.exists { app.swipeUp() }
        XCTAssertTrue(align.waitForExistence(timeout: 15), "backing section without a backing track")
        XCTAssertTrue(LaunchUITests.text(of: "backing.file", in: app).contains("backing.wav"))
        align.tap()
        // The music of the fixture starts at 1 s: proposed as the start of bar 1.
        XCTAssertTrue(app.descendants(matching: .any)["backing.offset"].firstMatch.waitForExistence(timeout: 10), "alignment screen")
        let offset = { LaunchUITests.text(of: "backing.offset", in: app) }
        XCTAssertTrue(offset().contains("1.0") || offset().contains("1,0"), offset())
        app.buttons["backing.offsetNudge.3"].firstMatch.tap()                    // +0.10 s
        XCTAssertTrue(offset().contains("1.1") || offset().contains("1,1"), offset())
        app.navigationBars.buttons["Fine"].firstMatch.tap()                    // common.done

        let save = app.buttons["song.savePhrase"].firstMatch
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        save.tap()
        let phrase = app.buttons["song.phrase"].firstMatch
        XCTAssertTrue(phrase.waitForExistence(timeout: 10), "saved phrase")
        phrase.tap()

        let start = app.buttons["practice.start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15), "practice screen")
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 30)                                  // the backing is prepared first
        // The backing was prepared for this phrase (indicator shown only when it will play).
        let backingOn = app.descendants(matching: .any)["practice.backing"].firstMatch
        for _ in 0..<3 where !backingOn.exists { app.swipeUp() }
        XCTAssertTrue(backingOn.waitForExistence(timeout: 5), "backing prepared")
        start.tap()
        let percentage = app.staticTexts["result.percentage"].firstMatch
        XCTAssertTrue(percentage.waitForExistence(timeout: 40))
        XCTAssertEqual(percentage.label, "0%")
    }
}
