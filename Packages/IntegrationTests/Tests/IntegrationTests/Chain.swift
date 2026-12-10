import PitchDSP
import Scoring
import TabModel
import TabSynth
import Timeline

/// A 4-bar solo at 100 bpm exercising what Alpha 1 must handle:
/// bar 1: eighths across strings · bar 2: sixteenths with a hammer-on, legato slide, full-step bend, rest ·
/// bar 3: chord and dead note (not scored), a note, a half note tied into bar 4 · bar 4: eighths and a quarter.
enum Fixture {
    static func song() -> Song {
        func n(_ s: Int, _ f: Int, _ t: Techniques = Techniques()) -> Note { Note(string: s, fret: f, techniques: t) }
        func b(_ v: NoteValue, _ notes: [Note] = []) -> Beat { Beat(duration: Duration(v), notes: notes) }
        let tie = Techniques(isTieDestination: true)

        let bar1 = [(1, 5), (1, 8), (2, 5), (2, 8), (3, 5), (3, 7), (2, 8), (1, 5)].map { b(.eighth, [n($0.0, $0.1)]) }
        let bar2 = [
            b(.sixteenth, [n(3, 7, Techniques(isHammerPullOrigin: true))]),
            b(.sixteenth, [n(3, 9, Techniques(isHammerPullDestination: true))]),
            b(.sixteenth, [n(2, 7)]),
            b(.sixteenth, [n(2, 8)]),
            b(.eighth, [n(2, 10, Techniques(slides: [.legato]))]),
            b(.eighth, [n(2, 12)]),
            b(.quarter, [n(2, 10, Techniques(bend: Bend(points: [.init(position: 0, cents: 0), .init(position: 0.4, cents: 200), .init(position: 1, cents: 200)])))]),
            b(.quarter),
        ]
        let bar3 = [
            b(.quarter, [n(3, 7), n(2, 8)]),
            b(.eighth, [n(2, 8, Techniques(isDeadNote: true))]),
            b(.eighth, [n(1, 12)]),
            b(.half, [n(1, 15)]),
        ]
        let bar4 = [
            b(.quarter, [n(1, 15, tie)]),
            b(.eighth, [n(1, 12)]), b(.eighth, [n(1, 15)]), b(.eighth, [n(2, 13)]), b(.eighth, [n(2, 15)]),
            b(.quarter, [n(1, 12)]),
        ]
        let bars = [bar1, bar2, bar3, bar4].map { Bar(voices: [Voice(beats: $0)]) }
        return Song(title: "E2E", masterBars: Array(repeating: MasterBar(), count: 4),
                    tempoChanges: [TempoChange(barIndex: 0, bpm: 100)], tracks: [Track(name: "Lead", bars: bars)])
    }

    static func timeline(speed: Double = 1) throws -> Timeline {
        try TimelineBuilder().build(song: song(), trackIndex: 0, bars: 0...3, speed: speed)
    }
}

/// The adapters PracticeCore will provide, plus the whole chain in one call.
enum Chain {
    static let leadIn = 0.5

    static func scoringNotes(_ timeline: Timeline) -> [ScoringNote] {
        timeline.notes.map {
            ScoringNote(id: $0.id, time: $0.time, duration: $0.duration, onsetPitch: $0.onsetPitch, targetPitch: $0.targetPitch,
                        isLegato: $0.attack == .legato, isScored: $0.isScored, barIndex: $0.barIndex)
        }
    }

    static func events(_ transcription: Transcription, offset: Double) -> ([PlayedEvent], [PitchSample]) {
        let events = transcription.notes.map { note -> PlayedEvent in
            let kind: PlayedEvent.Kind = switch note.kind {
            case .attack: .attack
            case .pitchChange: .pitchChange
            case .glide: .glide
            }
            return PlayedEvent(time: note.time - offset, midi: note.midi, kind: kind)
        }
        let samples = transcription.frames.compactMap { f in f.midi.map { PitchSample(time: f.time - offset, midi: $0) } }
        return (events, samples)
    }

    static func run(_ timeline: Timeline, errors: ErrorInjection = .none, difficulty: Difficulty = .normal,
                    sampleRate: Double = 48_000) -> ScoreResult {
        let audio = TabSynth(sampleRate: sampleRate).render(timeline: timeline, errors: errors, leadIn: leadIn)
        let transcription = NoteTranscriber.transcribe(audio, sampleRate: sampleRate)
        let (events, samples) = events(transcription, offset: leadIn)
        return Scorer().score(expected: scoringNotes(timeline), played: events, pitchTrack: samples, difficulty: difficulty)
    }
}
