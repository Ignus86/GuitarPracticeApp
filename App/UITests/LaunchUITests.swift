import XCTest

/// Launch with an empty library and a demo file opened "from Files" (UITEST_IMPORT): the song screen shows
/// what was read, so the import can be checked. Runs on iPad and iPhone.
final class LaunchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    static var demoFile: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/demo-solo.gp").path
    }

    @MainActor
    static func launch(importing file: String? = demoFile) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        if let file { app.launchEnvironment["UITEST_IMPORT"] = file }
        app.launch()
        return app
    }

    @MainActor
    func testEmptyLibraryOffersImport() {
        let app = Self.launch(importing: nil)
        XCTAssertTrue(app.buttons["library.import"].firstMatch.waitForExistence(timeout: 15))
    }

    @MainActor
    func testImportedSongShowsTitleTuningAndTempo() {
        let app = Self.launch()
        XCTAssertTrue(app.staticTexts["Demo Solo"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["E A D G B E"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["100"].firstMatch.exists)
    }
}
