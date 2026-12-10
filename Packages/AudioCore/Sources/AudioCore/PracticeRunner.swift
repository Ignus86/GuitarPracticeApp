import Foundation
import PracticeCore
import Scoring
import TabSynth
import Timeline

/// The analysis side of a practice take, on its own executor (never the real-time thread, never the main
/// thread): drains the clean-input ring, runs detection and scoring, optionally keeps a diagnostic recording.
actor PracticeAnalysis {
    private let session: PracticeSession
    private let input: TimedSampleRing
    private let recorder: DiagnosticRecorder?

    init(session: sending PracticeSession, input: TimedSampleRing, diagnostics: Bool) {
        self.session = session
        self.input = input
        recorder = diagnostics ? DiagnosticRecorder(sampleRate: input.sampleRate) : nil
    }

    func start(at time: Double) -> PracticeSchedule? {
        _ = input.read()                       // audio from before the take is not part of it
        return session.start(at: time)
    }

    func pause(at time: Double) { session.pause(at: time) }

    func resume(at time: Double) -> PracticeSchedule? {
        _ = input.read()
        return session.resume(at: time)
    }

    func stop(at time: Double) -> PracticeSnapshot {
        drain()
        session.stop(at: time)
        return session.tick(now: time)
    }

    /// Analyses everything that arrived and returns what the screen shows.
    func step(now: Double) -> PracticeSnapshot {
        drain()
        return session.tick(now: now)
    }

    private func drain() {
        while true {
            let chunk = input.read(maxFrames: 8192)
            recorder?.append(chunk)
            guard !chunk.samples.isEmpty else { return }
            if let time = chunk.time { session.process(chunk.samples, at: time) }
        }
    }

    func diagnosticFiles(clicks: [ScheduledClick], latency: Double, songID: String, phraseName: String) throws -> (wav: Data, json: Data)? {
        try recorder?.finish(clicks: clicks.map { ($0.time, $0.isDownbeat) }, latency: latency, songID: songID, phraseName: phraseName)
    }
}

/// Runs a practice take on an `AudioIO`: schedules count-in, metronome and guide on the mixer, feeds the
/// analysis, reacts to audio events and reports progress. Used by the app's practice screen; testable with
/// `FakeAudioIO`.
@MainActor
public final class PracticeRunner {
    public enum Mode: Sendable, Equatable {
        case idle
        /// "Ascolta": the guide plays the phrase alone at the chosen speed.
        case listening
        case practicing
        case paused
        case finished
    }

    public let timeline: Timeline
    public let phrase: Phrase
    public let effectiveBPM: Double
    public let countInDuration: Double
    public private(set) var mode: Mode = .idle
    public private(set) var snapshot: PracticeSnapshot?
    /// Every finished pass of this runner, in order.
    public private(set) var results: [PassResult] = []
    /// Called on each finished pass (the app saves the attempt).
    public var onPassFinished: ((PassResult) -> Void)?
    /// Called after every update.
    public var onUpdate: ((PracticeSnapshot) -> Void)?
    /// Set when an audio event paused the take, for the message on screen.
    public private(set) var pauseReason: AudioEvent?

    private let audio: any AudioIO
    private let planner: PlaybackPlanner
    private let analysis: PracticeAnalysis
    private let synth: TabSynthConfig
    private let latency: Double
    private var schedule: PracticeSchedule?
    private var schedules: [PracticeSchedule] = []
    private var loop: Task<Void, Never>?

    /// - Parameters:
    ///   - automaticUpdates: poll the analysis every `interval` seconds (the app); tests call `update()` themselves.
    ///   - diagnostics: keep the clean input for the hidden diagnostic mode.
    public init(audio: any AudioIO, session: sending PracticeSession, automaticUpdates: Bool = true,
                interval: Double = 1.0 / 30, diagnostics: Bool = false) {
        self.audio = audio
        timeline = session.timeline
        phrase = session.phrase
        effectiveBPM = session.effectiveBPM
        countInDuration = session.countInDuration
        synth = session.config.synth
        latency = session.latency
        planner = PlaybackPlanner(sampleRate: audio.sampleRate, synth: session.config.synth)
        analysis = PracticeAnalysis(session: session, input: audio.input, diagnostics: diagnostics)
        if automaticUpdates {
            loop = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.update()
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1e9))
                }
            }
        }
    }

    /// Stops the polling loop and clears the mixer. Call when leaving the screen.
    public func close() {
        loop?.cancel()
        loop = nil
        clearMixer()
    }

    private var startTime: Double { audio.earliestScheduleTime(lead: audio.latency.scheduleLead) }

    private func clearMixer() {
        for track in PlaybackMixer.Track.allCases { audio.mixer.set(nil, for: track) }
    }

    private func publish(_ plan: PracticeSchedule) {
        schedule = plan
        schedules.append(plan)
        planner.apply(plan, to: audio.mixer)
    }

    // MARK: - Control

    /// Starts a take (count-in first). Starts the audio if needed.
    public func start() async throws {
        if mode == .listening { stopListening() }
        try audio.start()
        guard let plan = await analysis.start(at: startTime) else { return }
        results.removeAll()
        pauseReason = nil
        mode = .practicing
        publish(plan)
    }

    public func pause(reason: AudioEvent? = nil) async {
        guard mode == .practicing else { return }
        clearMixer()
        await analysis.pause(at: audio.streamTime)
        pauseReason = reason
        mode = .paused
        await update()
    }

    /// Restarts the interrupted pass with a count-in.
    public func resume() async throws {
        guard mode == .paused else { return }
        try audio.start()
        guard let plan = await analysis.resume(at: startTime) else { return }
        pauseReason = nil
        mode = .practicing
        publish(plan)
    }

    public func stop() async {
        guard mode == .practicing || mode == .paused else {
            if mode == .listening { stopListening() }
            return
        }
        clearMixer()
        let snap = await analysis.stop(at: audio.streamTime)
        handle(snap)
        mode = .finished
    }

    /// "Ascolta": plays the phrase alone with the guide sound, once.
    public func listen() throws {
        guard mode != .practicing && mode != .paused else { return }
        try audio.start()
        let plan = PracticeSchedule.listen(timeline: timeline, at: startTime, synth: synth)
        schedule = plan
        clearMixer()
        planner.apply(plan, to: audio.mixer)
        mode = .listening
    }

    public func stopListening() {
        guard mode == .listening else { return }
        clearMixer()
        mode = results.isEmpty ? .idle : .finished
    }

    /// Reacts to an audio event: a call, an unplugged interface or stalled audio pause the take.
    public func handle(_ event: AudioEvent) async {
        switch event {
        case .interrupted, .inputLost, .stalled, .sampleRateChanged, .failed:
            if mode == .listening { stopListening() }
            await pause(reason: event)
        case .interruptionEnded, .inputRestored, .configurationChanged:
            break                                       // the player resumes with a tap (count-in again)
        }
    }

    // MARK: - Progress

    /// Analyses the input received so far and publishes the snapshot.
    public func update() async {
        audio.mixer.collectRetired()
        if mode == .listening, let end = schedule?.end, audio.streamTime > end + 0.3 { stopListening() }
        guard mode == .practicing || mode == .paused else { return }
        let snap = await analysis.step(now: audio.streamTime)
        handle(snap)
    }

    private func handle(_ snap: PracticeSnapshot) {
        snapshot = snap
        for pass in snap.newlyFinished {
            results.append(pass)
            onPassFinished?(pass)
        }
        if snap.state == .finished && mode == .practicing {
            clearMixer()
            mode = .finished
        }
        onUpdate?(snap)
    }

    /// Position in the phrase at stream time `now` for drawing the tablature (negative during the count-in).
    public func position(at now: Double) -> Double? {
        guard let schedule, mode == .practicing || mode == .listening else { return nil }
        return Self.position(of: schedule, at: now)
    }

    public var streamTime: Double { audio.streamTime }

    nonisolated static func position(of schedule: PracticeSchedule, at now: Double) -> Double {
        let t = now - schedule.firstPassStart
        guard t >= 0, schedule.passDuration > 0 else { return t }
        if let count = schedule.passCount, t >= Double(count) * schedule.passDuration { return schedule.passDuration }
        return t.truncatingRemainder(dividingBy: schedule.passDuration)
    }

    /// Outcome of each note for colouring: the pass being played, or the last finished pass.
    public var outcomes: [Int: NoteOutcome] {
        let result: ScoreResult?
        if let pass = snapshot?.currentPass, let live = snapshot?.live[pass] {
            result = live
        } else {
            result = results.last?.result
        }
        return Dictionary((result?.notes ?? []).map { ($0.noteID, $0.outcome) }, uniquingKeysWith: { _, last in last })
    }

    /// Diagnostic mode: the clean input of this take as WAV + JSON (clicks, latency), or nil if not enabled.
    public func diagnosticFiles(songID: String) async throws -> (wav: Data, json: Data)? {
        let now = audio.streamTime
        let clicks = schedules.flatMap { $0.clicks(from: $0.takeStart, to: min($0.end ?? now, now)) }
        return try await analysis.diagnosticFiles(clicks: clicks, latency: latency, songID: songID, phraseName: phrase.name)
    }
}

/// The one-off latency calibration on an `AudioIO` (clicks on the mixer, attacks from the clean input).
@MainActor
public enum LatencyCalibration {
    actor Analysis {
        private let run: CalibrationRun
        private let input: TimedSampleRing
        private var analysedUntil = -Double.infinity

        init(sampleRate: Double, start: Double, input: TimedSampleRing) {
            run = CalibrationRun(sampleRate: sampleRate, start: start)
            self.input = input
        }

        var clickTimes: [Double] { run.clickTimes }

        func clickTrack() -> ScheduledAudio { run.clickTrack(sampleRate: input.sampleRate) }

        func step() -> Bool {
            while true {
                let chunk = input.read(maxFrames: 8192)
                guard !chunk.samples.isEmpty, let time = chunk.time else { break }
                run.process(chunk)
                analysedUntil = time + Double(chunk.samples.count) / input.sampleRate
            }
            return run.isComplete(analysedUntil: analysedUntil)
        }

        func finish() -> LatencyCalibrator.Estimate? { run.finish() }
    }

    /// Plays the calibration clicks and returns the measured residual latency (nil if too few clean notes).
    /// - Parameter pump: test hook called between polls (the fake device advances time there).
    public static func run(on audio: any AudioIO, interval: Double = 0.05, timeout: Double = 15,
                           pump: (@MainActor () -> Void)? = nil) async throws -> LatencyCalibrator.Estimate? {
        try audio.start()
        let start = audio.earliestScheduleTime(lead: audio.latency.scheduleLead)
        _ = audio.input.read()
        let analysis = Analysis(sampleRate: audio.sampleRate, start: start, input: audio.input)
        let clicks = await analysis.clickTimes
        audio.mixer.set(await analysis.clickTrack(), for: .countIn)
        defer { audio.mixer.set(nil, for: .countIn) }
        let deadline = (clicks.last ?? start) + timeout
        while audio.streamTime < deadline {
            pump?()
            if await analysis.step() { break }
            if pump == nil { try await Task.sleep(nanoseconds: UInt64(interval * 1e9)) }
        }
        return await analysis.finish()
    }
}
