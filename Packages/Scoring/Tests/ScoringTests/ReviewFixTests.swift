import Foundation
import Testing
@testable import Scoring

struct RobustInputTests {
    @Test func nonFinitePitchesDoNotCrash() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.3, onsetPitch: 60)]
        for midi in [Double.nan, .infinity, -.infinity, 1e300, -5] {
            let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: midi), PlayedEvent(time: 1.2, midi: midi, kind: .glide)],
                                   pitchTrack: [PitchSample(time: 1.05, midi: midi)], difficulty: .normal)
            #expect(r.notes[0].outcome == .wrong)
        }
    }

    @Test func invalidConfigIsClamped() {
        let c = ScoringConfig(normalWindow: .nan, perfectFraction: 7, bendGrace: -1, unpitchedPitchEnd: .infinity).validated()
        #expect(c.normalWindow == 0.1 && c.perfectFraction == 1 && c.bendGrace == 0 && c.unpitchedPitchEnd == 0.1)
        let r = Scorer(config: ScoringConfig(normalWindow: .nan)).score(expected: [ScoringNote(id: 0, time: 0, duration: 1, onsetPitch: 60)],
                                                                        played: [PlayedEvent(time: 0.05, midi: 60)], difficulty: .normal, judgedUntil: .nan)
        #expect(r.notes[0].outcome.isHit)
    }

    @Test func resultsRoundTripThroughCodable() throws {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.3, onsetPitch: 60), ScoringNote(id: 1, time: 1.3, duration: 0.3, onsetPitch: 62, barIndex: 2)]
        let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1.01, midi: 60), PlayedEvent(time: 1.9, midi: 70)], difficulty: .normal)
        let decoded = try JSONDecoder().decode(ScoreResult.self, from: JSONEncoder().encode(r))
        #expect(decoded == r)
        #expect(decoded.summary.barsWithMostErrors == [BarErrors(barIndex: 2, errors: 1)])
    }
}

struct LegatoEvidenceFixTests {
    private let scorer = Scorer()

    /// A (picked) – B (hammer) – A (pull-off): sixteenths 100 ms apart.
    private let notes = [
        ScoringNote(id: 0, time: 1.0, duration: 0.1, onsetPitch: 60),
        ScoringNote(id: 1, time: 1.1, duration: 0.1, onsetPitch: 62, isLegato: true),
        ScoringNote(id: 2, time: 1.2, duration: 0.1, onsetPitch: 60, isLegato: true),
    ]

    private func track(_ segments: [(until: Double, midi: Double)]) -> [PitchSample] {
        stride(from: 1.0, to: 1.4, by: 0.005).map { t in PitchSample(time: t, midi: segments.first { t < $0.until }?.midi ?? segments.last!.midi) }
    }

    @Test func missingPullOffIsNotHitByEarlierSustain() {
        // The player hammers to 62 and stays there: the pull-off back to 60 never happens.
        let r = scorer.score(expected: notes, played: [PlayedEvent(time: 1.0, midi: 60)],
                             pitchTrack: track([(1.1, 60), (9, 62)]), difficulty: .easy)
        #expect(r.notes.map(\.outcome) == [.perfect, .perfect, .missed])
    }

    @Test func completeLegatoLineIsHit() {
        let r = scorer.score(expected: notes, played: [PlayedEvent(time: 1.0, midi: 60)],
                             pitchTrack: track([(1.11, 60), (1.21, 62), (9, 60)]), difficulty: .easy)
        #expect(r.notes.allSatisfy { $0.outcome.isHit })
        #expect(abs((r.notes[2].offsetMs ?? 0) - 10) < 6)
    }

    @Test func sameSamplesCannotProveTwoNotes() {
        let repeated = [ScoringNote(id: 0, time: 1.0, duration: 0.1, onsetPitch: 60),
                        ScoringNote(id: 1, time: 1.1, duration: 0.1, onsetPitch: 62, isLegato: true),
                        ScoringNote(id: 2, time: 1.15, duration: 0.1, onsetPitch: 62, isLegato: true)]
        let r = scorer.score(expected: repeated, played: [PlayedEvent(time: 1.0, midi: 60)],
                             pitchTrack: track([(1.1, 60), (9, 62)]), difficulty: .normal)
        #expect(r.notes[1].outcome.isHit)
        #expect(r.notes[2].outcome == .missed)
    }
}

struct LiveScoringFixTests {
    @Test func stabilizedKeepsShownOutcomes() {
        // Two A notes; first an event that the DP gives to note 2, later one that re-pairs.
        let ns = [ScoringNote(id: 0, time: 0, duration: 0.1, onsetPitch: 60), ScoringNote(id: 1, time: 0.12, duration: 0.1, onsetPitch: 60)]
        let scorer = Scorer()
        let first = scorer.score(expected: ns, played: [PlayedEvent(time: 0.07, midi: 60)], difficulty: .normal, judgedUntil: 0.25)
        let later = scorer.score(expected: ns, played: [PlayedEvent(time: 0.07, midi: 60), PlayedEvent(time: 0.15, midi: 60)],
                                 difficulty: .normal, judgedUntil: 0.4)
        let shown = later.stabilized(previous: first)
        for (a, b) in zip(first.notes, shown.notes) where a.outcome != .pending { #expect(a == b) }
        #expect(shown.summary == ScoreSummary(shown.notes, extras: shown.extraEvents.count))
    }

    @Test func replayWithDetectorDelayNeverFlips() {
        // Events become known 90 ms after they happen; judge up to now − 90 ms − 20 ms.
        let ns = (0..<20).map { ScoringNote(id: $0, time: Double($0) * 0.15, duration: 0.15, onsetPitch: 60 + $0 % 3) }
        let played = ns.enumerated().compactMap { i, n in i == 7 ? nil : PlayedEvent(time: n.time + 0.02, midi: Double(n.onsetPitch)) }
        let scorer = Scorer()
        var shown: ScoreResult?
        var firstFinal: [Int: NoteOutcome] = [:]
        for now in stride(from: 0.0, through: 3.5, by: 0.05) {
            let known = played.filter { $0.time + 0.09 <= now }
            let r = scorer.score(expected: ns, played: known, difficulty: .normal, judgedUntil: now - 0.11).stabilized(previous: shown)
            for n in r.notes where n.outcome != .pending {
                if let earlier = firstFinal[n.noteID] { #expect(earlier == n.outcome) } else { firstFinal[n.noteID] = n.outcome }
            }
            shown = r
        }
        #expect(firstFinal[7] == .missed)
        #expect(firstFinal.filter { $0.key != 7 }.values.allSatisfy { $0.isHit })
    }
}

struct PerformanceAndAbsorptionTests {
    @Test func longSongScoresQuickly() {
        let ns = (0..<3000).map { ScoringNote(id: $0, time: Double($0) * 0.1, duration: 0.1, onsetPitch: 50 + $0 % 20) }
        var played = ns.map { PlayedEvent(time: $0.time + 0.01, midi: Double($0.onsetPitch)) }
        played += (0..<2000).map { PlayedEvent(time: Double($0) * 0.15 + 0.05, midi: 90) }
        let track = (0..<60_000).map { PitchSample(time: Double($0) * 0.005, midi: 60) }
        let start = Date()
        let r = Scorer().score(expected: ns, played: played, pitchTrack: track, difficulty: .normal)
        let elapsed = Date().timeIntervalSince(start)
        #expect(r.notes.allSatisfy { $0.outcome.isHit })
        #expect(elapsed < 10, "took \(elapsed) s")   // debug build on CI; release is far faster
    }

    @Test func extraNotesDuringALongChordAreCounted() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 2, onsetPitch: 60, isScored: false),
                  ScoringNote(id: 1, time: 1, duration: 2, onsetPitch: 64, isScored: false)]
        let played = [PlayedEvent(time: 1.0, midi: 60), PlayedEvent(time: 1.1, midi: 62, kind: .pitchChange), PlayedEvent(time: 2.0, midi: 70)]
        let r = Scorer().score(expected: ns, played: played, difficulty: .normal)
        #expect(r.extraEvents.map(\.time) == [2.0])
    }

    @Test func unpitchedAttackStopsAtNextEventAndReportsPitch() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.06, onsetPitch: 60), ScoringNote(id: 1, time: 1.06, duration: 0.06, onsetPitch: 64)]
        let track = stride(from: 1.0, to: 1.2, by: 0.005).map { PitchSample(time: $0, midi: $0 < 1.06 ? 60 : 64) }
        let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: nil), PlayedEvent(time: 1.06, midi: 64)],
                               pitchTrack: track, difficulty: .normal)
        #expect(r.notes[0].outcome == .perfect)
        #expect(r.notes[0].playedMidi == 60)
    }
}

struct OctaveToleranceTests {
    @Test func octaveErrorConfirmedByTrackIsRight() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.3, onsetPitch: 76)]
        let confirm = stride(from: 1.06, to: 1.3, by: 0.005).map { PitchSample(time: $0, midi: 76) }
        let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: 64), PlayedEvent(time: 1.15, midi: 76, kind: .pitchChange)],
                               pitchTrack: confirm, difficulty: .normal)
        #expect(r.notes[0].outcome == .perfect)
        #expect(r.summary.extraNotes == 0)
    }

    @Test func realOctaveMistakeIsWrong() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.3, onsetPitch: 76)]
        let track = stride(from: 1.0, to: 1.3, by: 0.005).map { PitchSample(time: $0, midi: 64) }
        let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: 64)], pitchTrack: track, difficulty: .normal)
        #expect(r.notes[0].outcome == .wrong)
    }

    @Test func pitchChangeToAnotherNoteIsStillExtra() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60)]
        let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: 60), PlayedEvent(time: 1.3, midi: 62, kind: .pitchChange)],
                               difficulty: .normal)
        #expect(r.summary.extraNotes == 1)
    }
}
