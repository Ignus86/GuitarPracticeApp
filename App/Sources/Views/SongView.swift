import PracticeCore
import SwiftUI
import TabModel
import TabUI

/// A song: what was read from the file (to check the import), the track to study, the saved phrases and a
/// new phrase from a bar range.
struct SongView: View {
    let songID: String
    @Environment(AppModel.self) private var model
    @State private var song: Song?
    @State private var entry: SongEntry?
    @State private var trackIndex = 0
    @State private var phrases: [Phrase] = []
    @State private var firstBar = 1
    @State private var lastBar = 1
    @State private var name = ""
    @State private var phraseToDelete: Phrase?
    @State private var backing = BackingSectionState()

    var body: some View {
        Form {
            if let song {
                info(song)
                savedPhrases
                BackingSection(songID: songID, state: backing)
                newPhrase(song)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(entry?.title ?? "")
        .backingPresentations(songID: songID, state: backing, app: model)
        .task { await load() }
        .confirmationDialog("song.phrase.delete.title",
                            isPresented: Binding(get: { phraseToDelete != nil }, set: { if !$0 { phraseToDelete = nil } }),
                            titleVisibility: .visible, presenting: phraseToDelete) { phrase in
            Button("song.phrase.delete.confirm", role: .destructive) {
                Task {
                    try? await model.store.deletePhrase(id: phrase.id)
                    await reloadPhrases()
                }
            }
        } message: { _ in
            Text("song.phrase.delete.message")
        }
    }

    private var playableTracks: [Int] {
        guard let song else { return [] }
        return song.tracks.indices.filter { !song.tracks[$0].isPercussion }
    }

    @ViewBuilder
    private func info(_ song: Song) -> some View {
        Section("song.info") {
            LabeledContent("song.title", value: song.title)
                .accessibilityIdentifier("song.title")
            if !song.artist.isEmpty { LabeledContent("song.artist", value: song.artist) }
            if playableTracks.count > 1 {
                Picker("song.track", selection: $trackIndex) {
                    ForEach(playableTracks, id: \.self) { index in
                        Text(song.tracks[index].name.isEmpty ? String(localized: "song.track.unnamed \(index + 1)") : song.tracks[index].name)
                            .tag(index)
                    }
                }
            }
            if song.tracks.indices.contains(trackIndex) {
                let track = song.tracks[trackIndex]
                LabeledContent("song.tuning", value: SongText.tuning(track))
                    .accessibilityIdentifier("song.tuning")
                if track.capo > 0 { LabeledContent("song.capo", value: "\(track.capo)") }
            }
            LabeledContent("song.tempo", value: SongText.tempo(song.initialTempo))
                .accessibilityIdentifier("song.tempo")
            LabeledContent("song.bars", value: "\(song.masterBars.count)")
        }
    }

    @ViewBuilder
    private func newPhrase(_ song: Song) -> some View {
        let bars = max(song.masterBars.count, 1)
        Section("song.newPhrase") {
            Stepper(value: $firstBar, in: 1...bars) {
                Text("song.firstBar \(firstBar)")
            }
            .accessibilityIdentifier("song.firstBar")
            .onChange(of: firstBar) { _, value in if lastBar < value { lastBar = value } }
            Stepper(value: $lastBar, in: firstBar...bars) {
                Text("song.lastBar \(lastBar)")
            }
            .accessibilityIdentifier("song.lastBar")
            TextField(String(localized: "song.phraseName.placeholder \(firstBar) \(lastBar)"), text: $name)
                .accessibilityIdentifier("song.phraseName")
            Button("song.savePhrase") { Task { await savePhrase() } }
                .accessibilityIdentifier("song.savePhrase")
        }
    }

    private var savedPhrases: some View {
        Section("song.phrases") {
            if phrases.isEmpty {
                Text("song.phrases.empty").foregroundStyle(.secondary)
            }
            ForEach(phrases) { phrase in
                NavigationLink(value: Route.practice(phrase)) {
                    VStack(alignment: .leading) {
                        Text(phrase.name)
                        Text("song.phrase.bars \(phrase.firstBar + 1) \(phrase.lastBar + 1)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("song.phrase")
                .swipeActions {
                    Button("song.phrase.delete", role: .destructive) { phraseToDelete = phrase }
                }
                .contextMenu {
                    NavigationLink(value: Route.history(phrase)) {
                        Label("song.phrase.history", systemImage: "list.bullet")
                    }
                    Button("song.phrase.delete", role: .destructive) { phraseToDelete = phrase }
                }
            }
        }
    }

    private func load() async {
        do {
            song = try await model.library.song(id: songID)
        } catch {
            model.alert = .importFailedGeneric
            return
        }
        entry = try? await model.store.songs().first { $0.id == songID }
        trackIndex = song?.defaultTrackIndex ?? 0
        lastBar = min(4, song?.masterBars.count ?? 1)
        await reloadPhrases()
    }

    private func reloadPhrases() async {
        phrases = (try? await model.store.phrases(forSong: songID)) ?? []
    }

    private func savePhrase() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let phraseName = trimmed.isEmpty ? String(localized: "song.phraseName.placeholder \(firstBar) \(lastBar)") : trimmed
        let phrase = Phrase(songID: songID, name: phraseName, trackIndex: trackIndex, firstBar: firstBar - 1, lastBar: lastBar - 1)
        do {
            try await model.store.savePhrase(phrase)
            name = ""
            await reloadPhrases()
        } catch {
            model.alert = .saveFailed
        }
    }
}
