import AudioCore
import Foundation
import Observation
import PracticeCore
import Scoring
import TabModel
import TabUI

/// State of the practice screen: glue between the screen, `PracticeRunner` (AudioCore) and the store.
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
    private(set) var pauseReason: AudioEvent?
    private(set) var diagnosticURLs: [URL] = []
    private(set) var isReady = false

    private var song: Song?
    private var runner: PracticeRunner?
    private var runnerAudio: (any AudioIO)?
    private var outcomes: [Int: NoteOutcome] = [:]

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

    func load() async {
        do {
            song = try await app.library.song(id: phrase.songID)
        } catch {
            app.alert = .importFailedGeneric
            return
        }
        await rebuild()
    }

    func close() {
        runner?.close()
        runner = nil
        if let runnerAudio { runnerAudio.onEvent = nil }
    }

    /// A new session/runner for the current settings (settings are fixed for a take).
    private func rebuild() async {
        guard let song, !isRunning else { return }
        runner?.close()
        runner = nil
        guard let audio = await app.audioDevice() else {
            isReady = false
            return
        }
        let session: PracticeSession
        do {
            session = try PracticeSession(song: song, phrase: phrase, settings: settings, config: app.config,
                                          sampleRate: audio.sampleRate, latency: app.settings.latency ?? 0)
        } catch {
            app.alert = .importFailedGeneric
            return
        }
        let runner = PracticeRunner(audio: audio, session: session, diagnostics: app.diagnostics)
        let store = app.store
        runner.onPassFinished = { pass in
            Task { try? await store.saveAttempt(pass.attempt) }
        }
        runner.onUpdate = { [weak self] _ in self?.sync() }
        audio.onEvent = { [weak self] event in
            Task { await self?.handle(event) }
        }
        self.runner = runner
        runnerAudio = audio
        bpm = runner.effectiveBPM
        let strings = song.tracks.indices.contains(phrase.trackIndex) ? song.tracks[phrase.trackIndex].stringCount : 6
        layout = TabLayout(timeline: runner.timeline, stringCount: strings)
        outcomes = [:]
        isReady = true
        sync()
    }

    func update(_ newSettings: PracticeSettings) {
        guard newSettings != settings, !isRunning else { return }
        settings = newSettings
        Task { await rebuild() }
    }

    // MARK: - Control

    func start() async {
        if runner == nil || runnerAudio !== app.audio { await rebuild() }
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
        await exportDiagnostics()
    }

    func listen() {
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
        pauseReason = runner.pauseReason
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
        guard app.diagnostics, diagnosticURLs.isEmpty, let runner,
              let files = try? await runner.diagnosticFiles(songID: phrase.songID) else { return }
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
