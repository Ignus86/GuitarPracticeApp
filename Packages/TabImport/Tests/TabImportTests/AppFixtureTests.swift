import Foundation
import Testing
@testable import TabImport

/// The demo file used by the app's UI tests (App/UITests/Fixtures/demo-solo.gp) is built from the
/// committed GPIF with the test zip writer; this test keeps both in sync and checks it imports.
struct AppFixtureTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/UITests/Fixtures")

    @Test func demoSoloMatchesItsSourceAndImports() throws {
        let gpif = try String(contentsOf: Self.fixtures.appendingPathComponent("demo-solo.gpif"), encoding: .utf8)
        var zip = TestZipWriter()
        zip.add("Content/score.gpif", gpif)
        let expected = zip.data()
        let url = Self.fixtures.appendingPathComponent("demo-solo.gp")
        if ProcessInfo.processInfo.environment["WRITE_APP_FIXTURES"] == "1" { try expected.write(to: url) }
        #expect(try Data(contentsOf: url) == expected, "Run with WRITE_APP_FIXTURES=1 to regenerate")
        let song = try TabImportService.standard.importSong(from: expected, fileExtension: "gp")
        #expect(song.title == "Demo Solo")
        #expect(song.tracks.first?.bars.count == 2)
    }
}
