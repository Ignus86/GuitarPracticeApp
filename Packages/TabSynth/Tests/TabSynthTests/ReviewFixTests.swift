import Foundation
import Testing
import TabModel
import Timeline
@testable import TabSynth

struct LetRingFixTests {
    let synth = TabSynth(sampleRate: sr)

    @Test func letRingBendFollowsWrittenDuration() {
        let note = PerformedNote(time: 0, duration: 0.4, pitch: 64, bend: Bend(points: [.init(position: 0, cents: 0), .init(position: 1, cents: 200)]), letRing: true)
        let audio = synth.render([note], duration: 1.2)
        // Bend complete at 0.4 s, not stretched over the ring time.
        let f = estimateFrequency(window(audio, from: 0.5, to: 0.7), sampleRate: sr)
        #expect(abs(cents(f, TabSynth.frequency(midi: 66))) < 10)
    }

    @Test func letRingNoteIsStoppedBySameString() {
        let audio = synth.render([PerformedNote(time: 0, duration: 0.2, pitch: 60, letRing: true, string: 3),
                                  PerformedNote(time: 0.5, duration: 0.1, pitch: 67, string: 3)], duration: 1.2)
        #expect(rms(window(audio, from: 0.7, to: 1.2)) < 1e-6)
    }

    @Test func highNotesRingAlmostAsLongAsLowOnes() {
        func decayRatio(_ midi: Double) -> Double {
            let a = synth.render([PerformedNote(time: 0, duration: 2, pitch: midi)], duration: 2)
            return rms(window(a, from: 1.0, to: 1.2)) / rms(window(a, from: 0.1, to: 0.3))
        }
        // The 24th fret of the high E still rings after 1 s (a real one decays faster than a low string, but
        // without compensation the synth's high notes died within ~0.3 s).
        let low = decayRatio(45), high = decayRatio(88)
        #expect(high > low / 8 && high < low * 3, "low \(low) high \(high)")
        #expect(high > 0.01, "low \(low) high \(high)")
    }

    @Test func configControlsVibrato() {
        let synth = TabSynth(sampleRate: sr, config: TabSynthConfig(wideVibratoCents: 100, vibratoRate: 4))
        let note = PerformedNote(time: 0, duration: 1, pitch: 64, vibrato: .wide)
        #expect(abs(synth.centsOffset(note, t: 1.0 / 16, length: 1) - 100) < 1e-6)
    }
}

struct ErrorInjectionFixTests {
    private func timeline() throws -> Timeline {
        let beats = [
            Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 0, techniques: Techniques(slides: [.shift]))]),
            Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 2)]),
            Beat(duration: Duration(.quarter), notes: [Note(string: 2, fret: 3)]),
            Beat(duration: Duration(.quarter)),
        ]
        let song = Song(masterBars: [MasterBar()], tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                        tracks: [Track(bars: [Bar(voices: [Voice(beats: beats)])])])
        return try TimelineBuilder().build(song: song, trackIndex: 0, bars: 0...0)
    }

    @Test func combinedErrors() throws {
        let t = try timeline()
        let id = t.scoredNotes[2].id
        let notes = Performance.notes(for: t, errors: ErrorInjection(noteErrors: [id: .combined([.timing(ms: 30), .wrongPitch(semitones: -1)])]))
        #expect(abs(notes[2].time - 1.03) < 1e-9)
        #expect(notes[2].pitch == 61)
    }

    @Test func perStringDetune() throws {
        let notes = Performance.notes(for: try timeline(), errors: ErrorInjection(detuneCents: 10, stringDetuneCents: [2: -30]))
        #expect(abs(notes[0].pitch - 64.1) < 1e-9)
        #expect(abs(notes[2].pitch - 61.8) < 1e-9)
    }

    @Test func slideFollowsPlayedDestination() throws {
        let t = try timeline()
        let notes = Performance.notes(for: t, errors: ErrorInjection(noteErrors: [t.scoredNotes[1].id: .wrongPitch(semitones: 2)]))
        #expect(notes[0].slideTo == 68)
    }

    @Test func leadInShiftsEverythingIncludingEarlyMistakes() throws {
        let t = try timeline()
        let notes = Performance.notes(for: t, errors: ErrorInjection(noteErrors: [t.scoredNotes[0].id: .timing(ms: -40)],
                                                                      extraNotes: [PerformedNote(time: 1.6, duration: 0.1, pitch: 70)]),
                                      leadIn: 0.5)
        #expect(abs(notes[0].time - 0.46) < 1e-9)
        #expect(abs(notes.last!.time - 2.1) < 1e-9)
    }

    @Test func renderTimelineHelperAddsLeadInTailAndNoise() throws {
        let t = try timeline()
        let synth = TabSynth(sampleRate: sr)
        let audio = synth.render(timeline: t, errors: ErrorInjection(noiseLevel: 0.01), leadIn: 0.5, tail: 0.25)
        #expect(audio.count == Int((0.5 + t.duration + 0.25) * sr))
        #expect(rms(window(audio, from: 0.1, to: 0.4)) > 0.004)     // noise during lead-in
        #expect(rms(window(audio, from: 0.5, to: 0.55)) > 0.05)     // first note at the lead-in
    }
}
