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

/// Simulates a take: audio of the given passes (each rendered with its own mistakes) starts after the
/// count-in and reaches the input `latency` seconds late. Feeds blocks and ticks, returns the snapshots.
@discardableResult
func play(_ session: PracticeSession, passes: [ErrorInjection], latency: Double, startTime: Double = 10,
          extraSeconds: Double = 1, onTick: (Double, PracticeSnapshot) -> Void = { _, _ in }) -> [PracticeSnapshot] {
    let synth = TabSynth(sampleRate: sr)
    var audio = [Float](repeating: 0, count: Int((session.countInDuration + latency) * sr))
    for errors in passes {
        audio += synth.render(Performance.notes(for: session.timeline, errors: errors), duration: session.timeline.duration,
                              noiseLevel: errors.noiseLevel, seed: UInt64(audio.count))
    }
    audio += [Float](repeating: 0, count: Int(extraSeconds * sr))
    session.start(at: startTime)
    var snapshots: [PracticeSnapshot] = []
    var i = 0
    let block = 512
    while i < audio.count {
        let t = startTime + Double(i) / sr
        session.process(Array(audio[i..<min(i + block, audio.count)]), at: t)
        let now = t + Double(block) / sr
        let s = session.tick(now: now)
        onTick(now, s)
        snapshots.append(s)
        i += block
    }
    return snapshots
}

struct ConfigTests {
    @Test func partialJSONKeepsDefaults() throws {
        let json = #"{"scoring": {"hardWindow": 0.05}, "countInBars": 2, "pitch": {"silenceDB": -70}}"#
        let c = PracticeConfig.load(from: Data(json.utf8))
        #expect(c.scoring.hardWindow == 0.05)
        #expect(c.scoring.normalWindow == ScoringConfig().normalWindow)
        #expect(c.countInBars == 2)
        #expect(c.pitch.silenceDB == -70)
        #expect(c.pitch.hop == PitchDSPConfig().hop)
        #expect(c.synth == TabSynthConfig())
    }

    @Test func brokenJSONFallsBackToDefaults() {
        #expect(PracticeConfig.load(from: Data("{ not json".utf8)) == PracticeConfig().validated())
    }

    @Test func valuesAreClamped() {
        let c = PracticeConfig.load(from: Data(#"{"countInBars": 99, "liveMargin": -1, "scoring": {"perfectFraction": 5}}"#.utf8))
        #expect(c.countInBars == 4 && c.liveMargin == 0 && c.scoring.perfectFraction == 1)
    }

    @Test func fullRoundTrip() throws {
        let c = PracticeConfig(countInBars: 2)
        #expect(try JSONDecoder().decode(PracticeConfig.self, from: JSONEncoder().encode(c)) == c)
    }
}

struct SettingsTests {
    @Test func speedIsClamped() {
        #expect(PracticeSettings(speed: 0.1).speed == 0.4)
        #expect(PracticeSettings(speed: 2).speed == 1.2)
        #expect(PracticeSettings(speed: .nan).speed == 1)
    }

    @Test func invalidPhraseIsRejected() {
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
    @Test func cleanTakeWithLatencyScoresPerfectlyAndIsSaved() throws {
        let store = InMemoryAttemptStore()
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr,
                                          latency: 0.03, store: store, now: { Date(timeIntervalSince1970: 1000) })
        var states: [PracticeState] = []
        play(session, passes: [.none], latency: 0.03) { _, s in if states.last != s.state { states.append(s.state) } }
        #expect(states == [.countIn, .playing(pass: 1), .finished])
        let pass = try #require(session.passes.first)
        #expect(pass.result.summary.percentage == 100)
        #expect(pass.result.summary.extraNotes == 0)
        #expect(abs(pass.result.summary.meanOffsetMs ?? 99) < 5, "latency compensated")
        #expect(store.all.count == 1)
        #expect(store.all[0].bpm == 120 && store.all[0].phraseID == phrase.id && store.all[0].pass == 1)
        #expect(store.all[0].date == Date(timeIntervalSince1970: 1000))
        #expect(try store.attempts(forPhrase: phrase.id).count == 1)
    }

    @Test func uncompensatedLatencyShowsAsLate() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0)
        play(session, passes: [.none], latency: 0.05)
        let mean = try #require(session.passes.first?.result.summary.meanOffsetMs)
        #expect(abs(mean - 50) < 5)
    }

    @Test func loopScoresEachPassSeparately() throws {
        let store = InMemoryAttemptStore()
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true), sampleRate: sr,
                                          latency: 0.02, store: store)
        let ids = session.timeline.scoredNotes.map(\.id)
        let bad = ErrorInjection(noteErrors: [ids[3]: .wrongPitch(semitones: 1), ids[9]: .skipped])
        var maxPass = 0
        play(session, passes: [.none, bad, .none], latency: 0.02) { _, s in
            if case .playing(let p) = s.state { maxPass = max(maxPass, p) }
        }
        session.stop()
        #expect(maxPass >= 3)
        #expect(session.passes.count == 3)
        let percentages = session.passes.map { $0.result.summary.percentage }
        #expect(percentages[0] == 100 && percentages[2] == 100, "\(percentages)")
        #expect(abs(percentages[1] - 87.5) < 0.01, "\(percentages)")
        #expect(session.passes[1].result.summary.counts[.wrong] == 1)
        let extras = session.passes.flatMap { p in p.result.extraEvents.map { "\(p.pass): \($0.kind)@\($0.time)=\(String(describing: $0.midi))" } }
        #expect(extras.isEmpty, "\(extras)")
        #expect(store.all.map(\.pass) == [1, 2, 3])
    }

    @Test func liveResultsNeverChangeOnceShown() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0.02)
        let ids = session.timeline.scoredNotes.map(\.id)
        var shown: [Int: NoteOutcome] = [:]
        var sawLive = false
        play(session, passes: [ErrorInjection(noteErrors: [ids[5]: .timing(ms: 70)])], latency: 0.02) { _, s in
            guard let live = s.live else { return }
            sawLive = true
            for n in live.notes where n.outcome != .pending {
                if let before = shown[n.noteID] { #expect(before == n.outcome) } else { shown[n.noteID] = n.outcome }
            }
        }
        #expect(sawLive)
        #expect(shown[ids[5]] == .late)
        #expect(session.passes.first?.result.notes.first { $0.noteID == ids[5] }?.outcome == .late)
    }

    @Test func pauseAbandonsThePassAndResumeRestartsIt() throws {
        let store = InMemoryAttemptStore()
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, store: store)
        // First attempt: interrupted 1 s into the phrase.
        session.start(at: 0)
        session.tick(now: session.countInDuration + 1)
        session.pause()
        #expect(session.state == .paused)
        session.process([Float](repeating: 0.1, count: 512), at: 6)   // ignored while paused
        #expect(session.tick(now: 7).state == .paused)
        session.resume(at: 20)
        #expect(session.state == .countIn)
        #expect(session.passStart(0) == 20 + session.countInDuration)
        // The resumed take is played cleanly and scored as pass 1.
        let snapshots = playResumed(session, at: 20)
        #expect(snapshots.last?.state == .finished)
        #expect(session.passes.count == 1 && session.passes[0].result.summary.percentage == 100)
        #expect(store.all.count == 1)
    }

    /// Plays a clean pass into an already started (resumed) session.
    private func playResumed(_ session: PracticeSession, at start: Double) -> [PracticeSnapshot] {
        let synth = TabSynth(sampleRate: sr)
        let audio = [Float](repeating: 0, count: Int(session.countInDuration * sr))
            + synth.render(Performance.notes(for: session.timeline), duration: session.timeline.duration)
            + [Float](repeating: 0, count: Int(sr))
        var snapshots: [PracticeSnapshot] = []
        var i = 0
        while i < audio.count {
            let t = start + Double(i) / sr
            session.process(Array(audio[i..<min(i + 512, audio.count)]), at: t)
            snapshots.append(session.tick(now: t + 512 / sr))
            i += 512
        }
        return snapshots
    }

    @Test func countInSnapshot() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        session.start(at: 0)
        #expect(session.tick(now: 0.1).countInBeatsLeft == 4)
        #expect(session.tick(now: 1.6).countInBeatsLeft == 1)
        #expect(session.tick(now: 2.1).state == .playing(pass: 1))
    }
}

struct ScheduleTests {
    @Test func clicksForCountInAndPhrase() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(metronome: true), sampleRate: sr)
        session.start(at: 5)
        let clicks = session.clicks(from: 5, to: 5 + session.countInDuration + session.timeline.duration)
        #expect(clicks.count == 4 + 8)
        #expect(clicks.first?.time == 5 && clicks.first?.isDownbeat == true)
        #expect(clicks[4].time == 7 && clicks[4].isDownbeat)
        #expect(clicks.filter(\.isDownbeat).count == 3)
    }

    @Test func noPhraseClicksWithoutMetronome() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(metronome: false), sampleRate: sr)
        session.start(at: 0)
        #expect(session.clicks(from: 0, to: 10).count == 4)   // count-in only
    }
}

/// A scripted detector: exact control over event times.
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
}

struct InjectedDetectorTests {
    @Test func eventsAreRebasedToPhraseTime() throws {
        // Stream starts at 100 s; count-in 2 s; latency 40 ms; every note played exactly on time.
        let s0 = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let notes = s0.timeline.scoredNotes
        let events = notes.map { PlayedEvent(time: s0.countInDuration + $0.time + 0.04, midi: Double($0.pitch)) }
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
    /// `Config/PracticeConfig.json` (shipped in the app) must decode and match the code's defaults.
    @Test func configFileMatchesDefaults() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let data = try Data(contentsOf: url.appendingPathComponent("Config").appendingPathComponent("PracticeConfig.json"))
        #expect(try JSONDecoder().decode(PracticeConfig.self, from: data) == PracticeConfig())
    }
}
