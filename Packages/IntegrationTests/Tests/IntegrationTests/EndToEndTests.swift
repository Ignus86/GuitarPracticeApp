import Testing
import PitchDSP
import Scoring
import TabModel
import TabSynth
import Timeline

/// Alpha 1 criterion: on clean synthetic audio at least 98% of notes are classified correctly,
/// and ±20 cents of detuning never produces wrong notes.
struct EndToEndTests {
    private func describe(_ r: ScoreResult) -> String {
        r.notes.map { "\($0.noteID):\($0.outcome.rawValue)\($0.offsetMs.map { String(Int($0.rounded())) } ?? "")" }.joined(separator: " ")
            + " extras: \(r.extraEvents.map(\.time))"
    }

    @Test(arguments: [48_000.0, 44_100.0])
    func cleanPerformanceScoresEverything(sampleRate: Double) throws {
        let timeline = try Fixture.timeline()
        #expect(timeline.scoredNotes.count == 22)
        let r = Chain.run(timeline, sampleRate: sampleRate)
        let hits = r.notes.filter { $0.outcome.isHit }.count
        #expect(Double(hits) / Double(r.notes.count) >= 0.98, "\(describe(r))")
        #expect(r.summary.extraNotes == 0, "\(describe(r))")
        #expect((r.summary.meanAbsoluteOffsetMs ?? 999) < 10, "\(describe(r))")
    }

    @Test(arguments: [20.0, -20.0])
    func detuningIsNotAWrongNote(cents: Double) throws {
        let r = Chain.run(try Fixture.timeline(), errors: ErrorInjection(detuneCents: cents))
        #expect(r.summary.counts[.wrong] == nil, "\(describe(r))")
        #expect(r.summary.percentage >= 98, "\(describe(r))")
    }

    @Test func slowSpeedStillScores() throws {
        let r = Chain.run(try Fixture.timeline(speed: 0.5))
        #expect(r.summary.percentage >= 98, "\(describe(r))")
        #expect(r.summary.extraNotes == 0, "\(describe(r))")
    }

    @Test func noiseAndOverlappingNotes() throws {
        let r = Chain.run(try Fixture.timeline(), errors: ErrorInjection(overlapSeconds: 0.15, noiseLevel: 0.002))
        #expect(r.summary.percentage >= 95, "\(describe(r))")
        #expect(r.summary.extraNotes <= 1, "\(describe(r))")
    }
}

/// Every injected mistake must be recognised as such.
struct InjectedErrorTests {
    /// Scored picked notes of bar 1 and bar 4 (clear attacks), by index in `scoredNotes`.
    private func target(_ timeline: Timeline, _ index: Int) -> ExpectedNote { timeline.scoredNotes[index] }

    private func outcome(of note: ExpectedNote, in r: ScoreResult) -> NoteOutcome? {
        r.notes.first { $0.noteID == note.id }?.outcome
    }

    @Test(arguments: [
        (70.0, Difficulty.normal, NoteOutcome.late), (-70.0, .normal, .early), (20.0, .normal, .perfect),
        (40.0, .hard, .late), (8.0, .hard, .perfect), (-120.0, .easy, .early),
    ])
    func timingErrors(ms: Double, difficulty: Difficulty, expected: NoteOutcome) throws {
        let timeline = try Fixture.timeline()
        let note = target(timeline, 2)
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [note.id: .timing(ms: ms)]), difficulty: difficulty)
        #expect(outcome(of: note, in: r) == expected, "\(r.notes)")
        let offset = r.notes.first { $0.noteID == note.id }?.offsetMs ?? 0
        #expect(abs(offset - ms) < 8, "offset \(offset)")
        #expect(r.notes.filter { $0.noteID != note.id }.allSatisfy { $0.outcome.isHit })
    }

    @Test func tooLateIsMissedPlusExtra() throws {
        let timeline = try Fixture.timeline()
        let note = target(timeline, 20)      // last eighth of bar 4, room after it
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [note.id: .timing(ms: 160)]), difficulty: .normal)
        #expect(outcome(of: note, in: r) == .missed, "\(r.notes)")
    }

    @Test(arguments: [1, -1, 5])
    func wrongNote(semitones: Int) throws {
        let timeline = try Fixture.timeline()
        let note = target(timeline, 4)
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [note.id: .wrongPitch(semitones: semitones)]))
        #expect(outcome(of: note, in: r) == .wrong, "\(r.notes)")
        #expect(r.summary.counts[.wrong] == 1)
        #expect(r.summary.extraNotes == 0)
    }

    @Test func skippedNoteIsMissed() throws {
        let timeline = try Fixture.timeline()
        let note = target(timeline, 1)
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [note.id: .skipped]))
        #expect(outcome(of: note, in: r) == .missed, "\(r.notes)")
        #expect(r.summary.counts[.missed] == 1)
    }

    @Test func extraNoteIsCountedButDoesNotLowerTheScore() throws {
        let timeline = try Fixture.timeline()
        // An extra note in the bar-2 rest (after the bend).
        let restStart = timeline.bars[1].startTime + 0.75 * timeline.bars[1].duration + 0.05
        let extra = PerformedNote(time: restStart, duration: 0.1, pitch: 72, string: 6)
        let r = Chain.run(timeline, errors: ErrorInjection(extraNotes: [extra]))
        #expect(r.summary.extraNotes == 1, "\(r.extraEvents)")
        #expect(r.summary.percentage >= 98)
    }

    @Test func bendNotReachingTargetIsWrong() throws {
        let timeline = try Fixture.timeline()
        let bend = try #require(timeline.scoredNotes.first { $0.targetPitch != $0.pitch })
        // Wrong pitch on the bend: starts a semitone low and never reaches the target.
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [bend.id: .wrongPitch(semitones: -1)]))
        #expect(outcome(of: bend, in: r) == .wrong, "\(r.notes)")
    }

    @Test func barsWithMostErrorsPointToTheMistakes() throws {
        let timeline = try Fixture.timeline()
        let bar4 = timeline.scoredNotes.filter { $0.barIndex == 3 }
        let errors = ErrorInjection(noteErrors: [bar4[1].id: .skipped, bar4[2].id: .wrongPitch(semitones: 2)])
        let r = Chain.run(timeline, errors: errors)
        #expect(r.summary.barsWithMostErrors.first?.barIndex == 3, "\(r.notes)")
        #expect(r.summary.barsWithMostErrors.first?.errors == 2)
    }
}
