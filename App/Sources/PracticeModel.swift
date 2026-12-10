import AudioCore
import AudioEngine
import Foundation
import Observation
import PracticeCore
import Scoring
import TabModel
import TabUI
import Timeline

/// State of the practice screen: glue between the screen, `PracticeRunner` (AudioCore) and the store.
///
/// The input ring has a single reader: a runner is always closed (its analysis finished) before the next one
/// is created, and rebuilds are serialised.
@MainActor
@Observable
final class PracticeModel {
    let phrase: Phrase
    private let app: AppModel

    private(set) var settings: PracticeSettings
    private(set) var layout: TabLayout?
    private(set) var bpm: Double = 0
    private(set) var mode: PracticeRunner.Mode = .idle
    private(set) var countInBeatsLeft = 0
    private(set) var currentPass: Int?
    private(set) var results: [PassResult] = []
    private(set) var diagnosticURLs: [URL] = []
    private(set) var isReady = false
    /// The phrase plays with the song's backing track.
    private(set) var hasBacking = false
    /// The song has a backing track (even if it could not be prepared): the alignment screen can be opened.
    private(set) var backingAvailable = false
    /// The backing track is being prepared for this phrase and speed.
    private(set) var preparingBacking = false

    private var song: Song?
    private var runner: PracticeRunner?
    private var runnerAudio: (any AudioIO)?
    private var outcomes: [Int: NoteOutcome] = [:]
    private var rebuildTask: Task<Void, Never>?
    private var builtBackingRevision = -1
    /// Settings of the current runner (a debounced rebuild may still be pending when Start is tapped).
    private var builtSettings: PracticeSettings?
    private var failedBackingRevision = -1
    private var pendingUpdate: Task<Void, Never>?
    private var exporting = false

    init(phrase: Phrase, app: AppModel) {
        self.phrase = phrase
        self.app = app
        if let last = app.lastSession, last.phraseID == phrase.id {
            settings = last.settings
        } else {
            settings = PracticeSettings()
        }
    }

    var isRunning: Bool { mode == .practicing || mode == .paused }

    /// Position in the phrase now (seconds; negative during the count-in), for the scrolling tab.
    var position: Double {
        guard let runner else { return -0.5 }
        return runner.position(at: runner.streamTime) ?? -0.5
    }

    var lastResult: PassResult? { results.last }

    // MARK: - Setup

    /// Called every time the screen appears: (re)creates the runner if it was closed.
    func open() async {
        if song == nil {
            do {
                song = try await app.library.song(id: phrase.songID)
            } catch {
                app.alert = .importFailedGeneric
                return
            }
        }
        if needsRebuild { await scheduleRebuild() }
    }

    /// The runner does not match the current settings, backing track or audio device.
    private var needsRebuild: Bool {
        runner == nil || runnerAudio !== app.audio || builtBackingRevision != app.backingRevision || builtSettings != settings
    }

    /// The backing track or its alignment changed (alignment screen closed): prepare it again.
    func backingChanged() async {
        guard builtBackingRevision != app.backingRevision, !isRunning else { return }
        await scheduleRebuild()
    }

    /// Leaving the screen: a take in progress is stopped (finished passes are saved), the runner released.
    func close() async {
        pendingUpdate?.cancel()
        await serially { [weak self] in await self?.closeRunner() }
        mode = .idle
    }

    private func closeRunner() async {
        guard let runner else { return }
        self.runner = nil
        isReady = false
        await runner.close()                       // its analysis is over before a new reader can exist
        runnerAudio?.onEvent = nil
    }

    private func scheduleRebuild() async {
        await serially { [weak self] in await self?.rebuild() }
    }

    /// Runner changes (rebuild, close) run one after another, never interleaved.
    private func serially(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = rebuildTask
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        rebuildTask = task
        await task.value
    }

    /// A new session/runner for the current settings (settings are fixed for a take).
    private func rebuild() async {
        guard let song, !isRunning else { return }
        await closeRunner()
        guard let audio = await app.audioDevice(), runner == nil else { return }
        let session: PracticeSession
        do {
            session = try PracticeSession(song: song, phrase: phrase, settings: settings, config: app.config,
                                          sampleRate: audio.sampleRate, latency: app.settings.latency ?? 0)
        } catch {
            app.alert = .importFailedGeneric
            return
        }
        let revision = app.backingRevision
        let built = settings
        let backing = await prepareBacking(song: song, timeline: session.timeline, countIn: session.countInDuration,
                                           sampleRate: audio.sampleRate)
        // Settings changed while the backing was prepared: the rebuild queued after this one makes the runner.
        guard built == settings else { return }
        builtBackingRevision = revision
        builtSettings = built
        hasBacking = backing != nil
        let runner = PracticeRunner(audio: audio, session: session, diagnostics: app.diagnostics, backing: backing)
        let store = app.store
        runner.onPassFinished = { pass in
            Task { try? await store.saveAttempt(pass.attempt) }
        }
        runner.onUpdate = { [weak self] _ in self?.sync() }
        runner.onModeChange = { [weak self] _ in self?.sync() }
        audio.onEvent = { [weak self] event in
            Task { await self?.handle(event) }
        }
        self.runner = runner
        runnerAudio = audio
        bpm = runner.effectiveBPM
        let strings = song.tracks.indices.contains(phrase.trackIndex) ? song.tracks[phrase.trackIndex].stringCount : 6
        layout = TabLayout(timeline: runner.timeline, stringCount: strings)
        outcomes = [:]
        results = []
        isReady = true
        sync()
    }

    /// The song's backing track cut and stretched for this phrase and speed (nil without a backing track).
    private func prepareBacking(song: Song, timeline: Timeline, countIn: Double, sampleRate: Double) async -> PreparedBacking? {
        let revision = app.backingRevision
        guard let track = await app.backingTrack(songID: phrase.songID),
              let url = try? await app.store.backingAudioURL(songID: phrase.songID)
        else {
            backingAvailable = false
            return nil
        }
        backingAvailable = true
        guard let segment = BackingAlignment.segment(for: track, song: song, trackIndex: phrase.trackIndex, timeline: timeline,
                                                     countInDuration: countIn)
        else { return nil }
        preparingBacking = true
        defer { preparingBacking = false }
        do {
            return try await BackingPreparer.prepare(segment, renderer: FileBackingRenderer(url: url), sampleRate: sampleRate)
        } catch {
            // Once per alignment: not again at every speed change.
            if failedBackingRevision != revision {
                failedBackingRevision = revision
                app.alert = (error as? BackingError) == .tooLong ? .backingTooLong : .backingFailed
            }
            return nil
        }
    }

    func update(_ newSettings: PracticeSettings) {
        guard newSettings != settings, !isRunning else { return }
        settings = newSettings
        // Debounced: dragging the speed slider must not queue one backing render per step.
        pendingUpdate?.cancel()
        pendingUpdate = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.scheduleRebuild()
        }
    }

    // MARK: - Control

    func start() async {
        if needsRebuild {
            pendingUpdate?.cancel()
            await scheduleRebuild()
        }
        guard let runner else { return }
        do {
            try await runner.start()
            app.remember(phrase: phrase, settings: settings)
        } catch {
            app.alert = .audioUnavailable("\(error)")
        }
        diagnosticURLs = []
        sync()
    }

    func pause() async {
        await runner?.pause()
        sync()
    }

    func resume() async {
        if runnerAudio !== app.audio {
            // The audio device was recreated (sample rate change): the take cannot continue.
            await stop()
            return
        }
        do {
            try await runner?.resume()
        } catch {
            app.alert = .audioUnavailable("\(error)")
        }
        sync()
    }

    func stop() async {
        await runner?.stop()
        sync()
    }

    func listen() async {
        if needsRebuild {
            pendingUpdate?.cancel()
            await scheduleRebuild()
        }
        do {
            try runner?.listen()
        } catch {
            app.alert = .audioUnavailable("\(error)")
        }
        sync()
    }

    func stopListening() {
        runner?.stopListening()
        sync()
    }

    private func handle(_ event: AudioEvent) async {
        await runner?.handle(event)
        switch event {
        case .stalled: app.alert = .audioStalled
        case .inputLost: app.alert = .inputLost
        case .sampleRateChanged: app.audioEventNeedsNewDevice(event)
        default: break
        }
        sync()
    }

    private func sync() {
        guard let runner else { return }
        let wasRunning = isRunning
        mode = runner.mode
        countInBeatsLeft = runner.snapshot?.countInBeatsLeft ?? 0
        currentPass = runner.snapshot?.currentPass
        results = runner.results
        let latest = runner.outcomes
        if latest != outcomes, let layout {
            outcomes = latest
            self.layout = TabLayout(timeline: runner.timeline, stringCount: layout.stringCount, outcomes: latest)
        }
        if wasRunning && mode == .finished {
            Task { await exportDiagnostics() }
        }
    }

    // MARK: - Diagnostics

    private func exportDiagnostics() async {
        guard app.diagnostics, !exporting, let runner else { return }
        exporting = true
        defer { exporting = false }
        guard let files = try? await runner.diagnosticFiles(songID: phrase.songID) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let wav = folder.appendingPathComponent("take.wav"), json = folder.appendingPathComponent("take.json")
            try files.wav.write(to: wav)
            try files.json.write(to: json)
            diagnosticURLs = [wav, json]
        } catch {
            app.alert = .saveFailed
        }
    }
}
