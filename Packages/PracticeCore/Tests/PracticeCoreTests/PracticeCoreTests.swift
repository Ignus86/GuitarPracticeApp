import Foundation
import Testing
import PitchDSP
import Scoring
import TabModel
import TabSynth
import Timeline
@testable import PracticeCore

let sr = 48_000.0

/// Two bars of eighths at 120 bpm (2 s per bar).
func song() -> Song {
    let pitches = [(1, 5), (1, 8), (2, 5), (2, 8), (3, 5), (3, 7), (2, 8), (1, 5)]
    let bar1 = pitches.map { Beat(duration: Duration(.eighth), notes: [Note(string: $0.0, fret: $0.1)]) }
    let bar2 = pitches.reversed().map { Beat(duration: Duration(.eighth), notes: [Note(string: $0.0, fret: $0.1 + 2)]) }
    return Song(title: "T", masterBars: [MasterBar(), MasterBar()], tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                tracks: [Track(name: "Gtr", bars: [Bar(voices: [Voice(beats: bar1)]), Bar(voices: [Voice(beats: bar2)])])])
}

let phrase = Phrase(songID: "song-1", name: "Assolo 1-2", trackIndex: 0, firstBar: 0, lastBar: 1)

/// Audio a player produces for a take: silence for the count-in, then each pass with its own mistakes.
func takeAudio(_ session: PracticeSession, passes: [ErrorInjection], extraSeconds: Double = 1) -> [Float] {
    let synth = TabSynth(sampleRate: sr)
    var audio = [Float](repeating: 0, count: Int(session.countInDuration * sr))
    for errors in passes {
        audio += synth.render(Performance.notes(for: session.timeline, errors: errors), duration: session.timeline.duration,
                              noiseLevel: errors.noiseLevel, seed: UInt64(audio.count))
    }
    return audio + [Float](repeating: 0, count: Int(extraSeconds * sr))
}

/// Feeds a take: audio reaches the input `latency` late (captured later); ticks with `now` = capture time.
/// Returns the snapshots; `stopAt` stops the take at a given offset from the start.
@discardableResult
func play(_ session: PracticeSession, audio: [Float], latency: Double, startTime: Double = 10, block: Int = 512,
          stopAfter: Double? = nil, onTick: (Double, PracticeSnapshot) -> Void = { _, _ in }) -> [PracticeSnapshot] {
    let input = [Float](repeating: 0, count: Int(latency * sr)) + audio
    session.start(at: startTime)
    var snapshots: [PracticeSnapshot] = []
    var i = 0
    while i < input.count {
        let t = startTime + Double(i) / sr
        if let stop = stopAfter, t - startTime >= stop {
            session.stop(at: t)
            snapshots.append(session.tick(now: t))
            break
        }
        session.process(Array(input[i..<min(i + block, input.count)]), at: t)
        let now = t + Double(block) / sr
        let s = session.tick(now: now)
        onTick(now, s)
        snapshots.append(s)
        i += block
    }
    return snapshots
}

struct ConfigTests {
    @Test func partialJSONKeepsDefaults() {
        let json = #"{"scoring": {"hardWindow": 0.05}, "countInBars": 2, "pitch": {"silenceDB": -70}}"#
        let (c, warnings) = PracticeConfig.load(from: Data(json.utf8))
        #expect(warnings.isEmpty)
        #expect(c.scoring.hardWindow == 0.05)
        #expect(c.scoring.normalWindow == ScoringConfig().normalWindow)
        #expect(c.countInBars == 2)
        #expect(c.pitch.silenceDB == -70)
        #expect(c.pitch.hop == PitchDSPConfig().hop)
        #expect(c.synth == TabSynthConfig())
    }

    @Test func badSectionOnlyResetsThatSection() {
        let json = #"{"scoring": {"hardWindow": "fast"}, "pitch": {"silenceDB": -70}, "countInBars": 3.5, "colour": 1, "timeline": {"minBendCentsForTarget": 40, "typo": 1}}"#
        let (c, warnings) = PracticeConfig.load(from: Data(json.utf8))
        #expect(c.pitch.silenceDB == -70)
        #expect(c.scoring == ScoringConfig().validated())
        #expect(c.countInBars == 1)
        #expect(c.timeline.minBendCentsForTarget == 40)
        #expect(warnings.contains { $0.contains("scoring") })
        #expect(warnings.contains { $0.contains("countInBars") })
        #expect(warnings.contains { $0.contains("colour") })
        #expect(warnings.contains { $0.contains("timeline.typo") })
    }

    @Test func brokenJSONFallsBackToDefaults() {
        let (c, warnings) = PracticeConfig.load(from: Data("{ not json".utf8))
        #expect(c == PracticeConfig().validated())
        #expect(warnings.count == 1)
    }

    @Test func valuesAreClamped() {
        let c = PracticeConfig.load(from: Data(#"{"countInBars": 99, "liveMargin": -1, "scoring": {"perfectFraction": 5}, "synth": {"masterGain": 50}}"#.utf8)).config
        #expect(c.countInBars == 4 && c.liveMargin == 0 && c.scoring.perfectFraction == 1 && c.synth.masterGain == 2)
    }

    @Test func fullRoundTrip() throws {
        let c = PracticeConfig(countInBars: 2)
        #expect(try JSONDecoder().decode(PracticeConfig.self, from: JSONEncoder().encode(c)) == c)
    }

    @Test func settleCoversSlowDecisions() {
        let c = PracticeConfig()
        #expect(c.settleDelay >= c.detectorDelay)
        #expect(c.settleDelay >= c.scoring.octaveCheckSeconds)
    }
}

struct SettingsTests {
    @Test func speedIsClamped() {
        #expect(PracticeSettings(speed: 0.1).speed == 0.4)
        #expect(PracticeSettings(speed: 2).speed == 1.2)
        #expect(PracticeSettings(speed: .nan).speed == 1)
    }

    @Test func invalidInputIsRejected() {
        #expect(throws: PracticeError.invalidPhrase) {
            try PracticeSession(song: song(), phrase: Phrase(songID: "s", name: "x", trackIndex: 0, firstBar: 0, lastBar: 9),
                                settings: PracticeSettings(), sampleRate: sr)
        }
        #expect(throws: PracticeError.invalidSampleRate) {
            try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: 100)
        }
    }

    @Test func effectiveTempoAndCountIn() throws {
        let s = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(speed: 0.5), sampleRate: sr)
        #expect(s.effectiveBPM == 60)
        #expect(s.countInDuration == 4)
        #expect(s.timeline.duration == 8)
    }
}

struct TakeTests {
    @Test func cleanTakeWithLatencyScoresPerfectly() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr,
                                          latency: 0.03, now: { Date(timeIntervalSince1970: 1000) })
        var states: [PracticeState] = []
        var reported: [PassResult] = []
        play(session, audio: takeAudio(session, passes: [.none]), latency: 0.03) { _, s in
            if states.last != s.state { states.append(s.state) }
            reported += s.newlyFinished
        }
        #expect(states == [.countIn, .playing(pass: 1), .finished])
        let pass = try #require(session.passes.first)
        #expect(pass.result.summary.percentage == 100)
        #expect(pass.result.summary.extraNotes == 0)
        #expect(abs(pass.result.summary.meanOffsetMs ?? 99) < 5, "latency compensated")
        #expect(reported.count == 1)
        let attempt = reported[0].attempt
        #expect(attempt.bpm == 120 && attempt.phraseID == phrase.id && attempt.pass == 1 && attempt.latency == 0.03)
        #expect(attempt.firstBar == 0 && attempt.lastBar == 1 && !attempt.configHash.isEmpty)
        #expect(attempt.date < Date(timeIntervalSince1970: 1000))     // pass start, not finalization time
    }

    @Test func uncompensatedLatencyShowsAsLate() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0)
        play(session, audio: takeAudio(session, passes: [.none]), latency: 0.05)
        let mean = try #require(session.passes.first?.result.summary.meanOffsetMs)
        #expect(abs(mean - 50) < 5)
    }

    @Test func loopScoresEachPassSeparately() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true), sampleRate: sr, latency: 0.02)
        let ids = session.timeline.scoredNotes.map(\.id)
        let bad = ErrorInjection(noteErrors: [ids[3]: .wrongPitch(semitones: 1), ids[9]: .skipped])
        var maxPass = 0
        var reported: [Int] = []
        play(session, audio: takeAudio(session, passes: [.none, bad, .none]), latency: 0.02) { _, s in
            if let p = s.currentPass { maxPass = max(maxPass, p) }
            reported += s.newlyFinished.map(\.pass)
        }
        #expect(maxPass >= 3)
        #expect(session.passes.count == 3)
        #expect(reported == [1, 2, 3])
        let percentages = session.passes.map { $0.result.summary.percentage }
        #expect(percentages[0] == 100 && percentages[2] == 100, "\(percentages)")
        #expect(abs(percentages[1] - 87.5) < 0.01, "\(percentages)")
        #expect(session.passes[1].result.summary.counts[.wrong] == 1)
        let extras = session.passes.flatMap { p in p.result.extraEvents.map { "\(p.pass)@\($0.time)" } }
        #expect(extras.isEmpty, "\(extras)")
    }

    @Test func lastNoteSkippedAtLoopBoundaryIsNotStolenFromNextPass() throws {
        // The phrase starts and ends near the same pitch region; skip the last note of pass 1.
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(difficulty: .easy, loop: true),
                                          sampleRate: sr, latency: 0)
        let last = try #require(session.timeline.scoredNotes.last)
        play(session, audio: takeAudio(session, passes: [ErrorInjection(noteErrors: [last.id: .skipped]), .none]), latency: 0)
        session.stop(at: 100)
        #expect(session.passes.count == 2)
        #expect(session.passes[0].result.notes.last?.outcome == .missed)
        #expect(session.passes[1].result.summary.percentage == 100)
    }

    @Test func liveResultsNeverChangeOnceShownEvenWithLatency() throws {
        // Latency (40 ms) larger than the live margin; a note played 90 ms late must end up "late", never "missed".
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0.04)
        let ids = session.timeline.scoredNotes.map(\.id)
        var shown: [Int: NoteOutcome] = [:]
        play(session, audio: takeAudio(session, passes: [ErrorInjection(noteErrors: [ids[5]: .timing(ms: 90)])]), latency: 0.04) { _, s in
            for n in s.live.values.flatMap(\.notes) where n.outcome != .pending {
                if let before = shown[n.noteID] { #expect(before == n.outcome) } else { shown[n.noteID] = n.outcome }
            }
        }
        #expect(shown[ids[5]] == .late)
        #expect(session.passes.first?.result.notes.first { $0.noteID == ids[5] }?.outcome == .late)
    }

    @Test func tickRunningAheadOfInputDoesNotMarkNotesMissed() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let audio = takeAudio(session, passes: [.none])
        session.start(at: 0)
        // Only the count-in and the first second are analysed, but the clock says 3.5 s into the phrase.
        let analysed = Int((session.countInDuration + 1) * sr)
        var i = 0
        while i < analysed { session.process(Array(audio[i..<i + 480]), at: Double(i) / sr); i += 480 }
        let snapshot = session.tick(now: session.countInDuration + 3.5)
        let outcomes = snapshot.live[1]?.notes.map(\.outcome) ?? []
        #expect(!outcomes.contains(.missed), "\(outcomes)")
        #expect(session.passes.isEmpty)
    }

    @Test func stopRightAfterTheEndKeepsTheCompletePass() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let snapshots = play(session, audio: takeAudio(session, passes: [.none], extraSeconds: 0.5), latency: 0,
                             stopAfter: session.countInDuration + session.timeline.duration + 0.05)
        #expect(session.state == .finished)
        #expect(session.passes.count == 1)
        #expect(session.passes[0].result.summary.percentage >= 93)
        #expect(snapshots.last?.newlyFinished.count == 1)
    }

    @Test func stopMidPassDropsIt() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        play(session, audio: takeAudio(session, passes: [.none]), latency: 0, stopAfter: session.countInDuration + 2)
        #expect(session.state == .finished)
        #expect(session.passes.isEmpty)
    }

    @Test func pauseDuringPlayAbandonsThePassAndResumeRestartsIt() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let audio = takeAudio(session, passes: [.none])
        session.start(at: 0)
        var i = 0
        let pauseAt = Int((session.countInDuration + 1.2) * sr)
        while i < pauseAt { session.process(Array(audio[i..<i + 480]), at: Double(i) / sr); session.tick(now: Double(i + 480) / sr); i += 480 }
        session.pause(at: Double(i) / sr)
        #expect(session.state == .paused && session.passes.isEmpty)
        session.process([Float](repeating: 0.1, count: 512), at: 6)   // ignored while paused
        #expect(session.tick(now: 7).state == .paused)
        let plan = try #require(session.resume(at: 20))
        #expect(session.state == .countIn)
        #expect(plan.firstPassStart == 20 + session.countInDuration)
        feedResumed(session, audio: audio, at: 20)
        #expect(session.state == .finished)
        #expect(session.passes.map(\.pass) == [1])
        #expect(session.passes[0].result.summary.percentage == 100)
    }

    @Test func pauseDuringCountInThenResume() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        session.start(at: 0)
        session.tick(now: 0.5)
        session.pause(at: 0.5)
        #expect(session.state == .paused)
        session.resume(at: 5)
        feedResumed(session, audio: takeAudio(session, passes: [.none]), at: 5)
        #expect(session.passes.count == 1 && session.passes[0].result.summary.percentage == 100)
    }

    @Test func startAgainAfterFinishedAndTickBeforeStart() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        #expect(session.tick(now: 3).state == .ready)
        let audio = takeAudio(session, passes: [.none])
        play(session, audio: audio, latency: 0, startTime: 0)
        #expect(session.passes.count == 1)
        play(session, audio: audio, latency: 0, startTime: 50)
        #expect(session.passes.count == 1 && session.passes[0].result.summary.percentage == 100)
    }

    @Test func inputGapIsDetectedAndReanchored() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let audio = takeAudio(session, passes: [.none])
        session.start(at: 0)
        var i = 0
        var snapshot: PracticeSnapshot?
        while i + 480 <= audio.count {
            var t = Double(i) / sr
            if t >= 1.0 && t < 1.1 { i += 480; continue }        // 100 ms dropout during the count-in
            t = Double(i) / sr
            session.process(Array(audio[i..<i + 480]), at: t)
            snapshot = session.tick(now: t + 0.01)
            i += 480
        }
        #expect((snapshot?.inputGaps ?? 0) >= 1)
        #expect(session.passes.first?.result.summary.percentage == 100)
    }

    @Test func longLoopKeepsMemoryBounded() throws {
        // Scripted detector: one event per expected note, 20 passes.
        let probe = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true), sampleRate: sr)
        let d = probe.timeline.duration
        let events = (0..<20).flatMap { pass in
            probe.timeline.scoredNotes.map { PlayedEvent(time: probe.countInDuration + Double(pass) * d + $0.time, midi: Double($0.pitch)) }
        }
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true), sampleRate: sr,
                                          detector: { ScriptedDetector(events, sampleRate: sr) })
        session.start(at: 0)
        var t = 0.0
        while t < probe.countInDuration + 20 * d + 1 {
            session.process([Float](repeating: 0, count: 480), at: t)
            t += 0.01
            session.tick(now: t)
        }
        session.stop(at: t)
        #expect(session.passes.count == 20)
        #expect(session.passes.allSatisfy { $0.result.summary.percentage == 100 })
        #expect(session.debugBufferedEvents < 40)
    }

    @Test func countInSnapshot() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        session.start(at: 0)
        #expect(session.tick(now: 0.1).countInBeatsLeft == 4)
        #expect(session.tick(now: 1.6).countInBeatsLeft == 1)
        #expect(session.tick(now: 2.1).state == .playing(pass: 1))
    }

    @Test func noCountIn() throws {
        var config = PracticeConfig()
        config.countInBars = 0
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), config: config, sampleRate: sr)
        let plan = try #require(session.start(at: 3))
        #expect(plan.firstPassStart == 3)
        #expect(session.tick(now: 3.01).state == .playing(pass: 1))
    }

    /// Plays a clean pass into an already started (resumed) session.
    private func feedResumed(_ session: PracticeSession, audio: [Float], at start: Double) {
        var i = 0
        while i < audio.count {
            let t = start + Double(i) / sr
            session.process(Array(audio[i..<min(i + 512, audio.count)]), at: t)
            session.tick(now: t + 512 / sr)
            i += 512
        }
    }
}

struct ScheduleTests {
    @Test func clicksForCountInAndPhraseAcrossLoops() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true, metronome: true), sampleRate: sr)
        let plan = try #require(session.start(at: 5))
        let clicks = plan.clicks(from: 5, to: 5 + session.countInDuration + 2 * session.timeline.duration)
        #expect(clicks.count == 4 + 16)
        #expect(clicks.first?.time == 5 && clicks.first?.isDownbeat == true && clicks.first?.isCountIn == true)
        #expect(clicks[4].time == 7 && clicks[4].isDownbeat && !clicks[4].isCountIn)
        #expect(clicks.filter(\.isDownbeat).count == 5)
        #expect(plan.passCount == nil && plan.end == nil)
    }

    @Test func noPhraseClicksWithoutMetronome() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(metronome: false), sampleRate: sr)
        let plan = try #require(session.start(at: 0))
        #expect(plan.clicks(from: 0, to: 10).count == 4)
        #expect(plan.end == session.countInDuration + session.timeline.duration)
    }

    @Test func guideNotesFollowPassesAndSpeed() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(speed: 0.5, loop: true, guide: true), sampleRate: sr)
        let plan = try #require(session.start(at: 1))
        let first = plan.guide(from: 0, to: plan.passStart(1))
        #expect(first.count == 16)
        #expect(first.first?.time == plan.firstPassStart)
        #expect(abs((first[1].time - first[0].time) - 0.5) < 1e-9)    // eighths at half speed
        #expect(plan.guide(from: plan.passStart(1), to: plan.passStart(2)).first?.time == plan.passStart(1))
    }

    @Test func listenPlanHasOnlyTheGuide() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let plan = PracticeSchedule.listen(timeline: session.timeline, at: 2)
        #expect(plan.firstPassStart == 2)
        #expect(plan.clicks(from: 0, to: 100).isEmpty)
        #expect(plan.guide(from: 0, to: 100).count == 16)
        #expect(plan.end == 2 + session.timeline.duration)
    }
}

struct CalibrationTests {
    @Test func estimatesRoundTripAndRejectsOutliers() throws {
        let clicks = (0..<8).map { Double($0) * 0.5 }
        var onsets = clicks.map { $0 + 0.023 + (($0 * 7).truncatingRemainder(dividingBy: 1) - 0.5) * 0.004 }
        onsets[3] += 0.15         // a sloppy note
        let estimate = try #require(LatencyCalibrator.estimate(clicks: clicks, onsets: onsets))
        #expect(abs(estimate.latency - 0.023) < 0.002)
        #expect(estimate.notesUsed == 7)
    }

    @Test func tooFewNotesGiveNoEstimate() {
        #expect(LatencyCalibrator.estimate(clicks: [0, 0.5, 1], onsets: [0.02, 0.52]) == nil)
        #expect(LatencyCalibrator.estimate(clicks: [], onsets: [0.1]) == nil)
    }
}

struct StoreTests {
    @Test func inMemoryStoreRoundTrip() async throws {
        let store = InMemoryPracticeStore()
        let entry = SongEntry(id: "song-1", title: "T", artist: "A", importedAt: Date(timeIntervalSince1970: 1), fileName: "t.gp")
        try await store.saveSong(song(), entry: entry)
        try await store.savePhrase(phrase)
        #expect(try await store.songs() == [entry])
        #expect(try await store.phrases(forSong: "song-1") == [phrase])
        try await store.saveLastSession(LastSession(phraseID: phrase.id, settings: PracticeSettings(speed: 0.8)))
        try await store.saveAppSettings(AppSettings(latency: 0.01, pluginID: "tonex", guideVolume: 0.2))
        #expect(try await store.appSettings().pluginID == "tonex")
        #expect(try await store.lastSession()?.settings.speed == 0.8)
        try await store.deleteSong(id: "song-1")
        #expect(try await store.phrases(forSong: "song-1").isEmpty)
    }

    @Test func attemptsEncodeCountsAsKeyedObject() throws {
        let summary = ScoreSummary([NoteResult(noteID: 0, outcome: .perfect)], extras: 0)
        let json = String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)
        #expect(json.contains("\"perfect\":1"))
    }
}

/// A scripted detector: exact control over event times (reported 90 ms after they happen).
final class ScriptedDetector: NoteDetecting {
    var pending: [PlayedEvent]
    var fed = 0.0
    let sampleRate: Double

    init(_ events: [PlayedEvent], sampleRate: Double) {
        pending = events
        self.sampleRate = sampleRate
    }

    func process(_ samples: [Float]) -> (events: [PlayedEvent], pitch: [PitchSample]) {
        fed += Double(samples.count) / sampleRate
        let ready = pending.filter { $0.time + 0.09 <= fed }
        pending.removeAll { $0.time + 0.09 <= fed }
        return (ready, [])
    }

    func flush() -> [PlayedEvent] {
        let all = pending.filter { $0.time <= fed }
        pending.removeAll { $0.time <= fed }
        return all
    }
}

struct InjectedDetectorTests {
    @Test func eventsAreRebasedToPhraseTime() throws {
        // Stream starts at 100 s; count-in 2 s; latency 40 ms; every note played exactly on time.
        let s0 = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let events = s0.timeline.scoredNotes.map { PlayedEvent(time: s0.countInDuration + $0.time + 0.04, midi: Double($0.pitch)) }
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0.04,
                                          detector: { ScriptedDetector(events, sampleRate: sr) })
        session.start(at: 100)
        var t = 100.0
        while session.state != .finished && t < 110 {
            session.process([Float](repeating: 0, count: 480), at: t)
            t += 0.01
            session.tick(now: t)
        }
        let result = try #require(session.passes.first?.result)
        #expect(result.notes.allSatisfy { $0.outcome == .perfect && abs($0.offsetMs ?? 99) < 0.001 })
    }
}

struct RepositoryConfigFileTests {
    /// `Config/PracticeConfig.json` (shipped in the app) must decode without warnings and match the code's defaults.
    @Test func configFileMatchesDefaults() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let data = try Data(contentsOf: url.appendingPathComponent("Config").appendingPathComponent("PracticeConfig.json"))
        let (config, warnings) = PracticeConfig.load(from: data)
        #expect(warnings.isEmpty, "\(warnings)")
        #expect(config == PracticeConfig().validated())
    }
}
