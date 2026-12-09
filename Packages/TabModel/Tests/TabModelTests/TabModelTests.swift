import Foundation
import Testing
import TabModel

struct FractionTests {
    @Test func reducesAndNormalizesSign() {
        #expect(Fraction(2, 4) == Fraction(1, 2))
        #expect(Fraction(1, -2) == Fraction(-1, 2))
        #expect(Fraction(0, 5) == .zero)
    }

    @Test func arithmetic() {
        #expect(Fraction(1, 4) + Fraction(1, 8) == Fraction(3, 8))
        #expect(Fraction(1, 2) - Fraction(3, 4) == Fraction(-1, 4))
        #expect(Fraction(2, 3) * Fraction(3, 4) == Fraction(1, 2))
        #expect(Fraction(1, 2) / Fraction(1, 4) == Fraction(2))
        #expect(Fraction(1, 3) < Fraction(1, 2))
        #expect(Fraction(3, 8).doubleValue == 0.375)
    }

    @Test func tripletsSumExactly() {
        let eighthTriplet = Duration(.eighth, tuplet: .triplet).wholeNotes
        let sum = (0..<12).reduce(Fraction.zero) { acc, _ in acc + eighthTriplet }
        #expect(sum == Fraction(1))
    }
}

struct DurationTests {
    @Test(arguments: [
        (Duration(.quarter), Fraction(1, 4)),
        (Duration(.whole), Fraction(1)),
        (Duration(.quarter, dots: 1), Fraction(3, 8)),
        (Duration(.quarter, dots: 2), Fraction(7, 16)),
        (Duration(.eighth, tuplet: .triplet), Fraction(1, 12)),
        (Duration(.sixteenth, tuplet: Tuplet(notes: 5, inTimeOf: 4)), Fraction(1, 20)),
        (Duration(.oneTwentyEighth), Fraction(1, 128)),
    ])
    func wholeNoteLength(duration: Duration, expected: Fraction) {
        #expect(duration.wholeNotes == expected)
    }
}

struct TimeSignatureTests {
    @Test func barLength() {
        #expect(TimeSignature.fourFour.barLength == Fraction(1))
        #expect(TimeSignature(6, 8).barLength == Fraction(3, 4))
        #expect(TimeSignature(7, 16).barLength == Fraction(7, 16))
    }
}

struct TrackTests {
    @Test func midiPitchUsesTuningAndCapo() {
        let track = Track(capo: 2)
        #expect(track.midiPitch(string: 1, fret: 0) == 66)   // high E + capo 2
        #expect(track.midiPitch(string: 6, fret: 3) == 45)   // low E fret 3 + capo 2 = A2
        #expect(track.midiPitch(string: 0, fret: 0) == nil)
        #expect(track.midiPitch(string: 7, fret: 0) == nil)
    }

    @Test func dropDTuning() {
        let track = Track(tuning: [64, 59, 55, 50, 45, 38])
        #expect(track.midiPitch(string: 6, fret: 0) == 38)
        #expect(track.stringCount == 6)
    }

    @Test func hasNotesIgnoresRests() {
        let rests = Track(bars: [Bar(voices: [Voice(beats: [Beat(duration: Duration(.whole))])])])
        #expect(!rests.hasNotes)
        let notes = Track(bars: [Bar(voices: [Voice(beats: [Beat(duration: Duration(.whole), notes: [Note(string: 1, fret: 5)])])])])
        #expect(notes.hasNotes)
    }
}

struct SongTests {
    private func track(_ name: String, percussion: Bool = false, notes: Bool) -> Track {
        let beat = Beat(duration: Duration(.whole), notes: notes ? [Note(string: 1, fret: 0)] : [])
        return Track(name: name, isPercussion: percussion, bars: [Bar(voices: [Voice(beats: [beat])])])
    }

    @Test func defaultTrackSkipsDrumsAndEmptyTracks() {
        let song = Song(tracks: [track("Drums", percussion: true, notes: true), track("Empty", notes: false), track("Lead", notes: true)])
        #expect(song.defaultTrackIndex == 2)
    }

    @Test func defaultTrackFallsBackToFirstNonPercussion() {
        let song = Song(tracks: [track("Drums", percussion: true, notes: true), track("Empty", notes: false)])
        #expect(song.defaultTrackIndex == 1)
        #expect(Song().defaultTrackIndex == nil)
    }

    @Test func initialTempoDefaultsTo120() {
        #expect(Song().initialTempo == 120)
        #expect(Song(tempoChanges: [TempoChange(barIndex: 0, bpm: 96)]).initialTempo == 96)
    }

    @Test func codableRoundTrip() throws {
        var techniques = Techniques(bend: Bend(to: 200), slides: [.legato], isPalmMuted: true, vibrato: .wide, harmonic: .natural)
        techniques.isHammerPullOrigin = true
        let note = Note(string: 2, fret: 15, techniques: techniques)
        let song = Song(
            title: "Solo", artist: "Me",
            masterBars: [MasterBar(isRepeatStart: true, repeatCount: 2, alternateEndings: [1])],
            tempoChanges: [TempoChange(barIndex: 0, offset: Fraction(1, 2), bpm: 140)],
            tracks: [Track(name: "Gtr", bars: [Bar(voices: [Voice(beats: [Beat(duration: Duration(.eighth, dots: 1), notes: [note])])])])]
        )
        let data = try JSONEncoder().encode(song)
        #expect(try JSONDecoder().decode(Song.self, from: data) == song)
    }
}

struct BendTests {
    @Test func pointsAreSortedAndSummarized() {
        let bend = Bend(points: [.init(position: 1, cents: 0), .init(position: 0, cents: 0), .init(position: 0.5, cents: 200)])
        #expect(bend.points.map(\.position) == [0, 0.5, 1])
        #expect(bend.originCents == 0)
        #expect(bend.destinationCents == 0)
        #expect(bend.maxCents == 200)
    }
}
