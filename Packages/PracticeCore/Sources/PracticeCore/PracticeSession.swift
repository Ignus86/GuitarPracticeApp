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
    /// Interrupted (call, other app, iRig unplugged). Resuming restarts the interrupted pass with a count-in.
    case paused
    case finished
}

public struct PassResult: Sendable, Hashable {
    /// 1-based pass number.
    public var pass: Int
    public var result: ScoreResult
    public var attempt: Attempt
}

/// What the UI shows, produced by `tick(now:)`. Sendable: hand it to the main actor.
public struct PracticeSnapshot: Sendable {
    public var state: PracticeState
    /// 1-based pass being played, and its position (seconds at the practised speed); nil when not playing.
    public var currentPass: Int?
    public var phraseTime: Double?
    /// Count-in beats left (including the current one); 0 when not counting in.
    public var countInBeatsLeft: Int
    /// Live per-note results of every pass not finalized yet, by 1-based pass (shown outcomes never change).
    public var live: [Int: ScoreResult]
    /// Passes finalized since the previous snapshot: the app saves their attempts (on its own actor).
    public var newlyFinished: [PassResult]
    /// All finished passes of the session, in order.
    public var passes: [PassResult]
    /// Input dropouts detected so far (blocks not contiguous), for diagnostics.
    public var inputGaps: Int
}

/// One practice take of a phrase: count-in, playing (optionally looping), live and final scoring.
///
/// Clocks: everything is in "stream time", the audio clock in seconds shared with the AudioEngine.
/// - `process(_:at:)` receives clean input samples with the stream time at which they were *captured*
///   (including the input latency); the measured round trip `latency` is subtracted from detected notes,
///   so playing in time with the clicks you hear scores 0 ms.
/// - `tick(now:)` receives the current stream time. Judging never goes beyond the input actually processed,
///   so a slow analysis thread delays results instead of marking notes missed.
///
/// Not thread-safe: use it from the analysis thread only (it allocates; never on the real-time thread).
/// The AudioEngine reads the immutable `schedule` instead. Saving is the app's job (`newlyFinished`).
public final class PracticeSession {
    public let phrase: Phrase
    public let settings: PracticeSettings
    public let config: PracticeConfig
    public let timeline: Timeline
    public let sampleRate: Double
    /// Round-trip latency to compensate, seconds (from `LatencyCalibrator`).
    public let latency: Double
    /// What the AudioEngine must play for the current take (nil before `start`).
    public private(set) var schedule: PracticeSchedule?

    public private(set) var state: PracticeState = .ready
    public private(set) var passes: [PassResult] = []

    private let notes: [ScoringNote]
    private let scorer: Scorer
    private let makeDetector: () -> NoteDetecting
    private let now: () -> Date
    private let configHash: String
    private let window: Double

    private struct Stamped {
        var id: Int
        var event: PlayedEvent        // stream time, latency compensated
    }

    private var detector: NoteDetecting?
    private var detectorOrigin = 0.0
    private var expectedNext: Double?
    private var inputEnd: Double?          // capture time of the end of the processed input
    private var nextEventID = 0
    private var events: [Stamped] = []
    private var consumed = Set<Int>()
    private var pitch: [PitchSample] = []
    private var inputGaps = 0
    /// 0-based index of the first pass of the current take (after a resume, the interrupted pass).
    private var firstPassIndex = 0
    private var finalizedUpTo = 0          // passes with index < this are finalized
    private var liveShown: [Int: ScoreResult] = [:]
    private var unreported: [PassResult] = []
    var bufferedEventCount: Int { events.count }

    public init(song: Song, phrase: Phrase, settings: PracticeSettings, config: PracticeConfig = PracticeConfig(),
                sampleRate: Double, latency: Double = 0, detector: (() -> NoteDetecting)? = nil,
                now: @escaping () -> Date = Date.init) throws(PracticeError) {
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
        self.latency = latency.isFinite ? min(max(latency, 0), 1) : 0
        self.now = now
        notes = ScoringAdapter.notes(timeline)
        scorer = Scorer(config: config.scoring)
        window = config.scoring.window(for: settings.difficulty)
        configHash = Self.fingerprint(config)
        let pitchConfig = config.pitch
        makeDetector = detector ?? { TranscriberDetector(sampleRate: sampleRate, config: pitchConfig) }
    }

    // MARK: - Timing

    /// Tempo at the phrase start after the speed factor (quarter notes per minute), as shown and saved.
    public var effectiveBPM: Double { timeline.bars.first?.tempo ?? Song.defaultTempo * settings.speed }

    public var countInDuration: Double {
        (timeline.bars.first?.duration ?? 0) * Double(config.countInBars)
    }

    /// Stream time at which 0-based pass `index` starts in the current take.
    public func passStart(_ index: Int) -> Double? {
        schedule.map { $0.passStart(index - firstPassIndex) }
    }

    // MARK: - Control

    /// Starts a take (count-in first) at `streamTime`. Also valid after `.finished` for a new take.
    @discardableResult
    public func start(at streamTime: Double) -> PracticeSchedule? {
        guard state == .ready || state == .finished else { return schedule }
        if state == .finished {
            passes.removeAll()
            firstPassIndex = 0
            finalizedUpTo = 0
        }
        return beginTake(at: streamTime)
    }

    /// Interruption at `streamTime`: passes already played to the end are still scored; the pass in progress is dropped.
    public func pause(at streamTime: Double) {
        guard state == .countIn || isPlaying else { return }
        finalizeComplete(before: streamTime, flushing: true)
        firstPassIndex = finalizedUpTo
        state = .paused
    }

    /// Restarts the interrupted pass with a count-in at `streamTime`.
    @discardableResult
    public func resume(at streamTime: Double) -> PracticeSchedule? {
        guard state == .paused else { return schedule }
        return beginTake(at: streamTime)
    }

    /// Ends the take at `streamTime`: complete passes are scored, an unfinished one is dropped.
    public func stop(at streamTime: Double) {
        guard state != .ready && state != .finished else { return }
        if state != .paused { finalizeComplete(before: streamTime, flushing: true) }
        state = .finished
    }

    private func beginTake(at streamTime: Double) -> PracticeSchedule {
        let passCount = settings.loop ? nil : 1
        let plan = PracticeSchedule(takeStart: streamTime, timeline: timeline, countInBars: config.countInBars,
                                    passCount: passCount, metronome: settings.metronome, guide: settings.guide, synth: config.synth)
        schedule = plan
        detector = makeDetector()
        expectedNext = nil
        inputEnd = nil
        events.removeAll()
        consumed.removeAll()
        pitch.removeAll()
        liveShown.removeAll()
        finalizedUpTo = firstPassIndex
        state = .countIn
        return plan
    }

    // MARK: - Input

    /// Feeds clean input samples; `streamTime` is the capture time of `samples[0]`.
    /// A gap (dropout) re-anchors the detector and is counted in `inputGaps`.
    public func process(_ samples: [Float], at streamTime: Double) {
        guard state == .countIn || isPlaying, streamTime.isFinite, !samples.isEmpty else { return }
        if let expected = expectedNext, abs(streamTime - expected) > 1.5 / sampleRate {
            inputGaps += 1
            detector = makeDetector()
            expectedNext = nil
        }
        guard let detector else { return }
        if expectedNext == nil { detectorOrigin = streamTime }
        let found = detector.process(samples)
        add(found.events)
        pitch += found.pitch.map { PitchSample(time: detectorOrigin + $0.time - latency, midi: $0.midi) }
        expectedNext = streamTime + Double(samples.count) / sampleRate
        inputEnd = expectedNext
    }

    private func add(_ found: [PlayedEvent]) {
        for e in found {
            var shifted = e
            shifted.time = detectorOrigin + e.time - latency
            events.append(Stamped(id: nextEventID, event: shifted))
            nextEventID += 1
        }
    }

    private var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    /// Played time (stream clock, compensated) up to which input has been analysed.
    private var analysedUntil: Double? { inputEnd.map { $0 - latency } }

    // MARK: - Clock

    /// Advances the session to stream time `now`: state changes, finished passes, live results.
    @discardableResult
    public func tick(now streamTime: Double) -> PracticeSnapshot {
        guard let plan = schedule else { return snapshot() }
        switch state {
        case .ready, .paused, .finished:
            return snapshot()
        case .countIn:
            if streamTime < plan.firstPassStart {
                let beats = max(1, (timeline.bars.first?.timeSignature.numerator ?? 4) * config.countInBars)
                let beat = countInDuration / Double(beats)
                let left = beat > 0 ? Int(((plan.firstPassStart - streamTime) / beat).rounded(.up)) : 0
                return snapshot(countIn: left)
            }
            state = .playing(pass: firstPassIndex + 1)
        case .playing:
            break
        }

        // Finalize passes whose every decision is settled by the analysed input.
        if let analysed = analysedUntil {
            while let s = passStart(finalizedUpTo), analysed >= s + timeline.duration + window + config.settleDelay {
                finalize(pass: finalizedUpTo, start: s, streamNow: streamTime)
                if !settings.loop {
                    state = .finished
                    return snapshot()
                }
            }
        }

        let elapsed = streamTime - plan.firstPassStart
        let current = settings.loop
            ? firstPassIndex + max(0, Int((elapsed / timeline.duration).rounded(.down)))
            : firstPassIndex
        state = .playing(pass: current + 1)

        // Live results for every started, unfinalized pass, judged only up to the analysed input.
        var live: [Int: ScoreResult] = [:]
        let reach = min(streamTime, analysedUntil ?? -.infinity)
        if finalizedUpTo <= current {
            for pass in finalizedUpTo...current {
                guard let s = passStart(pass) else { continue }
                let judged = reach - s - config.detectorDelay - config.liveMargin
                let result = score(pass: pass, start: s, judgedUntil: judged).stabilized(previous: liveShown[pass])
                liveShown[pass] = result
                live[pass + 1] = result
            }
        }
        let phraseTime = passStart(current).map { min(max(streamTime - $0, 0), timeline.duration) }
        return snapshot(currentPass: current + 1, phraseTime: phraseTime, live: live)
    }

    /// Finalizes every pass that ended (in played time) before `time`, after flushing the detector.
    private func finalizeComplete(before time: Double, flushing: Bool) {
        if flushing, let detector { add(detector.flush()) }
        let limit = min(time, analysedUntil ?? -.infinity)
        while let s = passStart(finalizedUpTo), s + timeline.duration <= limit {
            finalize(pass: finalizedUpTo, start: s, streamNow: time)
            if !settings.loop { break }
        }
    }

    private func finalize(pass index: Int, start s: Double, streamNow: Double) {
        let result = score(pass: index, start: s, judgedUntil: nil)
        // Events matched in this pass cannot be used again by the next one.
        for note in result.notes {
            guard let offset = note.offsetMs, let expected = notes.first(where: { $0.id == note.noteID }) else { continue }
            let time = s + expected.time + offset / 1000
            if let match = events.first(where: { !consumed.contains($0.id) && abs($0.event.time - time) < 1e-6 }) {
                consumed.insert(match.id)
            }
        }
        let started = now().addingTimeInterval(-(streamNow - s))
        let attempt = Attempt(date: started, phrase: phrase, settings: settings, bpm: effectiveBPM, pass: index + 1,
                              latency: latency, configHash: configHash, result: result)
        let passResult = PassResult(pass: index + 1, result: result, attempt: attempt)
        passes.append(passResult)
        unreported.append(passResult)
        liveShown[index] = nil
        finalizedUpTo = index + 1
        prune()
    }

    /// Keeps memory bounded over long loops: drops input older than the next pass needs.
    private func prune() {
        guard let s = passStart(finalizedUpTo) else { return }
        let keepFrom = s - window - 0.5
        events.removeAll { $0.event.time < keepFrom }
        consumed = consumed.filter { id in events.contains { $0.id == id } }
        pitch.removeAll { $0.time < keepFrom }
    }

    /// Scores one pass on events re-based to its phrase time. Extra notes count from the start of the pass
    /// (or one window before it, after a looped pass) up to the end, or one window before the end when the
    /// next pass follows; an event matched by the previous pass is never reused.
    private func score(pass index: Int, start s: Double, judgedUntil: Double?) -> ScoreResult {
        let d = timeline.duration
        let local = events.filter { !consumed.contains($0.id) && $0.event.time >= s - window && $0.event.time <= s + d + window }
            .map { e in var c = e.event; c.time -= s; return c }
        let track = pitch.filter { $0.time >= s - window && $0.time <= s + d + window + 0.3 }
            .map { PitchSample(time: $0.time - s, midi: $0.midi) }
        var result = scorer.score(expected: notes, played: local, pitchTrack: track, difficulty: settings.difficulty,
                                  judgedUntil: judgedUntil)
        let extrasFrom = index > firstPassIndex ? -window : 0
        let extrasTo = settings.loop ? d - window : d
        result.extraEvents = result.extraEvents.filter { $0.time >= extrasFrom && $0.time < extrasTo }
        result.summary = ScoreSummary(result.notes, extras: result.extraEvents.count)
        return result
    }

    private func snapshot(countIn: Int = 0, currentPass: Int? = nil, phraseTime: Double? = nil,
                          live: [Int: ScoreResult] = [:]) -> PracticeSnapshot {
        defer { unreported.removeAll() }
        return PracticeSnapshot(state: state, currentPass: currentPass, phraseTime: phraseTime, countInBeatsLeft: countIn,
                                live: live, newlyFinished: unreported, passes: passes, inputGaps: inputGaps)
    }

    /// Stable fingerprint of the configuration (FNV-1a of its sorted JSON).
    static func fingerprint(_ config: PracticeConfig) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = (try? encoder.encode(config)) ?? Data()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in bytes { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16)
    }
}

extension PracticeSession {
    /// Number of buffered detected events (diagnostics and memory tests).
    public var debugBufferedEvents: Int { bufferedEventCount }
}
