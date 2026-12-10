import PracticeCore
import SwiftUI
import UniformTypeIdentifiers

/// Imported songs, with title and artist.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false

    var body: some View {
        List {
            ForEach(model.songs) { entry in
                NavigationLink(value: Route.song(entry.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.headline)
                        if !entry.artist.isEmpty {
                            Text(entry.artist).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("library.song")
            }
            .onDelete { offsets in
                let ids = offsets.map { model.songs[$0].id }
                Task { for id in ids { await model.deleteSong(id) } }
            }
        }
        .overlay {
            if model.songs.isEmpty {
                ContentUnavailableView {
                    Label("library.empty.title", systemImage: "music.note.list")
                } description: {
                    Text("library.empty.message")
                } actions: {
                    Button("library.import") { importing = true }
                        .buttonStyle(.borderedProminent)
                }
                .accessibilityIdentifier("library.empty")
            }
        }
        .navigationTitle("library.title")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: Route.settings) {
                    Label("settings.title", systemImage: "gearshape")
                }
                .accessibilityIdentifier("library.settings")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { importing = true } label: {
                    Label("library.import", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("library.import")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.guitarPro, .guitarPro5, .data]) { result in
            if case .success(let url) = result {
                Task { await model.importFile(at: url) }
            }
        }
    }
}
