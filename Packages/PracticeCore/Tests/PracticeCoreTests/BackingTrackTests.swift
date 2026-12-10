import Testing
import TabModel
import Timeline
@testable import PracticeCore

/// Four 4/4 bars at 120 bpm (2 s each); bars 2-3 (1-based) repeated once: played 1 2 3 2 3 4.
private func repeatedSong() -> Song {
    let bar = Bar(voices: [Voice(beats: [Beat(duration: Duration(.whole), notes: [Note(string: 1, fret: 5)])])])
    return Song(title: "R",
                masterBars: [MasterBar(), MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2), MasterBar()],
                tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                tracks: [Track(name: "Gtr", bars: [bar, bar, bar, bar])])
}

struct BackingTrackTests {
    @Test func tabTimeOfABarFollowsRepeatsAndTakesTheFirstTime() throws {
        let song = repeatedSong()
        #expect(BackingAlignment.tabTime(ofBar: 0, in: song, trackIndex: 0) == 0)
        #expect(BackingAlignment.tabTime(ofBar: 1, in: song, trackIndex: 0) == 2)
        #expect(BackingAlignment.tabTime(ofBar: 3, in: song, trackIndex: 0) == 10)   // after 1 2 3 2 3
        #expect(BackingAlignment.tabTime(ofBar: 9, in: song, trackIndex: 0) == nil)
    }

    @Test func segmentAtFullSpeedStartsOneCountInBeforeThePhrase() throws {
        let song = repeatedSong()
        let timeline = try TimelineBuilder().build(song: song, trackIndex: 0, bars: 3...3, speed: 1)
        let track = BackingTrack(fileName: "a.mp3", offset: 1.5, rate: 1)
        let segment = try #require(BackingAlignment.segment(for: track, song: song, trackIndex: 0, timeline: timeline, countInDuration: 2))
        #expect(segment.stretch == 1)
        #expect(abs(segment.audioStart - (1.5 + 10 - 2)) < 1e-9)
        #expect(segment.leadDuration == 2)
        #expect(segment.passDuration == 2)
        #expect(segment.pieces == [BackingPiece(audioStart: 11.5, outputDuration: 2)])
    }

    @Test func slowerPracticeAndSlowerRecordingCombine() throws {
        let song = repeatedSong()
        let timeline = try TimelineBuilder().build(song: song, trackIndex: 0, bars: 0...0, speed: 0.5)
        let track = BackingTrack(fileName: "a.mp3", offset: 0.2, rate: 1.1)
        let segment = try #require(BackingAlignment.segment(for: track, song: song, trackIndex: 0, timeline: timeline, countInDuration: 4))
        #expect(abs(segment.stretch - 0.55) < 1e-9)
        // The count-in lead covers 4 output seconds = 2.2 audio seconds before bar 1 (silence, before the file).
        #expect(abs(segment.audioStart - (0.2 - 2.2)) < 1e-9)
        #expect(abs(segment.passDuration - 4) < 1e-9)                     // one 2 s bar at half speed
        #expect(segment.pieces.count == 1 && abs(segment.pieces[0].audioStart - 0.2) < 1e-9)
    }

    @Test func phraseRepeatingFromItsStartUsesTheRightBarsOfTheRecording() throws {
        // Song: 1 [2 3]x2 4 → recording plays bars 0 1 2 1 2 3 (0-based). The phrase 2...3 starts after the
        // repeat start, so the phrase alone plays 2 2 3: the second 2 is heard at 8 s, then 3 follows at 10 s.
        let song = repeatedSong()
        let timeline = try TimelineBuilder().build(song: song, trackIndex: 0, bars: 2...3, speed: 1)
        #expect(timeline.bars.map { $0.barIndex } == [2, 2, 3])
        let track = BackingTrack(fileName: "a.mp3", offset: 1, rate: 1)
        let segment = try #require(BackingAlignment.segment(for: track, song: song, trackIndex: 0, timeline: timeline, countInDuration: 2))
        #expect(segment.pieces == [BackingPiece(audioStart: 5, outputDuration: 2), BackingPiece(audioStart: 9, outputDuration: 4)])
        #expect(segment.audioStart == 3)
        #expect(segment.passDuration == 6)
    }

    @Test func everyStartIsTriedAndTheFewestJumpsWin() throws {
        // Song: [0 1]x2 2 3 → recording plays 0 1 0 1 2 3. Phrase 1...2 alone plays 1 1 2 (the repeat restarts
        // at the phrase start). Best match: bar 1 at 2 s, then bar 1 at 6 s followed by bar 2 at 8 s.
        let bar = Bar(voices: [Voice(beats: [Beat(duration: Duration(.whole), notes: [Note(string: 1, fret: 5)])])])
        let song = Song(title: "R", masterBars: [MasterBar(isRepeatStart: true), MasterBar(repeatCount: 2), MasterBar(), MasterBar()],
                        tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                        tracks: [Track(name: "Gtr", bars: [bar, bar, bar, bar])])
        let timeline = try TimelineBuilder().build(song: song, trackIndex: 0, bars: 1...2, speed: 1)
        #expect(timeline.bars.map { $0.barIndex } == [1, 1, 2])
        let segment = try #require(BackingAlignment.segment(for: BackingTrack(fileName: "a"), song: song, trackIndex: 0,
                                                            timeline: timeline, countInDuration: 0))
        #expect(segment.pieces == [BackingPiece(audioStart: 2, outputDuration: 2), BackingPiece(audioStart: 6, outputDuration: 4)])
    }

    @Test func twoPointAlignmentGivesTheRate() {
        // Bar 1 at 1 s; a bar 60 tab-seconds later heard at 62.2 s: the recording is 2% slower.
        let rate = BackingTrack.rate(offset: 1, barTabTime: 60, barAudioTime: 62.2)
        #expect(abs((rate ?? 0) - 1.02) < 1e-9)
        #expect(BackingTrack.rate(offset: 1, barTabTime: 0.5, barAudioTime: 2) == nil)   // points too close
        #expect(BackingTrack.rate(offset: 1, barTabTime: 10, barAudioTime: 30) == nil)   // rate 2.9: wrong bar
    }

    @Test func audioTimeMapsTabTime() {
        let track = BackingTrack(fileName: "a", offset: -0.5, rate: 0.9)
        #expect(abs(track.audioTime(atTabTime: 10) - 8.5) < 1e-9)
    }
}
