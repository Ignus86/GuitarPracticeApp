import Foundation
import PitchDSP
import Scoring
import TabModel
import Timeline

public enum PracticeState: Sendable, Hashable {
    /// Ready to start.
    case ready
    /// Count-in clicks before the phrase.
    case countIn
    /// Playing pass `pass` (1-based; > 1 only when looping).
    case playing(pass: Int)
    /// Interrupted (call, other app, iRig unplugged). Resuming restarts the current pass with a count-in.
    case paused
    case finished
}

public struct PassResult: Sendable, Hashable {
    /// 1-based pass number.
    public var pass: Int
    public var result: ScoreResult
    public var attempt: Attempt
}

/// What the UI shows, produced by `tick(now:)`.
public struct PracticeSnapshot: Sendable {
    public var state: PracticeState
    /// Position in the phrase (seconds, at the practised speed); nil when not playing.
    public var phraseTime: Double?
    /// Count-in beats left (including the current one); 0 when not counting in.
    public var countInBeatsLeft: Int
    /// Live per-note results of the pass being played (outcomes already shown never change).
    public var live: ScoreResult?
    /// Finished passes, in order.
    public var passes: [PassResult]
}

/// One practice take of a phrase: count-in, playing (optionally looping), live and final scoring, saving.
///
/// Time base: "stream time", the audio clock in seconds shared with the AudioEngine. Input samples are
/// fed with the stream time of their first sample; `latency` (the measured round trip) is subtracted from
/// every detected note so playing in time with the clicks scores 0 ms.
/// Not thread-safe: use it from the analysis thread only (it allocates, never on the real-time thread).
public final class PracticeSession {
    public let phrase: Phrase
    public let settings: PracticeSettings
    public let config: PracticeConfig
    public let timeline: Timeline
    public let sampleRate: Double
    /// Round-trip latency to compensate, seconds (from the latency calibration).
    public var latency: Double

    public private(set) var state: PracticeState = .ready
    public private(set) var passes: [PassResult] = []

    private let notes: [ScoringNote]
    private let scorer: Scorer
    private let store: AttemptStore?
    private let makeDetector: () -> NoteDetecting
    private let now: () -> Date

    private var detector: NoteDetecting?
    private var detectorStart: Double?
    private var events: [PlayedEvent] = []        // stream time, latency compensated
    private var pitch: [PitchSample] = []
    /// Stream time when the current count-in started.
    private var takeStart: Double?
    /// 0-based index of the first pass of the current take (after a resume, the pass that was interrupted).
    private var firstPassIndex = 0
    private var finalized = Set<Int>()
    private var liveShown: [Int: ScoreResult] = [:]

    public init(song: Song, phrase: Phrase, settings: PracticeSettings, config: PracticeConfig = PracticeConfig(),
                sampleRate: Double, latency: Double = 0, store: AttemptStore? = nil,
                detector: (() -> NoteDetecting)? = nil, now: @escaping () -> Date = Date.init) throws(PracticeError) {
        guard sampleRate >= 8_000, sampleRate <= 192_000 else { throw .invalidSampleRate }
        let config = config.validated()
        do throws(TimelineError) {
            timeline = try TimelineBuilder(config: config.timeline)
                .build(song: song, trackIndex: phrase.trackIndex, bars: phrase.bars, speed: settings.speed)
        } catch .emptyPhrase {
            throw .emptyPhrase
        } catch {
            throw .invalidPhrase
        }
        guard timeline.duration > 0 else { throw .emptyPhrase }
        self.phrase = phrase
        self.settings = settings
        self.config = config
        self.sampleRate = sampleRate
        self.latency = latency.isFinite ? latency : 0
        self.store = store
        self.now = now
        notes = ScoringAdapter.notes(timeline)
        scorer = Scorer(config: config.scoring)
        let pitchConfig = config.pitch
        makeDetector = detector ?? { TranscriberDetector(sampleRate: sampleRate, config: pitchConfig) }
    }

    // MARK: - Timing

    /// Tempo at the phrase start after the speed factor (quarter notes per minute), as shown and saved.
    public var effectiveBPM: Double { timeline.bars.first?.tempo ?? Song.defaultTempo * settings.speed }

    public var countInDuration: Double {
        guard let first = timeline.bars.first else { return 0 }
        return first.duration * Double(config.countInBars)
    }

    /// Stream time at which 0-based pass `index` of the current take starts.
    public func passStart(_ index: Int) -> Double? {
        takeStart.map { $0 + countInDuration + Double(index - firstPassIndex) * timeline.duration }
    }

    /// Metronome clicks (count-in and, if enabled, the phrase) between two stream times, for the AudioEngine.
    public func clicks(from: Double, to: Double) -> [(time: Double, isDownbeat: Bool)] {
        guard let start = takeStart, state != .paused, state != .finished else { return [] }
        var result: [(Double, Bool)] = []
        if let first = timeline.bars.first, config.countInBars > 0 {
            let beat = first.duration / Double(first.timeSignature.numerator)
            for i in 0..<(first.timeSignature.numerator * config.countInBars) {
                let t = start + Double(i) * beat
                if t >= from && t < to { result.append((t, i % first.timeSignature.numerator == 0)) }
            }
        }
        if settings.metronome {
            let lastPass = settings.loop ? Int(((to - start - countInDuration) / timeline.duration).rounded(.up)) + firstPassIndex : firstPassIndex
            for pass in firstPassIndex...max(firstPassIndex, lastPass) {
                guard let base = passStart(pass) else { continue }
                for c in timeline.clicks where base + c.time >= from && base + c.time < to {
                    result.append((base + c.time, c.isDownbeat))
                }
            }
        }
        return result.sorted { $0.0 < $1.0 }.map { (time: $0.0, isDownbeat: $0.1) }
    }

    // MARK: - Control

    /// Starts the count-in at `streamTime`.
    public func start(at streamTime: Double) {
        guard state == .ready || state == .finished else { return }
        if state == .finished { passes.removeAll(); firstPassIndex = 0 }
        beginTake(at: streamTime)
    }

    /// Interruption: the current pass is abandoned (not scored, not saved).
    public func pause() {
        guard case .playing = state else {
            if state == .countIn { state = .paused }
            return
        }
        state = .paused
    }

    /// Restarts the interrupted pass with a count-in at `streamTime`.
    public func resume(at streamTime: Double) {
        guard state == .paused else { return }
        firstPassIndex = passes.count
        beginTake(at: streamTime)
    }

    /// Ends the take; an unfinished pass is discarded.
    public func stop() {
        state = .finished
    }

    private func beginTake(at streamTime: Double) {
        takeStart = streamTime
        detector = makeDetector()
        detectorStart = nil
        events.removeAll()
        pitch.removeAll()
        liveShown.removeAll()
        finalized = Set(0..<passes.count)
        state = .countIn
    }

    // MARK: - Input

    /// Feeds clean input samples; `streamTime` is the time of `samples[0]`. Blocks must be contiguous.
    public func process(_ samples: [Float], at streamTime: Double) {
        guard let detector, state == .countIn || isPlaying else { return }
        if detectorStart == nil { detectorStart = streamTime }
        guard let origin = detectorStart else { return }
        let found = detector.process(samples)
        events += found.events.map { e in var c = e; c.time = origin + e.time - latency; return c }
        pitch += found.pitch.map { PitchSample(time: origin + $0.time - latency, midi: $0.midi) }
    }

    private var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    // MARK: - Clock

    /// Advances the session to stream time `now`: state changes, finished passes, live results.
    @discardableResult
    public func tick(now streamTime: Double) -> PracticeSnapshot {
        guard let start = takeStart else { return snapshot(phraseTime: nil, countIn: 0, live: nil) }
        switch state {
        case .ready, .paused, .finished:
            return snapshot(phraseTime: nil, countIn: 0, live: nil)
        case .countIn:
            let elapsed = streamTime - start
            if elapsed < countInDuration {
                let beat = countInDuration / Double(max(1, (timeline.bars.first?.timeSignature.numerator ?? 4) * config.countInBars))
                let left = Int(((countInDuration - elapsed) / beat).rounded(.up))
                return snapshot(phraseTime: nil, countIn: left, live: nil)
            }
            state = .playing(pass: firstPassIndex + 1)
            return tick(now: streamTime)
        case .playing:
            break
        }

        // Finalize every pass whose late events can no longer arrive.
        let settle = config.scoring.window(for: settings.difficulty) + config.detectorDelay + config.liveMargin
        var index = firstPassIndex
        while let s = passStart(index), streamTime - s >= timeline.duration + settle {
            if !finalized.contains(index) { finalize(pass: index, start: s) }
            if !settings.loop { state = .finished; return snapshot(phraseTime: nil, countIn: 0, live: nil) }
            index += 1
        }

        // Current pass (the one whose phrase time is running).
        let current = max(firstPassIndex, firstPassIndex + Int(((streamTime - start - countInDuration) / timeline.duration).rounded(.down)))
        let visible = settings.loop ? current : firstPassIndex
        state = .playing(pass: visible + 1)
        guard let s = passStart(visible) else { return snapshot(phraseTime: nil, countIn: 0, live: nil) }
        let phraseTime = streamTime - s
        let judged = phraseTime - config.detectorDelay - config.liveMargin
        let live = score(passStart: s, judgedUntil: judged).stabilized(previous: liveShown[visible])
        liveShown[visible] = live
        return snapshot(phraseTime: min(phraseTime, timeline.duration), countIn: 0, live: live)
    }

    private func finalize(pass index: Int, start: Double) {
        finalized.insert(index)
        let result = score(passStart: start, judgedUntil: nil)
        let attempt = Attempt(date: now(), phraseID: phrase.id, songID: phrase.songID, speed: settings.speed,
                              bpm: effectiveBPM, difficulty: settings.difficulty, pass: index + 1, result: result)
        try? store?.save(attempt)
        passes.append(PassResult(pass: index + 1, result: result, attempt: attempt))
        liveShown[index] = nil
    }

    /// Scores one pass: events near the pass, re-based to phrase time. Extra notes only count inside the
    /// pass itself, so a note at a loop boundary is never an extra in two passes.
    private func score(passStart s: Double, judgedUntil: Double?) -> ScoreResult {
        let window = config.scoring.window(for: settings.difficulty)
        let d = timeline.duration
        let local = events.filter { $0.time >= s - window && $0.time <= s + d + window }
            .map { e in var c = e; c.time -= s; return c }
        let track = pitch.filter { $0.time >= s - window && $0.time <= s + d + window + 0.3 }
            .map { PitchSample(time: $0.time - s, midi: $0.midi) }
        var result = scorer.score(expected: notes, played: local, pitchTrack: track, difficulty: settings.difficulty, judgedUntil: judgedUntil)
        // When looping, the next pass starts at `d`: an event just before it is the next pass's first note.
        let extrasEnd = settings.loop ? d - window : d
        result.extraEvents = result.extraEvents.filter { $0.time >= 0 && $0.time < extrasEnd }
        result.summary = ScoreSummary(result.notes, extras: result.extraEvents.count)
        return result
    }

    private func snapshot(phraseTime: Double?, countIn: Int, live: ScoreResult?) -> PracticeSnapshot {
        PracticeSnapshot(state: state, phraseTime: phraseTime, countInBeatsLeft: countIn, live: live, passes: passes)
    }
}
