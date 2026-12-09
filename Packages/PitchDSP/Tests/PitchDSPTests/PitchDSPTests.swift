import Foundation
import Testing
@testable import PitchDSP

let sr = 48_000.0

func frequency(midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

/// Deterministic pseudo-random numbers for test signals.
struct TestRandom {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53) * 2 - 1
    }
}

/// Plucked-like tone: harmonics with 1/n amplitudes, exponential decay, optional pitch curve (in semitones over time).
func pluck(midi: Double, at start: Double, length: Double, amplitude: Double = 0.5, into x: inout [Float],
           weakFundamental: Bool = false, pitchOffset: (Double) -> Double = { _ in 0 }) {
    let s0 = Int(start * sr), n = Int(length * sr)
    var phases = [Double](repeating: 0, count: 8)
    for i in 0..<n where s0 + i < x.count {
        let t = Double(i) / sr
        let f = frequency(midi: midi + pitchOffset(t))
        var v = 0.0
        for h in 1...8 {
            phases[h - 1] += 2 * Double.pi * f * Double(h) / sr
            let a = (h == 1 && weakFundamental ? 0.15 : 1) / Double(h)
            v += a * sin(phases[h - 1])
        }
        let attack = min(1, t / 0.002)
        let release = min(1, Double(n - i) / (0.01 * sr))      // 10 ms damping at the end, like a real string
        x[s0 + i] += Float(amplitude * attack * release * exp(-t * 2.5) * v / 2)
    }
}

func cents(_ midiA: Double, _ midiB: Double) -> Double { (midiA - midiB) * 100 }

struct FFTTests {
    @Test(arguments: [8, 64, 1024])
    func matchesNaiveDFT(size: Int) {
        var rng = TestRandom(state: UInt64(size))
        let input = (0..<size).map { _ in Float(rng.next()) }
        var re = input, im = [Float](repeating: 0, count: size)
        RadixTwoFFT(size: size).transform(real: &re, imag: &im, inverse: false)
        for k in [0, 1, size / 3, size / 2, size - 1] {
            var dr = 0.0, di = 0.0
            for n in 0..<size {
                let a = -2 * Double.pi * Double(k * n) / Double(size)
                dr += Double(input[n]) * cos(a)
                di += Double(input[n]) * sin(a)
            }
            #expect(abs(Double(re[k]) - dr) < 1e-3 * Double(size))
            #expect(abs(Double(im[k]) - di) < 1e-3 * Double(size))
        }
    }

    @Test func inverseRoundTrip() {
        var rng = TestRandom(state: 3)
        let input = (0..<256).map { _ in Float(rng.next()) }
        var re = input, im = [Float](repeating: 0, count: 256)
        let fft = RadixTwoFFT(size: 256)
        fft.transform(real: &re, imag: &im, inverse: false)
        fft.transform(real: &re, imag: &im, inverse: true)
        for i in 0..<256 { #expect(abs(re[i] / 256 - input[i]) < 1e-4) }
    }
}

struct MPMTests {
    let detector = MPMPitchDetector(sampleRate: sr, config: PitchDSPConfig())

    @Test(arguments: [38.0, 40, 45, 52, 57, 64, 76, 88])
    func pluckedPitchIsAccurate(midi: Double) throws {
        var x = [Float](repeating: 0, count: Int(0.2 * sr))
        pluck(midi: midi, at: 0, length: 0.2, into: &x)
        let estimate = try #require(detector.estimate(x[2400..<6000]))
        #expect(abs(cents(estimate.midi, midi)) < 3, "midi \(midi) → \(estimate.midi)")
        #expect(estimate.clarity > 0.9)
    }

    @Test(arguments: [40.0, 45, 50])
    func weakFundamentalHasNoOctaveError(midi: Double) throws {
        var x = [Float](repeating: 0, count: Int(0.2 * sr))
        pluck(midi: midi, at: 0, length: 0.2, into: &x, weakFundamental: true)
        let estimate = try #require(detector.estimate(x[2400..<6000]))
        #expect(abs(cents(estimate.midi, midi)) < 5)
    }

    @Test func detunedByTwentyCents() throws {
        var x = [Float](repeating: 0, count: Int(0.2 * sr))
        pluck(midi: 64.2, at: 0, length: 0.2, into: &x)
        let estimate = try #require(detector.estimate(x[2400..<6000]))
        #expect(abs(cents(estimate.midi, 64.2)) < 3)
    }

    @Test func noiseIsNotPitched() {
        var rng = TestRandom(state: 9)
        let noise = (0..<4000).map { _ in Float(rng.next() * 0.3) }
        let estimate = detector.estimate(noise[...])
        #expect(estimate == nil || estimate!.clarity < 0.8)
    }

    @Test func silenceAndShortInputReturnNil() {
        #expect(detector.estimate([Float](repeating: 0, count: 4000)[...]) == nil)
        #expect(detector.estimate([Float](repeating: 0.1, count: 10)[...]) == nil)
    }
}

struct TranscriberTests {
    private let melody: [(time: Double, midi: Double)] = [(0.20, 64), (0.45, 67), (0.70, 69), (0.95, 69), (1.20, 52), (1.45, 76), (1.70, 40)]

    private func render(_ notes: [(time: Double, midi: Double)], amplitude: Double = 0.5, noise: Double = 0) -> [Float] {
        var x = [Float](repeating: 0, count: Int(2.5 * sr))
        for (i, n) in notes.enumerated() {
            let next = i + 1 < notes.count ? notes[i + 1].time : 2.2
            pluck(midi: n.midi, at: n.time, length: next - n.time, amplitude: amplitude, into: &x)
        }
        if noise > 0 {
            var rng = TestRandom(state: 5)
            for i in x.indices { x[i] += Float(noise * rng.next()) }
        }
        return x
    }

    private func check(_ result: Transcription, against notes: [(time: Double, midi: Double)], tolerance: Double = 0.006) {
        let attacks = result.notes.filter { $0.kind == .attack }
        #expect(attacks.count == notes.count, "detected \(attacks.map(\.time))")
        for (detected, expected) in zip(attacks, notes) {
            #expect(abs(detected.time - expected.time) < tolerance, "onset \(detected.time) vs \(expected.time)")
            #expect(detected.midi.map { abs($0 - expected.midi) < 0.3 } == true, "pitch \(String(describing: detected.midi)) vs \(expected.midi)")
        }
    }

    @Test func detectsMelodyOnsetsAndPitches() {
        check(NoteTranscriber.transcribe(render(melody), sampleRate: sr), against: melody)
    }

    @Test func quietInputWorks() {
        check(NoteTranscriber.transcribe(render(melody, amplitude: 0.02), sampleRate: sr), against: melody)
    }

    @Test func backgroundNoiseDoesNotCreateNotes() {
        let result = NoteTranscriber.transcribe(render(melody, noise: 0.003), sampleRate: sr)
        check(result, against: melody)
        #expect(!result.notes.contains { $0.time < 0.19 })
    }

    @Test func silenceGivesNothing() {
        let result = NoteTranscriber.transcribe([Float](repeating: 0, count: Int(sr)), sampleRate: sr)
        #expect(result.notes.isEmpty)
        #expect(result.frames.allSatisfy { $0.midi == nil })
    }

    @Test func streamingWithOddBlocksMatchesOffline() {
        let audio = render(melody)
        let offline = NoteTranscriber.transcribe(audio, sampleRate: sr)
        let streaming = NoteTranscriber(sampleRate: sr)
        var notes: [DetectedNote] = []
        var start = 0
        var sizes = [37, 128, 1, 999, 256]
        while start < audio.count {
            let size = sizes.removeFirst(); sizes.append(size)
            notes += streaming.process(Array(audio[start..<min(start + size, audio.count)])).notes
            start += size
        }
        notes += streaming.process([Float](repeating: 0, count: 8000)).notes + streaming.flush()
        #expect(notes == offline.notes)
    }

    @Test func hammerOnIsANewNote() {
        // One attack at 0.2 s; at 0.6 s the pitch jumps 2 semitones with no amplitude change (hammer-on).
        // The jump may be seen as an attack or as a pitch change: either way it is a note at 0.6 s.
        var x = [Float](repeating: 0, count: Int(1.3 * sr))
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in t >= 0.4 ? 2 : 0 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 2, "\(result.notes)")
        let second = result.notes.last
        #expect(second.map { abs($0.time - 0.6) < 0.03 } == true, "at \(String(describing: second?.time))")
        #expect(second?.midi.map { abs($0 - 66) < 0.3 } == true)
    }

    @Test func legatoSlideIsAPitchChange() {
        // Continuous 80 ms glide up 2 semitones at 0.6 s: no attack, a new stable pitch.
        var x = [Float](repeating: 0, count: Int(1.3 * sr))
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in min(max((t - 0.4) / 0.08, 0), 1) * 2 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 2, "\(result.notes)")
        let change = result.notes.last
        #expect(change?.kind == .pitchChange)
        #expect(change.map { abs($0.time - 0.66) < 0.05 } == true, "change at \(String(describing: change?.time))")
        #expect(change?.midi.map { abs($0 - 66) < 0.3 } == true)
    }

    @Test func vibratoIsNotANewNote() {
        var x = [Float](repeating: 0, count: Int(1.2 * sr))
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in 0.5 * sin(2 * Double.pi * 5.5 * t) }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 1)
    }

    @Test func bendShowsInPitchFrames() {
        var x = [Float](repeating: 0, count: Int(1.2 * sr))
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in min(2, t / 0.2 * 2) }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        let late = result.frames.filter { $0.time > 0.7 && $0.time < 1.0 }.compactMap(\.midi)
        #expect(!late.isEmpty && late.allSatisfy { abs($0 - 66) < 0.2 })
    }
}
