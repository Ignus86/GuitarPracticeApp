import Testing
import TabModel
@testable import Timeline

// MARK: - Helpers

func q(_ string: Int, _ fret: Int, _ t: Techniques = Techniques()) -> Beat {
    Beat(duration: Duration(.quarter), notes: [Note(string: string, fret: fret, techniques: t)])
}

func beat(_ value: NoteValue, _ notes: [Note] = [], dots: Int = 0) -> Beat {
    Beat(duration: Duration(value, dots: dots), notes: notes)
}

func song(_ bars: [[Beat]], masterBars: [MasterBar]? = nil, tempo: [TempoChange] = [TempoChange(barIndex: 0, bpm: 120)],
                  capo: Int = 0, voice2: [[Beat]]? = nil) -> Song {
    let trackBars = bars.enumerated().map { i, beats in
        var voices = [Voice(beats: beats)]
        if let voice2 { voices.append(Voice(beats: voice2[i])) }
        return Bar(voices: voices)
    }
    return Song(
        masterBars: masterBars ?? Array(repeating: MasterBar(), count: bars.count),
        tempoChanges: tempo,
        tracks: [Track(name: "Gtr", capo: capo, bars: trackBars)]
    )
}

let fourQuarters = [q(1, 0), q(1, 1), q(1, 2), q(1, 3)]

func build(_ s: Song, _ range: ClosedRange<Int>? = nil, speed: Double = 1) throws -> Timeline {
    try TimelineBuilder().build(song: s, trackIndex: 0, bars: range ?? 0...(s.masterBars.count - 1), speed: speed)
}

func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

// MARK: - Timing

struct TimingTests {
    @Test func quartersAt120() throws {
        let t = try build(song([fourQuarters]))
        #expect(t.notes.map(\.time) == [0, 0.5, 1.0, 1.5])
        #expect(t.notes.allSatisfy { close($0.duration, 0.5) })
        #expect(close(t.duration, 2))
        #expect(t.notes.map(\.pitch) == [64, 65, 66, 67])
        #expect(t.notes.map(\.id) == [0, 1, 2, 3])
    }

    @Test func speedScalesTime() throws {
        let t = try build(song([fourQuarters]), speed: 0.5)
        #expect(t.notes.map(\.time) == [0, 1, 2, 3])
        #expect(close(t.duration, 4))
        #expect(t.bars[0].tempo == 60)
    }

    @Test func tempoChangeInsideBar() throws {
        let s = song([fourQuarters, fourQuarters], tempo: [
            TempoChange(barIndex: 0, bpm: 120),
            TempoChange(barIndex: 0, offset: Fraction(1, 2), bpm: 60),
        ])
        let t = try build(s)
        // Bar 1: two quarters at 0.5 s, then two at 1 s. Bar 2 keeps 60 bpm.
        #expect(t.notes.prefix(5).map(\.time) == [0, 0.5, 1.0, 2.0, 3.0])
        #expect(close(t.bars[0].duration, 3))
        #expect(close(t.bars[1].duration, 4))
        #expect(t.bars[1].tempo == 60)
    }

    @Test func tempoBeforeRangeApplies() throws {
        let s = song([fourQuarters, fourQuarters], tempo: [TempoChange(barIndex: 0, bpm: 120), TempoChange(barIndex: 1, bpm: 60)])
        let t = try build(s, 1...1)
        #expect(t.notes.map(\.time) == [0, 1, 2, 3])
    }

    @Test func noTempoDefaultsTo120() throws {
        let t = try build(song([fourQuarters], tempo: []))
        #expect(t.notes[1].time == 0.5)
    }

    @Test func dottedAndTupletDurations() throws {
        let triplet = Beat(duration: Duration(.eighth, tuplet: .triplet), notes: [Note(string: 1, fret: 5)])
        let s = song([[beat(.quarter, [Note(string: 1, fret: 0)], dots: 1), beat(.eighth, [Note(string: 1, fret: 2)]),
                       triplet, triplet, triplet, beat(.quarter)]])
        let t = try build(s)
        let times = t.notes.map(\.time)
        #expect(close(times[0], 0) && close(times[1], 0.75) && close(times[2], 1.0))
        #expect(close(times[3], 1.0 + 1.0 / 6) && close(times[4], 1.0 + 2.0 / 6))
        #expect(close(t.notes[0].duration, 0.75))
    }

    @Test func compoundMeterClicks() throws {
        let s = song([[beat(.quarter, dots: 1), beat(.quarter, dots: 1)]], masterBars: [MasterBar(timeSignature: TimeSignature(6, 8))])
        let t = try build(s)
        #expect(t.clicks.count == 6)
        #expect(t.clicks.map(\.isDownbeat) == [true, false, false, false, false, false])
        #expect(close(t.clicks[1].time, 0.25))
        #expect(close(t.duration, 1.5))
    }

    @Test func clicksFollowBars() throws {
        let t = try build(song([fourQuarters, fourQuarters]))
        #expect(t.clicks.count == 8)
        #expect(t.clicks[4].isDownbeat && close(t.clicks[4].time, 2))
        #expect(t.clicks[4].playedBarIndex == 1)
    }
}

// MARK: - Swing

struct TripletFeelTests {
    @Test func eighthFeelDelaysOffbeatEighths() throws {
        let eighths = (0..<8).map { beat(.eighth, [Note(string: 1, fret: $0)]) }
        let s = song([eighths], masterBars: [MasterBar(tripletFeel: .eighth)])
        let t = try build(s)
        // Quarter = 0.5 s; off-beat eighth at 2/3 of the beat.
        #expect(close(t.notes[0].time, 0) && close(t.notes[1].time, 1.0 / 3) && close(t.notes[2].time, 0.5))
        #expect(close(t.notes[0].duration, 1.0 / 3) && close(t.notes[1].duration, 1.0 / 6))
        // Clicks are not swung.
        #expect(close(t.clicks[1].time, 0.5))
        #expect(close(t.duration, 2))
    }

    @Test func sixteenthFeel() throws {
        let sixteenths = (0..<16).map { beat(.sixteenth, [Note(string: 1, fret: $0)]) }
        let t = try build(song([sixteenths], masterBars: [MasterBar(tripletFeel: .sixteenth)]))
        #expect(close(t.notes[1].time, 0.25 * 2 / 3))
        #expect(close(t.notes[2].time, 0.25))
    }

    @Test func warpKeepsPairBoundaries() {
        for x in stride(from: 0, through: 16, by: 1).map({ Fraction($0, 16) }) {
            let w = Swing.warp(x, feel: .eighth)
            if x.denominator <= 4 { #expect(w == x) }
            #expect(w >= .zero && w <= Fraction(1))
        }
    }
}

// MARK: - Repeats

struct RepeatTests {
    private func order(_ bars: [MasterBar], _ range: ClosedRange<Int>? = nil) throws -> [Int] {
        try PlaybackOrder.expand(bars, range: range ?? 0...(bars.count - 1), limit: 1000)
    }

    @Test func simpleRepeat() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2), MasterBar()]
        #expect(try order(bars) == [0, 1, 0, 1, 2])
    }

    @Test func repeatWithoutStartGoesToBeginning() throws {
        let bars = [MasterBar(), MasterBar(repeatCount: 2), MasterBar()]
        #expect(try order(bars) == [0, 1, 0, 1, 2])
    }

    @Test func tripleRepeat() throws {
        let bars = [MasterBar(), MasterBar(isRepeatStart: true), MasterBar(repeatCount: 3)]
        #expect(try order(bars) == [0, 1, 2, 1, 2, 1, 2])
    }

    @Test func alternateEndings() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2, alternateEndings: [1]),
                    MasterBar(alternateEndings: [2]), MasterBar()]
        #expect(try order(bars) == [0, 1, 0, 2, 3])
    }

    @Test func threeEndings() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 3, alternateEndings: [1, 2]),
                    MasterBar(alternateEndings: [3])]
        #expect(try order(bars) == [0, 1, 0, 1, 0, 2])
    }

    @Test func consecutiveSections() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2), MasterBar(repeatCount: 2)]
        #expect(try order(bars) == [0, 1, 0, 1, 2, 2])
    }

    @Test func rangeLimitsExpansion() throws {
        let bars = [MasterBar(isRepeatStart: true), MasterBar(), MasterBar(repeatCount: 2), MasterBar()]
        #expect(try order(bars, 1...3) == [1, 2, 1, 2, 3])     // restarts at range start
        #expect(try order(bars, 0...1) == [0, 1])              // repeat end outside range
    }

    @Test func runawayRepeatsAreCapped() {
        let bars = [MasterBar(repeatCount: 99), MasterBar(repeatCount: 99)]
        #expect(throws: TimelineError.repeatsTooLong) { try PlaybackOrder.expand(bars, range: 0...1, limit: 50) }
    }

    @Test func notesFollowExpandedOrder() throws {
        let s = song([fourQuarters, [q(2, 5), beat(.half, dots: 1)]],
                     masterBars: [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2)])
        let t = try build(s)
        #expect(t.bars.map(\.barIndex) == [0, 1, 0, 1])
        #expect(t.notes.count == 10)
        #expect(t.notes[5].time == 4 && t.notes[5].barIndex == 0 && t.notes[5].playedBarIndex == 2)
        #expect(close(t.duration, 8))
    }
}

// MARK: - Notes

struct NoteTests {
    @Test func capoAndTuningGivePitch() throws {
        let t = try build(song([[q(6, 3), beat(.half, dots: 1)]], capo: 2))
        #expect(t.notes[0].pitch == 40 + 2 + 3)
        #expect(t.notes[0].string == 6 && t.notes[0].fret == 3)
    }

    @Test func tiesExtendNoteWithoutNewAttack() throws {
        let tie = Techniques(isTieDestination: true)
        let s = song([[q(1, 0), q(1, 5), q(1, 5, tie), q(1, 7)], [q(1, 7, tie), beat(.half, dots: 1)]])
        let t = try build(s)
        #expect(t.notes.map(\.fret) == [0, 5, 5, 7, 7])
        #expect(t.notes.map(\.isTieContinuation) == [false, false, true, false, true])
        #expect(t.notes[2].tiedFrom == 1 && t.notes[4].tiedFrom == 3)
        #expect(t.scoredNotes.map(\.fret) == [0, 5, 7])
        #expect(close(t.notes[1].duration, 1.0))
        #expect(close(t.notes[3].duration, 1.0))        // tied across the bar line
    }

    @Test func tieWithoutOriginIsANormalNote() throws {
        let t = try build(song([[q(1, 5, Techniques(isTieDestination: true)), beat(.half, dots: 1)]]))
        #expect(t.notes.count == 1)
    }

    @Test func skippedNotesAreKeptButNotScored() throws {
        let chord = Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 0), Note(string: 2, fret: 1)])
        let s = song([[chord, q(1, 3, Techniques(isDeadNote: true)), q(1, 3, Techniques(isGhost: true)),
                       q(1, 12, Techniques(harmonic: .natural))]])
        let t = try build(s)
        #expect(t.notes.map(\.skipReason) == [.chord, .chord, .deadNote, .ghostNote, .harmonic])
        #expect(t.scoredNotes.isEmpty)
    }

    @Test func simultaneousNotesInTwoVoicesAreChords() throws {
        let s = song([[q(1, 5), beat(.half, dots: 1)]], voice2: [[q(6, 0), beat(.half, dots: 1)]])
        let t = try build(s)
        #expect(t.notes.count == 2)
        #expect(t.notes.allSatisfy { $0.skipReason == .chord })
    }

    @Test func legatoAttacks() throws {
        let s = song([[
            q(1, 5, Techniques(isHammerPullOrigin: true)),
            q(1, 7, Techniques(isHammerPullDestination: true)),
            q(1, 7, Techniques(slides: [.legato])),
            q(1, 9),
        ], [
            q(1, 9, Techniques(slides: [.shift])), q(1, 12), beat(.half),
        ]])
        let t = try build(s)
        #expect(t.notes.map(\.attack) == [.picked, .legato, .picked, .legato, .picked, .picked])
    }

    @Test func bendTargetPitch() throws {
        let t = try build(song([[
            q(2, 15, Techniques(bend: Bend(to: 200))),
            q(2, 15, Techniques(bend: Bend(points: [.init(position: 0, cents: 0), .init(position: 0.5, cents: 100), .init(position: 1, cents: 0)]))),
            beat(.half),
        ]]))
        #expect(t.notes[0].pitch == 74 && t.notes[0].targetPitch == 76)
        #expect(t.notes[1].targetPitch == 75)
    }

    @Test func restsProduceNoNotes() throws {
        let t = try build(song([[beat(.whole)]]))
        #expect(t.notes.isEmpty)
        #expect(close(t.duration, 2))
    }
}

// MARK: - Validation

struct ValidationTests {
    @Test func rejectsBadInput() {
        let s = song([fourQuarters])
        #expect(throws: TimelineError.invalidTrack) { try TimelineBuilder().build(song: s, trackIndex: 1, bars: 0...0) }
        #expect(throws: TimelineError.invalidBarRange) { try TimelineBuilder().build(song: s, trackIndex: 0, bars: 0...1) }
        #expect(throws: TimelineError.invalidBarRange) { try TimelineBuilder().build(song: s, trackIndex: 0, bars: -1...0) }
        #expect(throws: TimelineError.invalidSpeed) { try TimelineBuilder().build(song: s, trackIndex: 0, bars: 0...0, speed: 0) }
        #expect(throws: TimelineError.invalidSpeed) { try TimelineBuilder().build(song: s, trackIndex: 0, bars: 0...0, speed: .nan) }
    }

    @Test func rejectsTrackWithMissingBars() {
        var s = song([fourQuarters, fourQuarters])
        s.tracks[0].bars.removeLast()
        #expect(throws: TimelineError.invalidBarRange) { try TimelineBuilder().build(song: s, trackIndex: 0, bars: 0...0) }
    }
}
