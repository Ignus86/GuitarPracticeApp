import Testing
@testable import Scoring

private func notes(_ times: [Double], pitch: Int = 64, spacing: Double = 0.25) -> [ScoringNote] {
    times.enumerated().map { ScoringNote(id: $0.offset, time: $0.element, duration: spacing, onsetPitch: pitch + $0.offset, barIndex: $0.offset / 4) }
}

private func hits(_ ns: [ScoringNote], shift: Double = 0) -> [PlayedEvent] {
    ns.map { PlayedEvent(time: $0.time + shift, midi: Double($0.onsetPitch)) }
}

private let scorer = Scorer()

struct OutcomeTests {
    @Test func perfectPerformance() {
        let ns = notes([0, 0.25, 0.5, 0.75])
        let r = scorer.score(expected: ns, played: hits(ns), difficulty: .normal)
        #expect(r.notes.allSatisfy { $0.outcome == .perfect })
        #expect(r.summary.percentage == 100)
        #expect(r.summary.extraNotes == 0)
        #expect(r.summary.meanOffsetMs == 0)
    }

    @Test(arguments: [
        (Difficulty.normal, 0.039, NoteOutcome.perfect), (.normal, 0.041, .late), (.normal, -0.07, .early),
        (.normal, 0.099, .late), (.normal, 0.101, .missed),
        (.hard, 0.023, .perfect), (.hard, 0.05, .late), (.hard, 0.065, .missed),
        (.easy, 0.059, .perfect), (.easy, -0.14, .early), (.easy, 0.16, .missed),
    ])
    func timingWindows(difficulty: Difficulty, offset: Double, expected: NoteOutcome) {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60)]
        let r = scorer.score(expected: ns, played: [PlayedEvent(time: 1 + offset, midi: 60)], difficulty: difficulty)
        #expect(r.notes[0].outcome == expected)
        if expected == .missed { #expect(r.summary.extraNotes == 1) }
    }

    @Test func wrongPitchInWindowIsWrongNotMissed() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60)]
        let r = scorer.score(expected: ns, played: [PlayedEvent(time: 1.02, midi: 62)], difficulty: .normal)
        #expect(r.notes[0].outcome == .wrong)
        #expect(r.notes[0].playedMidi == 62)
        #expect(r.summary.extraNotes == 0)
        #expect(r.summary.percentage == 0)
    }

    @Test func slightlyDetunedIsStillRight() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60)]
        for midi in [59.75, 60.2, 60.45] {
            #expect(scorer.score(expected: ns, played: [PlayedEvent(time: 1, midi: midi)], difficulty: .normal).notes[0].outcome == .perfect)
        }
        #expect(scorer.score(expected: ns, played: [PlayedEvent(time: 1, midi: 60.6)], difficulty: .normal).notes[0].outcome == .wrong)
    }

    @Test func unpitchedAttackIsWrong() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60)]
        #expect(scorer.score(expected: ns, played: [PlayedEvent(time: 1, midi: nil)], difficulty: .normal).notes[0].outcome == .wrong)
    }

    @Test func missedAndExtraDoNotInteract() {
        let ns = notes([0, 0.5, 1.0])
        var played = hits(ns)
        played.remove(at: 1)
        played.append(PlayedEvent(time: 1.3, midi: 70))
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        #expect(r.notes.map(\.outcome) == [.perfect, .missed, .perfect])
        #expect(r.summary.extraNotes == 1)
        #expect(abs(r.summary.percentage - 200.0 / 3) < 1e-9)
    }
}

struct MatchingTests {
    @Test func fastPassageWithOverlappingWindowsUsesOptimalMatching() {
        // 16ths at 60 ms spacing: windows (±100 ms) overlap. The player is 40 ms late on every note.
        let ns = (0..<8).map { ScoringNote(id: $0, time: Double($0) * 0.06, duration: 0.06, onsetPitch: 64 + $0 % 2) }
        let r = scorer.score(expected: ns, played: hits(ns, shift: 0.04), difficulty: .normal)
        #expect(r.notes.allSatisfy { $0.outcome.isHit })
        #expect(r.notes.allSatisfy { abs(($0.offsetMs ?? 0) - 40) < 1e-6 })
    }

    @Test func eachEventMatchesOneNoteOnly() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.1, onsetPitch: 60), ScoringNote(id: 1, time: 1.05, duration: 0.1, onsetPitch: 60)]
        let r = scorer.score(expected: ns, played: [PlayedEvent(time: 1.02, midi: 60)], difficulty: .normal)
        #expect(r.notes.filter { $0.outcome.isHit }.count == 1)
        #expect(r.notes.filter { $0.outcome == .missed }.count == 1)
    }

    @Test func greedyWouldFailButDynamicProgrammingSucceeds() {
        // A greedy "nearest event" choice gives note 0 the event meant for note 1.
        let ns = [ScoringNote(id: 0, time: 1.0, duration: 0.1, onsetPitch: 60), ScoringNote(id: 1, time: 1.1, duration: 0.1, onsetPitch: 62)]
        let played = [PlayedEvent(time: 0.92, midi: 60), PlayedEvent(time: 1.04, midi: 62)]
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        #expect(r.notes.map(\.outcome) == [.early, .early])
    }

    @Test func prefersRightPitchOverCloserTiming() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.3, onsetPitch: 60)]
        let played = [PlayedEvent(time: 1.0, midi: 61), PlayedEvent(time: 1.06, midi: 60)]
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        #expect(r.notes[0].outcome == .late)
        #expect(r.summary.extraNotes == 1)
    }
}

struct TechniqueTests {
    @Test func legatoMatchedByPitchChangeOrGlide() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.2, onsetPitch: 60),
                  ScoringNote(id: 1, time: 1.2, duration: 0.2, onsetPitch: 62, isLegato: true),
                  ScoringNote(id: 2, time: 1.4, duration: 0.2, onsetPitch: 64, isLegato: true)]
        let played = [PlayedEvent(time: 1, midi: 60), PlayedEvent(time: 1.21, midi: 62, kind: .pitchChange),
                      PlayedEvent(time: 1.43, midi: 64, kind: .glide)]
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        #expect(r.notes.allSatisfy { $0.outcome.isHit })
    }

    @Test func legatoFoundInPitchTrackWithoutEvent() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.2, onsetPitch: 60),
                  ScoringNote(id: 1, time: 1.2, duration: 0.2, onsetPitch: 62, isLegato: true)]
        let track = stride(from: 1.0, to: 1.4, by: 0.005).map { PitchSample(time: $0, midi: $0 < 1.215 ? 60 : 62.1) }
        let r = scorer.score(expected: ns, played: [PlayedEvent(time: 1, midi: 60)], pitchTrack: track, difficulty: .normal)
        #expect(r.notes[1].outcome.isHit)
        #expect(abs((r.notes[1].offsetMs ?? 0) - 15) < 6)
    }

    @Test func glidesAreNeverExtraNotesNorWrongNotes() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60)]
        let played = [PlayedEvent(time: 1, midi: 60), PlayedEvent(time: 1.05, midi: 61, kind: .glide), PlayedEvent(time: 1.3, midi: 59.6, kind: .glide)]
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        #expect(r.notes[0].outcome == .perfect)
        #expect(r.summary.extraNotes == 0)
    }

    @Test func bendMustReachTarget() {
        let bend = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 64, targetPitch: 66)]
        let attack = [PlayedEvent(time: 1, midi: 64)]
        let reached = stride(from: 1.0, to: 1.5, by: 0.005).map { PitchSample(time: $0, midi: min(66, 64 + ($0 - 1) * 10)) }
        let halfway = stride(from: 1.0, to: 1.5, by: 0.005).map { PitchSample(time: $0, midi: min(65, 64 + ($0 - 1) * 10)) }
        #expect(scorer.score(expected: bend, played: attack, pitchTrack: reached, difficulty: .normal).notes[0].outcome == .perfect)
        #expect(scorer.score(expected: bend, played: attack, pitchTrack: halfway, difficulty: .normal).notes[0].outcome == .wrong)
        let viaGlide = attack + [PlayedEvent(time: 1.2, midi: 66.1, kind: .glide)]
        #expect(scorer.score(expected: bend, played: viaGlide, difficulty: .normal).notes[0].outcome == .perfect)
    }

    @Test func notesShownButNotScoredAbsorbEvents() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.5, onsetPitch: 60),
                  ScoringNote(id: 1, time: 1.5, duration: 0.5, onsetPitch: 55, isScored: false),   // chord
                  ScoringNote(id: 2, time: 1.5, duration: 0.5, onsetPitch: 59, isScored: false)]
        let played = [PlayedEvent(time: 1, midi: 60), PlayedEvent(time: 1.51, midi: 59)]
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        #expect(r.notes.count == 1)
        #expect(r.summary.percentage == 100)
        #expect(r.summary.extraNotes == 0)
    }
}

struct SummaryTests {
    @Test func summaryCountsOffsetsAndBars() {
        let ns = notes([0, 0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75])   // bars 0 and 1
        var played = hits(ns)
        played[0].time += 0.02
        played[1].time -= 0.06
        played[5].midi = 99
        played.remove(at: 6)
        let r = scorer.score(expected: ns, played: played, difficulty: .normal)
        let s = r.summary
        #expect(s.counts[.perfect] == 5)
        #expect(s.counts[.early] == 1)
        #expect(s.counts[.wrong] == 1)
        #expect(s.counts[.missed] == 1)
        #expect(s.counts[.late] == nil)
        #expect(abs(s.percentage - 75) < 1e-9)
        #expect(abs((s.meanOffsetMs ?? 0) - (20 - 60) / 6.0) < 1e-6)
        #expect(abs((s.meanAbsoluteOffsetMs ?? 0) - 80 / 6.0) < 1e-6)
        #expect(s.barsWithMostErrors.map(\.barIndex) == [1])
        #expect(s.barsWithMostErrors.first?.errors == 2)
    }

    @Test func emptyInputs() {
        #expect(scorer.score(expected: [], played: [], difficulty: .normal).summary.percentage == 0)
        let r = scorer.score(expected: notes([0]), played: [], difficulty: .normal)
        #expect(r.notes[0].outcome == .missed)
        let extraOnly = scorer.score(expected: [], played: [PlayedEvent(time: 0, midi: 60)], difficulty: .normal)
        #expect(extraOnly.summary.extraNotes == 1)
    }

    @Test func liveScoringKeepsOpenWindowsPending() {
        let ns = notes([0, 0.5, 1.0])
        let played = [PlayedEvent(time: 0, midi: 64), PlayedEvent(time: 0.95, midi: 70)]
        let r = scorer.score(expected: ns, played: played, difficulty: .normal, judgedUntil: 1.02)
        #expect(r.notes.map(\.outcome) == [.perfect, .missed, .pending])
        #expect(r.summary.extraNotes == 0)                 // the 0.95 event may still be judged
        #expect(r.summary.percentage == 50)                // over judged notes only
    }

    @Test func nonFiniteInputIsIgnored() {
        let ns = notes([0, .nan])
        let r = scorer.score(expected: ns, played: [PlayedEvent(time: .infinity, midi: 64), PlayedEvent(time: 0, midi: 64)], difficulty: .normal)
        #expect(r.notes.count == 1 && r.notes[0].outcome == .perfect)
    }
}

struct UnpitchedAttackTests {
    @Test func pitchTrackGivesThePitchOfAnUnpitchedAttack() {
        let ns = [ScoringNote(id: 0, time: 1, duration: 0.3, onsetPitch: 60)]
        let track = stride(from: 1.0, to: 1.2, by: 0.005).map { PitchSample(time: $0, midi: 60.1) }
        let r = Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: nil)], pitchTrack: track, difficulty: .normal)
        #expect(r.notes[0].outcome == .perfect)
        let wrongTrack = track.map { PitchSample(time: $0.time, midi: 62) }
        #expect(Scorer().score(expected: ns, played: [PlayedEvent(time: 1, midi: nil)], pitchTrack: wrongTrack, difficulty: .normal).notes[0].outcome == .wrong)
    }
}
