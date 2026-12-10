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

    static var backingFile: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/backing.wav").path
    }

    @MainActor
    static func launch(importing file: String? = demoFile, backing: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        if let file { app.launchEnvironment["UITEST_IMPORT"] = file }
        if let backing { app.launchEnvironment["UITEST_BACKING"] = backing }
        app.launch()
        return app
    }

    @MainActor
    func testEmptyLibraryOffersImport() {
        let app = Self.launch(importing: nil)
        XCTAssertTrue(app.buttons["library.import"].firstMatch.waitForExistence(timeout: 15))
    }

    /// Label + value of an element found by accessibility identifier (a `LabeledContent` row in a Form is one
    /// combined element, its value may be in `label` or `value` depending on the iOS version).
    @MainActor
    static func text(of identifier: String, in app: XCUIApplication) -> String {
        let element = app.descendants(matching: .any)[identifier].firstMatch
        guard element.waitForExistence(timeout: 15) else { return "" }
        return element.label + " " + ((element.value as? String) ?? "")
    }

    @MainActor
    func testImportedSongShowsTitleTuningAndTempo() {
        let app = Self.launch()
        XCTAssertTrue(Self.text(of: "song.title", in: app).contains("Demo Solo"))
        XCTAssertTrue(Self.text(of: "song.tuning", in: app).contains("E A D G B E"))
        XCTAssertTrue(Self.text(of: "song.tempo", in: app).contains("100"))
    }
}
