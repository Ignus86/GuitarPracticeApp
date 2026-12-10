import AVFoundation
import AudioEngine
import Observation
import PracticeCore
import SwiftUI
import TabModel
import TabUI
import UniformTypeIdentifiers

/// Plays the backing file on its own (not through the practice engine) to find bars by ear.
@MainActor
@Observable
final class BackingPreviewPlayer {
    private var player: AVAudioPlayer?
    private(set) var isPlaying = false
    private(set) var time: Double = 0
    private var ticker: Task<Void, Never>?

    var duration: Double { player?.duration ?? 0 }

    /// - Parameter configureSession: true when the practice audio is not running yet: plays even with the
    ///   silent switch on (the practice engine sets its own category later).
    func load(_ url: URL, configureSession: Bool) {
        if configureSession {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        time = 0
    }

    func toggle() { isPlaying ? pause() : play() }

    func play(from start: Double? = nil) {
        guard let player else { return }
        if let start { player.currentTime = min(max(start, 0), max(player.duration - 0.05, 0)) }
        player.play()
        isPlaying = true
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, let p = self.player {
                self.time = p.currentTime
                if !p.isPlaying { self.isPlaying = false; return }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        ticker?.cancel()
        time = player?.currentTime ?? time
    }

    func seek(_ seconds: Double) {
        guard let player else { return }
        player.currentTime = min(max(seconds, 0), player.duration)
        time = player.currentTime
    }

    /// Average delay between hearing a beat and tapping on it while listening (anticipation included).
    static let tapDelay = 0.05

    /// Time to mark: while playing, what was *heard* when the user tapped (player time minus output latency
    /// and tap delay); when paused, the exact position (scrubbed by hand).
    var markTime: Double {
        guard let player else { return time }
        guard player.isPlaying else { return player.currentTime }
        return max(0, player.currentTime - AVAudioSession.sharedInstance().outputLatency - Self.tapDelay)
    }

    func stop() {
        pause()
        player = nil
    }
}

/// Manual alignment of the backing track with the tab: where bar 1 starts in the recording and, if the
/// recording is slightly faster or slower than the tab, its tempo ratio (from a second bar marked by ear).
struct BackingAlignView: View {
    let songID: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var track: BackingTrack?
    @State private var song: Song?
    @State private var trackIndex = 0
    @State private var player = BackingPreviewPlayer()
    @State private var checkBar = 9
    @State private var invalidSecondPoint = false

    var body: some View {
        Form {
            if let track {
                playerSection
                barOneSection(track)
                tempoSection(track)
                Section {
                    Text("backing.align.howToCheck")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("backing.align.title")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } }
        }
        .task { await load() }
        .onDisappear { player.stop() }
        .alert("backing.align.invalid.title", isPresented: $invalidSecondPoint) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text("backing.align.invalid.message")
        }
    }

    // MARK: Sections

    private var playerSection: some View {
        Section("backing.align.listen") {
            HStack {
                Button { player.toggle() } label: {
                    Label(player.isPlaying ? LocalizedStringKey("backing.pause") : LocalizedStringKey("backing.play"),
                          systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("backing.play")
                Spacer()
                Text(verbatim: Self.clock(player.time)).font(.title3.monospacedDigit())
                    .accessibilityIdentifier("backing.time")
            }
            Slider(value: Binding(get: { player.time }, set: { player.seek($0) }), in: 0...max(player.duration, 0.1))
            HStack {
                Button("backing.back5") { player.seek(player.time - 5) }
                Spacer()
                Button("backing.forward5") { player.seek(player.time + 5) }
            }
            .buttonStyle(.bordered)
        }
    }

    private func barOneSection(_ track: BackingTrack) -> some View {
        Section {
            LabeledContent("backing.offset") {
                Text(verbatim: Self.seconds(track.offset)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("backing.offset")
            nudges([-0.1, -0.01, 0.01, 0.1], id: "backing.offsetNudge") { delta in change { $0.offset += delta } }
            Button("backing.markBarOne") {
                let t = player.markTime
                change { $0.offset = t }
            }
            .accessibilityIdentifier("backing.markBarOne")
            Button("backing.playBarOne") { player.play(from: track.offset - 2) }
            Button("backing.autoStart") {
                Task {
                    guard let url = try? await app.store.backingAudioURL(songID: songID),
                          let found = await FileBackingRenderer.firstSound(in: url) else { return }
                    change { $0.offset = found }
                }
            }
        } header: {
            Text("backing.barOne")
        } footer: {
            Text("backing.barOne.footer")
        }
    }

    private func tempoSection(_ track: BackingTrack) -> some View {
        let bars = max(song?.masterBars.count ?? 1, 2)
        return Section {
            LabeledContent("backing.rate") {
                Text(verbatim: track.rate.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("backing.rate")
            nudges([-0.01, -0.001, 0.001, 0.01], percent: true, id: "backing.rateNudge") { delta in change { $0.rate += delta } }
            Stepper(value: $checkBar, in: 2...bars) { Text("backing.checkBar \(checkBar)") }
            Button("backing.playCheckBar") {
                if let t = tabTime(ofBar: checkBar) { player.play(from: track.audioTime(atTabTime: t) - 2) }
            }
            Button("backing.markCheckBar") {
                let heard = player.markTime
                guard let t = tabTime(ofBar: checkBar),
                      let rate = BackingTrack.rate(offset: track.offset, barTabTime: t, barAudioTime: heard)
                else { invalidSecondPoint = true; return }
                change { $0.rate = rate }
            }
            Button("backing.resetRate") { change { $0.rate = 1 } }
        } header: {
            Text("backing.tempo")
        } footer: {
            Text("backing.tempo.footer")
        }
    }

    private func nudges(_ steps: [Double], percent: Bool = false, id: String, apply: @escaping (Double) -> Void) -> some View {
        HStack {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                Button {
                    apply(step)
                } label: {
                    Text(verbatim: percent
                         ? step.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always()))
                         : step.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always())) + " s")
                        .monospacedDigit()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(id + ".\(index)")
                if step != steps.last { Spacer() }
            }
        }
    }

    // MARK: Logic

    private func load() async {
        song = try? await app.library.song(id: songID)
        trackIndex = song?.defaultTrackIndex ?? 0
        track = await app.backingTrack(songID: songID)
        if let url = try? await app.store.backingAudioURL(songID: songID) { player.load(url, configureSession: app.audio == nil) }
        checkBar = min(9, max(song?.masterBars.count ?? 2, 2))
    }

    private func tabTime(ofBar oneBased: Int) -> Double? {
        guard let song else { return nil }
        return BackingAlignment.tabTime(ofBar: oneBased - 1, in: song, trackIndex: trackIndex)
    }

    private func change(_ edit: (inout BackingTrack) -> Void) {
        guard var updated = track else { return }
        edit(&updated)
        updated = updated.validated()
        track = updated
        app.saveBacking(updated, songID: songID)
    }

    static func clock(_ t: Double) -> String {
        let total = max(t, 0)
        let minutes = Int(total) / 60
        return String(format: "%d:%05.2f", minutes, total - Double(minutes * 60))
    }

    static func seconds(_ t: Double) -> String { t.formatted(.number.precision(.fractionLength(2))) + " s" }
}

/// State of the backing track on the song screen, shared by the section rows and the screen-level
/// presentations (sheets and file pickers must hang on the screen, not on a `Section` inside a `Form`).
@MainActor
@Observable
final class BackingSectionState {
    var track: BackingTrack?
    var importing = false
    var busy = false
    var aligning = false
    var confirmDelete = false
}

/// Backing track section of the song screen: import, alignment, removal.
struct BackingSection: View {
    let songID: String
    let state: BackingSectionState
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            if state.busy {
                ProgressView()
            } else if let track = state.track {
                LabeledContent("backing.file", value: track.fileName)
                    .accessibilityIdentifier("backing.file")
                Button("backing.align") { state.aligning = true }
                    .accessibilityIdentifier("backing.align")
                Button("backing.replace") { state.importing = true }
                Button("backing.remove", role: .destructive) { state.confirmDelete = true }
            } else {
                Button("backing.import") { state.importing = true }
                    .accessibilityIdentifier("backing.import")
            }
        } header: {
            Text("backing.title")
        } footer: {
            Text("backing.footer")
        }
    }
}

extension View {
    /// File picker, alignment sheet and removal confirmation of the backing section, attached to the screen.
    func backingPresentations(songID: String, state: BackingSectionState, app: AppModel) -> some View {
        @Bindable var state = state
        return self
            // Reloaded at every backing change (also one finishing after the screen appeared).
            .task(id: app.backingRevision) { state.track = await app.backingTrack(songID: songID) }
            .fileImporter(isPresented: $state.importing, allowedContentTypes: [.audio]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    state.busy = true
                    if let imported = await app.importBacking(at: url, songID: songID) {
                        state.track = imported
                        state.aligning = true
                    }
                    state.busy = false
                }
            }
            .sheet(isPresented: $state.aligning) {
                NavigationStack { BackingAlignView(songID: songID) }
                    .environment(app)
            }
            .confirmationDialog("backing.remove.title", isPresented: $state.confirmDelete, titleVisibility: .visible) {
                Button("backing.remove", role: .destructive) {
                    Task {
                        await app.deleteBacking(songID: songID)
                        state.track = nil
                    }
                }
            }
    }
}
