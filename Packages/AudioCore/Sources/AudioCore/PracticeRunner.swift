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
    private let diagnostics: Bool
    private var recorder: DiagnosticRecorder?

    init(session: sending PracticeSession, input: TimedSampleRing, diagnostics: Bool) {
        self.session = session
        self.input = input
        self.diagnostics = diagnostics
    }

    /// Starts a take. The diagnostic recording restarts with it, so its clicks and audio share one clock.
    func start(at time: Double) -> PracticeSchedule? {
        guard session.state == .ready || session.state == .finished else { return nil }
        _ = input.read()                       // audio from before the take is not part of it
        recorder = diagnostics ? DiagnosticRecorder(sampleRate: input.sampleRate) : nil
        return session.start(at: time)
    }

    func pause(at time: Double) { session.pause(at: time) }

    /// Nil unless the session was actually paused (a late call never republishes an old plan).
    func resume(at time: Double) -> PracticeSchedule? {
        guard session.state == .paused else { return nil }
        recorder?.append(input.read())         // keep the recording continuous across the pause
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

/// Runs a practice take on an `AudioIO`: schedules count-in, metronome, guide and backing track on the mixer, feeds the
/// analysis, reacts to audio events and reports progress. Used by the app's practice screen; testable with
/// `FakeAudioIO`.
@MainActor
public final class PracticeRunner {
    public enum Mode: Sendable, Equatable {
        case idle
        /// "Ascolta": the guide (with the backing track and, if on, the metronome) plays the phrase at the chosen speed.
        case listening
        case practicing
        case paused
        case finished
    }

    public let timeline: Timeline
    public let phrase: Phrase
    public let effectiveBPM: Double
    public let countInDuration: Double
    public private(set) var mode: Mode = .idle {
        didSet { if mode != oldValue { onModeChange?(mode) } }
    }
    public private(set) var snapshot: PracticeSnapshot?
    /// Every finished pass of this runner, in order.
    public private(set) var results: [PassResult] = []
    /// Called on each finished pass (the app saves the attempt).
    public var onPassFinished: ((PassResult) -> Void)?
    /// Called after every update.
    public var onUpdate: ((PracticeSnapshot) -> Void)?
    /// Called whenever `mode` changes (also when "Ascolta" ends by itself).
    public var onModeChange: ((Mode) -> Void)?
    /// Set when an audio event paused the take, for the message on screen.
    public private(set) var pauseReason: AudioEvent?

    private let audio: any AudioIO
    private let planner: PlaybackPlanner
    private let analysis: PracticeAnalysis
    private let synth: TabSynthConfig
    private let latency: Double
    private let listenMetronome: Bool
    private let backing: PreparedBacking?
    private var schedule: PracticeSchedule?
    private var schedules: [PracticeSchedule] = []
    private var loop: Task<Void, Never>?
    private var closed = false

    /// - Parameters:
    ///   - automaticUpdates: poll the analysis every `interval` seconds (the app); tests call `update()` themselves.
    ///   - diagnostics: keep the clean input for the hidden diagnostic mode.
    ///   - backing: the backing track prepared for this phrase and speed (`BackingPreparer`), if any.
    public init(audio: any AudioIO, session: sending PracticeSession, automaticUpdates: Bool = true,
                interval: Double = 1.0 / 30, diagnostics: Bool = false, backing: PreparedBacking? = nil) {
        self.audio = audio
        timeline = session.timeline
        phrase = session.phrase
        effectiveBPM = session.effectiveBPM
        countInDuration = session.countInDuration
        synth = session.config.synth
        latency = session.latency
        listenMetronome = session.settings.metronome
        self.backing = backing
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

    /// Ends any take, stops the polling loop and waits for an analysis step in flight, then clears the mixer.
    /// After it returns this runner never reads the input ring again, so another runner (or the calibration)
    /// can become its single consumer.
    public func close() async {
        await stop()
        stopListening()
        closed = true
        let running = loop
        loop = nil
        running?.cancel()
        await running?.value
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
        applyBacking(plan, lead: true)
    }

    /// The backing track follows the plan: the lead under the count-in, then the same pass every loop.
    private func applyBacking(_ plan: PracticeSchedule, lead: Bool) {
        guard let backing else { return }
        if lead, plan.countInDuration > 0, backing.lead.count > 0 {
            audio.mixer.set(ScheduledAudio(start: plan.takeStart, storage: backing.lead), for: .backingLead)
        } else {
            audio.mixer.set(nil, for: .backingLead)
        }
        audio.mixer.set(ScheduledAudio(start: plan.firstPassStart, storage: backing.pass, period: plan.passDuration,
                                       repeats: plan.passCount ?? 0), for: .backing)
    }

    // MARK: - Control

    /// Starts a take (count-in first). Starts the audio if needed.
    public func start() async throws {
        guard !closed else { return }
        if mode == .listening { stopListening() }
        try audio.start()
        guard let plan = await analysis.start(at: startTime) else { return }
        results.removeAll()
        schedules.removeAll()
        snapshot = nil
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
        mode = .finished                                // first: snapshots still in flight are ignored
        let snap = await analysis.stop(at: audio.streamTime)
        deliver(snap)
    }

    /// "Ascolta": plays the phrase once with the guide sound, the backing track and (if on) the metronome.
    public func listen() throws {
        guard !closed, mode != .practicing && mode != .paused else { return }
        try audio.start()
        let plan = PracticeSchedule.listen(timeline: timeline, at: startTime, metronome: listenMetronome, synth: synth)
        schedule = plan
        clearMixer()
        planner.apply(plan, to: audio.mixer)
        applyBacking(plan, lead: false)
        mode = .listening
    }

    public var hasBacking: Bool { backing != nil }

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
            // A stalled or failed engine may still look "running": stop it so resume really restarts it.
            switch event {
            case .stalled, .failed: audio.stop()
            default: break
            }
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
        guard !closed, mode == .practicing || mode == .paused else { return }
        let snap = await analysis.step(now: audio.streamTime)
        // The take may have been stopped while the analysis was running: a late snapshot is ignored.
        guard mode == .practicing || mode == .paused else { return }
        deliver(snap)
    }

    private func deliver(_ snap: PracticeSnapshot) {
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
        // Wall-clock limit too: if the stream clock stops (interruption, unplug) the loop still ends.
        let wallDeadline = Date().addingTimeInterval((clicks.last ?? start) - start + timeout)
        while audio.streamTime < deadline && !Task.isCancelled && (pump != nil || Date() < wallDeadline) {
            pump?()
            if await analysis.step() { break }
            if pump == nil { try await Task.sleep(nanoseconds: UInt64(interval * 1e9)) }
        }
        return await analysis.finish()
    }
}
