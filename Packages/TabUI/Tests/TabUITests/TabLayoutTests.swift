import Testing
import Scoring
import TabModel
import Timeline
@testable import TabUI

private func timeline() throws -> Timeline {
    let beats = [
        Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 12, techniques: Techniques(bend: Bend(to: 200), vibrato: .wide))]),
        Beat(duration: Duration(.quarter), notes: [Note(string: 2, fret: 5, techniques: Techniques(isHammerPullOrigin: true))]),
        Beat(duration: Duration(.quarter), notes: [Note(string: 2, fret: 5, techniques: Techniques(isTieDestination: true))]),
        Beat(duration: Duration(.quarter), notes: [Note(string: 6, fret: 0, techniques: Techniques(isDeadNote: true))]),
    ]
    let song = Song(masterBars: [MasterBar(), MasterBar()], tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                    tracks: [Track(bars: [Bar(voices: [Voice(beats: beats)]), Bar(voices: [Voice(beats: [Beat(duration: Duration(.whole), notes: [Note(string: 3, fret: 7, techniques: Techniques(harmonic: .natural))])])])])])
    return try TimelineBuilder().build(song: song, trackIndex: 0, bars: 0...1)
}

struct TabLayoutTests {
    @Test func notesHaveRowsLabelsAndTimes() throws {
        let layout = TabLayout(timeline: try timeline(), stringCount: 6)
        #expect(layout.notes.map(\.row) == [0, 1, 1, 5, 2])
        #expect(layout.notes.map(\.label) == ["12b~", "5h", "(5)", "x", "<7>"])
        #expect(layout.notes.map(\.time) == [0, 0.5, 1.0, 1.5, 2.0])
        #expect(layout.bars.map(\.number) == [1, 2])
        #expect(layout.beats.count == 8)
        #expect(layout.duration == 4)
    }

    @Test func outcomesColourNotesAndTieContinuationsFollowTheirOrigin() throws {
        let t = try timeline()
        let ids = t.scoredNotes.map(\.id)
        let layout = TabLayout(timeline: t, stringCount: 6, outcomes: [ids[0]: .perfect, ids[1]: .late])
        #expect(layout.notes[0].state == .hit)
        #expect(layout.notes[1].state == .late)
        #expect(layout.notes[2].state == .late && layout.notes[2].isTied)       // continuation of the late note
        #expect(layout.notes[3].state == .skipped)                              // dead note
        #expect(layout.notes[4].state == .skipped)                              // harmonic
    }

    @Test func stateMapping() {
        #expect(NoteState(.perfect) == .hit)
        #expect(NoteState(.early) == .early && NoteState(.late) == .late)
        #expect(NoteState(.wrong) == .wrong && NoteState(.missed) == .missed)
        #expect(NoteState(.pending) == .upcoming && NoteState(nil) == .upcoming)
    }

    @Test func visibleWindow() throws {
        let layout = TabLayout(timeline: try timeline(), stringCount: 6)
        // Labels more than `margin` (0.5 s) left of the window are dropped.
        #expect(layout.notes(from: 0.9, to: 1.6).map(\.time) == [0.5, 1.0, 1.5])
        #expect(layout.notes(from: 2.6, to: 3.0).isEmpty)
        #expect(layout.notes(from: 2.4, to: 3.0).map(\.time) == [2.0])
        #expect(layout.notes(from: 10, to: 12).isEmpty)
    }
}

struct SongTextTests {
    @Test func tuningReadsLowToHigh() {
        #expect(SongText.tuning(Track()) == "E A D G B E")
        #expect(SongText.tuning(Track(tuning: [64, 59, 55, 50, 45, 38])) == "D A D G B E")
        #expect(SongText.tuning(Track(tuning: [63, 58, 54, 49, 44, 39])) == "D# G# C# F# A# D#")
    }

    @Test func tempoText() {
        #expect(SongText.tempo(120) == "120")
        #expect(SongText.tempo(92.54) == "92.5")
        #expect(SongText.tempo(99.98) == "100")
    }
}
