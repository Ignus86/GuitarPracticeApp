import Foundation
import Persistence
import PracticeCore
import SwiftUI
import TabImport

/// App entry point. Composition root: builds the modules and passes them to the screens.
@main
struct GuitarPracticeApp: App {
    @State private var model: AppModel

    init() {
        model = Self.makeModel()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.load() }
                .task { await importForUITests() }
                // Files / Share sheet: the app is registered for .gp and .gp5.
                .onOpenURL { url in Task { await model.importFile(at: url) } }
        }
    }

    /// Launch arguments used by the UI tests: `-uiTesting` (empty library in a temporary folder) and the
    /// environment variables `UITEST_IMPORT` (path of a file to import, as if opened from Files) and
    /// `UITEST_BACKING` (audio file attached to it as backing track).
    private static func makeModel() -> AppModel {
        let arguments = ProcessInfo.processInfo.arguments
        let isUITesting = arguments.contains("-uiTesting")
        let fm = FileManager.default
        let root: URL
        if isUITesting {
            root = fm.temporaryDirectory.appendingPathComponent("uitest-\(UUID().uuidString)")
        } else {
            // Application Support: in the iPad backup, not shown in the Files app.
            let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
                ?? fm.temporaryDirectory
            root = support.appendingPathComponent("Library", isDirectory: true)
        }
        let store: FilePracticeStore
        do {
            store = try FilePracticeStore(root: root)
        } catch {
            // The folder cannot be created (disk full?): keep the app usable on a temporary library.
            store = try! FilePracticeStore(root: fm.temporaryDirectory.appendingPathComponent("fallback-\(UUID().uuidString)"))
        }
        let library = SongLibrary(store: store, importer: .standard)
        var config = PracticeConfig()
        if let url = Bundle.main.url(forResource: "PracticeConfig", withExtension: "json"), let data = try? Data(contentsOf: url) {
            config = PracticeConfig.load(from: data).config
        }
        return AppModel(store: store, library: library, config: config, isUITesting: isUITesting)
    }

    private func importForUITests() async {
        guard model.isUITesting, let path = ProcessInfo.processInfo.environment["UITEST_IMPORT"] else { return }
        await model.importFile(at: URL(fileURLWithPath: path))
        // UITEST_BACKING: an audio file attached to the imported song as its backing track.
        if let backing = ProcessInfo.processInfo.environment["UITEST_BACKING"], let songID = model.openSongID {
            _ = await model.importBacking(at: URL(fileURLWithPath: backing), songID: songID)
        }
    }
}
