import Testing
import TabModel
@testable import Timeline

struct EndingEdgeCaseTests {
    private func order(_ bars: [MasterBar], _ range: ClosedRange<Int>? = nil) throws -> [Int] {
        try PlaybackOrder.expand(bars, range: range ?? 0...(bars.count - 1), limit: 1000)
    }

    @Test func sectionAfterEndingsStillRepeats() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]),
                    MasterBar(alternateEndings: [2]), MasterBar(), MasterBar(repeatCount: 2)]
        #expect(try order(bars) == [0, 1, 0, 2, 3, 4, 3, 4])
    }

    @Test func laterEndingsAfterFirstSection() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]), MasterBar(alternateEndings: [2]),
                    MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]), MasterBar(alternateEndings: [2])]
        #expect(try order(bars) == [0, 1, 0, 2, 3, 4, 3, 5])
    }

    @Test func rangeStartingInsideSecondEnding() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]),
                    MasterBar(alternateEndings: [2]), MasterBar()]
        #expect(try order(bars, 2...2) == [2])
        #expect(try order(bars, 2...3) == [2, 3])
    }

    @Test func rangeEndingOnFirstEndingStops() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]), MasterBar(alternateEndings: [2])]
        #expect(try order(bars, 0...1) == [0, 1])
    }

    @Test func endingNumbersRaiseRepeatCount() throws {
        // Ending 2 written with count 2, but a third ending exists.
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]),
                    MasterBar(repeatCount: 2, alternateEndings: [2]), MasterBar(alternateEndings: [3])]
        #expect(try order(bars) == [0, 1, 0, 2, 0, 3])
    }

    @Test func missingSecondEndingContinues() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]), MasterBar(), MasterBar(repeatCount: 2)]
        #expect(try order(bars) == [0, 1, 0, 2, 3, 2, 3])
    }
}

struct ChordAndTieFixTests {
    @Test func noteOverHeldTieIsNotAChord() throws {
        let held = Note(string: 3, fret: 7, techniques: Techniques(isTieDestination: true))
        let s = song([[q(3, 7), Beat(duration: Duration(.quarter), notes: [held, Note(string: 1, fret: 10)]), beat(.half)]])
        let t = try build(s)
        #expect(t.scoredNotes.map(\.fret) == [7, 10])
    }

    @Test func noteWithDeadStringIsNotAChord() throws {
        let beatWithDead = Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 8), Note(string: 2, fret: 0, techniques: Techniques(isDeadNote: true))])
        let t = try build(song([[beatWithDead, beat(.half, dots: 1)]]))
        #expect(t.scoredNotes.map(\.fret) == [8])
        #expect(t.notes.first { $0.string == 2 }?.skipReason == .deadNote)
    }

    @Test func tieAcrossRestIsNotLinked() throws {
        let t = try build(song([[q(1, 5), beat(.quarter), q(1, 5, Techniques(isTieDestination: true)), beat(.quarter)]]))
        #expect(t.scoredNotes.count == 2)
        #expect(!t.notes.contains { $0.isTieContinuation })
    }

    @Test func tieWithDifferentFretIsNewNote() throws {
        let t = try build(song([[q(1, 5), q(1, 7, Techniques(isTieDestination: true)), beat(.half)]]))
        #expect(t.scoredNotes.map(\.fret) == [5, 7])
    }

    @Test func legatoSlideAfterRestIsPicked() throws {
        let t = try build(song([[q(1, 5, Techniques(slides: [.legato])), beat(.quarter), q(1, 7), beat(.quarter)]]))
        #expect(t.notes.map(\.attack) == [.picked, .picked])
    }

    @Test func tieAcrossRepeatJump() throws {
        // Bar 1 ends with a note tied into bar 0 on the second pass.
        let s = song([[q(1, 3, Techniques(isTieDestination: true)), q(1, 5), beat(.half)], [beat(.half, dots: 1), q(1, 3)]],
                     masterBars: [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2)])
        let t = try build(s)
        let second = try #require(t.notes.first { $0.playedBarIndex == 2 && $0.fret == 3 })
        #expect(second.isTieContinuation)
        #expect(t.notes.first?.isTieContinuation == false)   // first pass: nothing to continue
    }

    @Test func chordSkipPropagatesToContinuation() throws {
        let chord = Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 0), Note(string: 2, fret: 1)])
        let held = Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 0, techniques: Techniques(isTieDestination: true))])
        let t = try build(song([[chord, held, beat(.half)]]))
        #expect(t.notes.filter(\.isTieContinuation).allSatisfy { $0.skipReason == .chord })
    }

    @Test func sortingPutsEarlierVoiceTwoFirst() throws {
        let s = song([[beat(.quarter), q(1, 5), beat(.half)]], voice2: [[q(6, 0), beat(.half, dots: 1)]])
        let t = try build(s)
        #expect(t.notes.map(\.string) == [6, 1])
        #expect(t.notes.map(\.voice) == [1, 0])
    }

    @Test func sourceLocationAndTechniquesAreKept() throws {
        let t = try build(song([[q(1, 5), q(2, 7, Techniques(isPalmMuted: true, vibrato: .wide)), beat(.half)]]))
        #expect(t.notes[1].beatIndex == 1 && t.notes[1].noteIndex == 0 && t.notes[1].voice == 0)
        #expect(t.notes[1].techniques.isPalmMuted && t.notes[1].techniques.vibrato == .wide)
    }
}

struct SwingAndBendFixTests {
    @Test func tupletsAreNotSwung() throws {
        let triplet = (0..<3).map { Beat(duration: Duration(.eighth, tuplet: .triplet), notes: [Note(string: 1, fret: $0)]) }
        let s = song([triplet + [beat(.quarter, dots: 1), beat(.eighth), beat(.quarter)]], masterBars: [MasterBar(tripletFeel: .eighth)])
        let t = try build(s)
        #expect(close(t.notes[1].time, 0.5 / 3) && close(t.notes[2].time, 1.0 / 3))
    }

    @Test func swingWithTempoChangeInsideBar() throws {
        let eighths = (0..<8).map { beat(.eighth, [Note(string: 1, fret: $0)]) }
        let s = song([eighths], masterBars: [MasterBar(tripletFeel: .eighth)],
                     tempo: [TempoChange(barIndex: 0, bpm: 120), TempoChange(barIndex: 0, offset: Fraction(1, 2), bpm: 60)])
        let t = try build(s)
        #expect(close(t.notes[5].time, 1.0 + 2.0 / 3))          // off-beat eighth in the 60 bpm half
        #expect(t.notes.map(\.time) == t.notes.map(\.time).sorted())
    }

    @Test func warpIsMonotonicAndExact() {
        var previous = -1.0
        for k in 0...64 {
            let w = Swing.warp(Fraction(k, 64), feel: .eighth).doubleValue
            #expect(w > previous)
            previous = w
        }
        #expect(Swing.warp(Fraction(1, 8), feel: .eighth) == Fraction(1, 6))
        #expect(Swing.warp(Fraction(3, 8), feel: .eighth) == Fraction(5, 12))
    }

    @Test func quarterToneBendKeepsFrettedTarget() throws {
        let t = try build(song([[q(2, 15, Techniques(bend: Bend(to: 50))), beat(.half, dots: 1)]]))
        #expect(t.notes[0].targetPitch == t.notes[0].pitch)
    }

    @Test func thresholdIsConfigurable() throws {
        let s = song([[q(2, 15, Techniques(bend: Bend(to: 50))), beat(.half, dots: 1)]])
        let t = try TimelineBuilder(config: TimelineConfig(minBendCentsForTarget: 40)).build(song: s, trackIndex: 0, bars: 0...0)
        #expect(t.notes[0].targetPitch == t.notes[0].pitch + 1)
    }

    @Test func preBendOnsetPitch() throws {
        let preBendRelease = Bend(points: [.init(position: 0, cents: 200), .init(position: 1, cents: 0)])
        let t = try build(song([[q(2, 15, Techniques(bend: preBendRelease)), beat(.half, dots: 1)]]))
        #expect(t.notes[0].onsetPitch == t.notes[0].pitch + 2)
        #expect(t.notes[0].targetPitch == t.notes[0].pitch + 2)
    }
}

struct BarShapeTests {
    @Test func overfullBarIsClipped() throws {
        let s = song([[beat(.whole, [Note(string: 1, fret: 0)]), q(1, 5)], fourQuarters])
        let t = try build(s)
        #expect(!t.notes.contains { $0.fret == 5 && $0.barIndex == 0 })
        #expect(close(t.notes[1].time, 2))
    }

    @Test func incompleteBarKeepsTimeSignatureLength() throws {
        let t = try build(song([[q(1, 0)], fourQuarters]))
        #expect(close(t.bars[1].startTime, 2))
        #expect(close(t.notes[1].time, 2))
    }

    @Test func timeOfWrittenPosition() throws {
        let t = try build(song([fourQuarters, fourQuarters], masterBars: [MasterBar(), MasterBar(tripletFeel: .eighth)]))
        #expect(t.time(playedBar: 1, position: Fraction(1, 8)).map { close($0, 2 + 1.0 / 3) } == true)
        #expect(t.time(playedBar: 5, position: .zero) == nil)
    }

    @Test func messyTempoMapIsCleaned() throws {
        let s = song([fourQuarters, fourQuarters], tempo: [
            TempoChange(barIndex: 1, bpm: 60), TempoChange(barIndex: 0, bpm: 0), TempoChange(barIndex: 0, bpm: 120),
            TempoChange(barIndex: 7, bpm: 30),
        ])
        let t = try build(s)
        #expect(close(t.bars[0].duration, 2) && close(t.bars[1].duration, 4))
    }
}
