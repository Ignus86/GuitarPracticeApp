import Testing
import Scoring
import TabSynth
import Timeline

/// Alpha 1: "the score classifies at least 98% of notes correctly" — measured against the outcome each
/// injected mistake should produce, with many mistakes in the same take.
struct ClassificationTests {
    @Test func manyMistakesAreAllClassified() throws {
        let timeline = try Fixture.timeline()
        let notes = timeline.scoredNotes
        // Picked notes only for timing/pitch mistakes (bar 1 and bar 4), plus a skipped hammer-on.
        let hammerDestination = try #require(notes.first { $0.attack == .legato && $0.techniques.isHammerPullDestination })
        let plan: [Int: (ErrorInjection.NoteError, NoteOutcome)] = [
            notes[1].id: (.timing(ms: 70), .late),
            notes[3].id: (.timing(ms: -70), .early),
            notes[5].id: (.wrongPitch(semitones: 2), .wrong),
            notes[6].id: (.skipped, .missed),
            notes[18].id: (.combined([.timing(ms: 60), .wrongPitch(semitones: -3)]), .wrong),
            notes[21].id: (.timing(ms: 20), .perfect),
            hammerDestination.id: (.skipped, .missed),
        ]
        let extra = PerformedNote(time: timeline.bars[1].startTime + 0.8 * timeline.bars[1].duration, duration: 0.1, pitch: 72, string: 6)
        let errors = ErrorInjection(noteErrors: plan.mapValues(\.0), extraNotes: [extra])
        let r = Chain.run(timeline, errors: errors)

        var correct = 0
        var wrongOnes: [String] = []
        for result in r.notes {
            let expected = plan[result.noteID]?.1
            let ok = expected.map { $0 == result.outcome } ?? result.outcome.isHit
            if ok { correct += 1 } else { wrongOnes.append("\(result.noteID): \(result.outcome) expected \(String(describing: expected))") }
        }
        #expect(Double(correct) / Double(r.notes.count) >= 0.98, "\(wrongOnes)")
        #expect(r.summary.extraNotes == 1, "\(r.extraEvents)")
    }

    @Test func tooLateIsMissedPlusOneExtra() throws {
        let timeline = try Fixture.timeline()
        let note = timeline.scoredNotes[20]
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [note.id: .timing(ms: 160)]))
        #expect(r.notes.first { $0.noteID == note.id }?.outcome == .missed)
        #expect(r.summary.extraNotes == 1)
        #expect(r.notes.filter { $0.noteID != note.id }.allSatisfy { $0.outcome.isHit })
    }

    @Test func wrongNoteLeavesTheOthersHit() throws {
        let timeline = try Fixture.timeline()
        let note = timeline.scoredNotes[4]
        let r = Chain.run(timeline, errors: ErrorInjection(noteErrors: [note.id: .wrongPitch(semitones: 1)]))
        #expect(r.notes.filter { $0.noteID != note.id }.allSatisfy { $0.outcome.isHit })
    }

    @Test func louderNoiseStillScores() throws {
        let r = Chain.run(try Fixture.timeline(), errors: ErrorInjection(noiseLevel: 0.006))   // ≈ -45 dBFS
        #expect(r.summary.percentage >= 95)
        #expect(r.summary.extraNotes <= 1)
    }
}
