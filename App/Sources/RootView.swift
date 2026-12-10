import PracticeCore
import SwiftUI
import UniformTypeIdentifiers

/// Screens reachable from the library.
enum Route: Hashable {
    case song(String)
    case practice(Phrase)
    case history(Phrase)
    case settings
}

extension UTType {
    /// Guitar Pro 7/8 and Guitar Pro 5 files (declared in Info.plist so Files and Share offer the app).
    static let guitarPro = UTType(importedAs: "io.github.ignus86.guitarpractice.gp")
    static let guitarPro5 = UTType(importedAs: "io.github.ignus86.guitarpractice.gp5")
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [Route] = []

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            LibraryView()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .song(let id): SongView(songID: id)
                    case .practice(let phrase): PracticeView(phrase: phrase)
                    case .history(let phrase): HistoryView(phrase: phrase)
                    case .settings: SettingsView()
                    }
                }
        }
        .alert(model.alert.map { String(localized: $0.title) } ?? "",
               isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
               presenting: model.alert) { _ in
            Button("common.ok") {}
        } message: { alert in
            Text(alert.message)
        }
        .onChange(of: model.openSongID) { _, id in
            guard let id else { return }
            path = [.song(id)]
            model.openSongID = nil
        }
        .onChange(of: model.resumePhrase) { _, phrase in
            // "One tap and play": reopen the last phrase, ready to start.
            guard let phrase else { return }
            path = [.song(phrase.songID), .practice(phrase)]
            model.resumePhrase = nil
        }
    }
}
