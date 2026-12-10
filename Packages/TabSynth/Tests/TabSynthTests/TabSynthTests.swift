import Foundation
import Testing
import TabModel
import Timeline
@testable import TabSynth

/// Independent, slow but simple frequency estimate (autocorrelation peak with parabolic interpolation).
func estimateFrequency(_ x: ArraySlice<Float>, sampleRate: Double, minHz: Double = 60, maxHz: Double = 1500) -> Double {
    let s = Array(x)
    let minLag = Int(sampleRate / maxHz), maxLag = min(Int(sampleRate / minHz), s.count / 2)
    func r(_ lag: Int) -> Double {
        var sum = 0.0
        for i in 0..<(s.count - lag) { sum += Double(s[i]) * Double(s[i + lag]) }
        return sum / Double(s.count - lag)
    }
    let values = (minLag...maxLag).map(r)
    let best = values.max() ?? 0
    // First lag whose correlation is close to the best (avoids octave-down errors).
    var index = values.firstIndex { $0 >= 0.9 * best } ?? 0
    while index + 1 < values.count, values[index + 1] > values[index] { index += 1 }
    var lag = Double(index + minLag)
    if index > 0, index + 1 < values.count {
        let (a, b, c) = (values[index - 1], values[index], values[index + 1])
        let denom = a - 2 * b + c
        if denom != 0 { lag += 0.5 * (a - c) / denom }
    }
    return sampleRate / lag
}

func rms(_ x: ArraySlice<Float>) -> Double {
    guard !x.isEmpty else { return 0 }
    return sqrt(x.reduce(0) { $0 + Double($1) * Double($1) } / Double(x.count))
}

func cents(_ f: Double, _ reference: Double) -> Double { 1200 * log2(f / reference) }

let sr = 48_000.0

func window(_ audio: [Float], from: Double, to: Double) -> ArraySlice<Float> {
    audio[Int(from * sr)..<min(audio.count, Int(to * sr))]
}

struct SynthPitchTests {
    let synth = TabSynth(sampleRate: sr)

    @Test(arguments: [40.0, 45, 57, 64, 69, 76, 88])
    func renderedPitchIsAccurate(midi: Double) {
        let audio = synth.render([PerformedNote(time: 0, duration: 1, pitch: midi)], duration: 1)
        let f = estimateFrequency(window(audio, from: 0.1, to: 0.3), sampleRate: sr)
        #expect(abs(cents(f, TabSynth.frequency(midi: midi))) < 5, "midi \(midi): \(f) Hz")
    }

    @Test func detuneShiftsPitch() {
        let audio = synth.render([PerformedNote(time: 0, duration: 1, pitch: 69.2)], duration: 1)
        let f = estimateFrequency(window(audio, from: 0.1, to: 0.3), sampleRate: sr)
        #expect(abs(cents(f, 440) - 20) < 4)
    }

    @Test func bendReachesTarget() {
        let note = PerformedNote(time: 0, duration: 1, pitch: 64, bend: Bend(points: [.init(position: 0, cents: 0), .init(position: 0.3, cents: 200), .init(position: 1, cents: 200)]))
        let audio = synth.render([note], duration: 1)
        let start = estimateFrequency(window(audio, from: 0.0, to: 0.06), sampleRate: sr)
        let end = estimateFrequency(window(audio, from: 0.6, to: 0.8), sampleRate: sr)
        #expect(abs(cents(start, TabSynth.frequency(midi: 64))) < 60)
        #expect(abs(cents(end, TabSynth.frequency(midi: 66))) < 8)
    }

    @Test func slideGlidesToNextPitch() {
        let note = PerformedNote(time: 0, duration: 0.5, pitch: 60, slideTo: 64)
        let audio = synth.render([note], duration: 0.5)
        let before = estimateFrequency(window(audio, from: 0.05, to: 0.25), sampleRate: sr)
        #expect(abs(cents(before, TabSynth.frequency(midi: 60))) < 8)
        #expect(synth.centsOffset(note, t: 0.5, length: 0.5) == 400)
    }

    @Test func vibratoModulatesPitch() {
        let note = PerformedNote(time: 0, duration: 1, pitch: 64, vibrato: .wide)
        let offsets = stride(from: 0.0, to: 0.4, by: 0.01).map { synth.centsOffset(note, t: $0, length: 1) }
        #expect((offsets.max() ?? 0) > 50 && (offsets.min() ?? 0) < -50)
    }
}

struct SynthEnvelopeTests {
    let synth = TabSynth(sampleRate: sr)

    @Test func outputLengthAndSilence() {
        #expect(synth.render([], duration: 0.5).count == 24_000)
        #expect(synth.render([], duration: 0.5).allSatisfy { $0 == 0 })
    }

    @Test func deterministicForSeed() {
        let notes = [PerformedNote(time: 0.1, duration: 0.3, pitch: 60)]
        #expect(synth.render(notes, duration: 0.5, noiseLevel: 0.01, seed: 7) == synth.render(notes, duration: 0.5, noiseLevel: 0.01, seed: 7))
        #expect(synth.render(notes, duration: 0.5, seed: 7) != synth.render(notes, duration: 0.5, seed: 8))
    }

    @Test func onsetStartsAtNoteTime() {
        let audio = synth.render([PerformedNote(time: 0.25, duration: 0.3, pitch: 60)], duration: 0.6)
        #expect(rms(window(audio, from: 0, to: 0.249)) == 0)
        #expect(rms(window(audio, from: 0.25, to: 0.3)) > 0.05)
    }

    @Test func noteIsDampedAfterDuration() {
        let audio = synth.render([PerformedNote(time: 0, duration: 0.3, pitch: 60)], duration: 1)
        #expect(rms(window(audio, from: 0.4, to: 1)) < 1e-6)
    }

    @Test func letRingKeepsSounding() {
        let audio = synth.render([PerformedNote(time: 0, duration: 0.3, pitch: 60, letRing: true)], duration: 1)
        #expect(rms(window(audio, from: 0.5, to: 0.7)) > 0.01)
    }

    @Test func nextNoteOnSameStringStopsPrevious() {
        let audio = synth.render([PerformedNote(time: 0, duration: 2, pitch: 60, string: 2),
                                  PerformedNote(time: 0.5, duration: 0.1, pitch: 72, string: 2)], duration: 1.5)
        #expect(rms(window(audio, from: 0.7, to: 1.5)) < 1e-6)
    }

    @Test func otherStringsKeepRinging() {
        let audio = synth.render([PerformedNote(time: 0, duration: 2, pitch: 60, string: 2),
                                  PerformedNote(time: 0.5, duration: 0.1, pitch: 72, string: 1)], duration: 1.5)
        #expect(rms(window(audio, from: 0.7, to: 1.0)) > 0.01)
    }

    @Test func palmMuteDecaysFaster() {
        let open = synth.render([PerformedNote(time: 0, duration: 1, pitch: 52)], duration: 1)
        let muted = synth.render([PerformedNote(time: 0, duration: 1, pitch: 52, isPalmMuted: true)], duration: 1)
        #expect(rms(window(muted, from: 0.4, to: 0.6)) < 0.1 * rms(window(open, from: 0.4, to: 0.6)))
    }

    @Test func legatoIsQuieterThanPicked() {
        let picked = synth.render([PerformedNote(time: 0, duration: 0.5, pitch: 64)], duration: 0.5)
        let legato = synth.render([PerformedNote(time: 0, duration: 0.5, pitch: 64, isLegato: true)], duration: 0.5)
        #expect(rms(window(legato, from: 0, to: 0.05)) < 0.6 * rms(window(picked, from: 0, to: 0.05)))
    }

    @Test func deadNoteIsShortNoise() {
        let audio = synth.render([PerformedNote(time: 0, duration: 0.5, pitch: 64, isDead: true)], duration: 0.5)
        #expect(rms(window(audio, from: 0, to: 0.03)) > 0.001)
        #expect(rms(window(audio, from: 0.05, to: 0.5)) == 0)
    }

    @Test func noiseLevelAddsNoise() {
        let audio = synth.render([], duration: 0.5, noiseLevel: 0.01)
        #expect(abs(rms(audio[...]) - 0.01 / sqrt(3)) < 0.001)
    }

    @Test func noClippingForChord() {
        let chord = (0..<6).map { PerformedNote(time: 0, duration: 1, pitch: Double(40 + 5 * $0), string: $0 + 1) }
        let audio = synth.render(chord, duration: 1)
        #expect(audio.allSatisfy { abs($0) <= 1 })
    }
}

struct PerformanceTests {
    private func timeline() throws -> Timeline {
        let tie = Techniques(isTieDestination: true)
        let beats = [
            Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 0)]),
            Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 2, techniques: Techniques(slides: [.legato]))]),
            Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 5, techniques: Techniques(isHammerPullOrigin: true))]),
            Beat(duration: Duration(.quarter), notes: [Note(string: 1, fret: 5, techniques: tie)]),
        ]
        let song = Song(masterBars: [MasterBar()], tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                        tracks: [Track(bars: [Bar(voices: [Voice(beats: beats)])])])
        return try TimelineBuilder().build(song: song, trackIndex: 0, bars: 0...0)
    }

    @Test func cleanPerformanceFollowsTimeline() throws {
        let notes = Performance.notes(for: try timeline())
        #expect(notes.map(\.time) == [0, 0.5, 1.0])           // tie continuation merged
        #expect(notes.map(\.pitch) == [64, 66, 69])
        #expect(notes[1].slideTo == 69)
        #expect(notes[2].isLegato)                            // reached by legato slide
        #expect(abs(notes[2].duration - 1.0) < 1e-9)           // includes the tied quarter
    }

    @Test func injectedErrors() throws {
        let t = try timeline()
        let ids = t.scoredNotes.map(\.id)
        let errors = ErrorInjection(
            noteErrors: [ids[0]: .timing(ms: 40), ids[1]: .wrongPitch(semitones: 1), ids[2]: .skipped],
            extraNotes: [PerformedNote(time: 1.7, duration: 0.2, pitch: 70)],
            detuneCents: -20, overlapSeconds: 0.15
        )
        let notes = Performance.notes(for: t, errors: errors)
        #expect(notes.count == 3)
        #expect(abs(notes[0].time - 0.04) < 1e-9)
        #expect(abs(notes[0].pitch - 63.8) < 1e-9)
        #expect(abs(notes[1].pitch - 66.8) < 1e-9)
        #expect(notes[2].time == 1.7 && notes[2].pitch == 70)
        #expect(notes[1].duration == 0.5 && notes[1].ringExtra == 0.15)   // written length kept, overlap rings on
    }

    @Test func earlyFirstNoteIsClampedAtZero() throws {
        let t = try timeline()
        let notes = Performance.notes(for: t, errors: ErrorInjection(noteErrors: [t.scoredNotes[0].id: .timing(ms: -80)]))
        #expect(notes[0].time == 0)
    }
}
