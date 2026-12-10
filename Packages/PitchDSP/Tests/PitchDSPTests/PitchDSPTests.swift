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

/// Plucked-like tone: 8 harmonics (1/n), exponential decay, a short pick-noise burst, optional pitch curve
/// (semitones over time) and optional damping at the end. Added to `x` (earlier notes keep ringing unless damped).
func pluck(midi: Double, at start: Double, length: Double, amplitude: Double = 0.5, into x: inout [Float],
           sampleRate: Double = sr, weakFundamental: Bool = false, damped: Bool = true, pickNoise: Bool = true,
           seed: UInt64 = 1, pitchOffset: (Double) -> Double = { _ in 0 }) {
    let s0 = Int(start * sampleRate), n = Int(length * sampleRate)
    var phases = (1...8).map { Double($0) * 0.7 }
    var rng = TestRandom(state: seed &+ UInt64(s0))
    for i in 0..<n where s0 + i < x.count {
        let t = Double(i) / sampleRate
        let f = frequency(midi: midi + pitchOffset(t))
        var v = 0.0
        for h in 1...8 {
            phases[h - 1] += 2 * Double.pi * f * Double(h) / sampleRate
            let a = (h == 1 && weakFundamental ? 0.15 : 1) / Double(h)
            v += a * sin(phases[h - 1])
        }
        let attack = min(1, t / 0.002)
        let release = damped ? min(1, Double(n - i) / (0.01 * sampleRate)) : 1
        var sample = amplitude * attack * release * exp(-t * 2.5) * v / 2
        if pickNoise && t < 0.003 { sample += amplitude * 0.3 * rng.next() * (1 - t / 0.003) }
        x[s0 + i] += Float(sample)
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
    @Test(arguments: [38.0, 40, 45, 52, 57, 64, 76, 88])
    func pluckedPitchIsAccurate(midi: Double) throws {
        let detector = MPMPitchDetector(sampleRate: sr, config: PitchDSPConfig())
        var x = [Float](repeating: 0, count: Int(0.2 * sr))
        pluck(midi: midi, at: 0, length: 0.2, into: &x)
        let estimate = try #require(detector.estimate(x[2400..<6000]))
        #expect(abs(cents(estimate.midi, midi)) < 3, "midi \(midi) → \(estimate.midi)")
        #expect(estimate.clarity > 0.9)
    }

    @Test(arguments: [40.0, 45, 50])
    func weakFundamentalHasNoOctaveError(midi: Double) throws {
        let detector = MPMPitchDetector(sampleRate: sr, config: PitchDSPConfig())
        var x = [Float](repeating: 0, count: Int(0.2 * sr))
        pluck(midi: midi, at: 0, length: 0.2, into: &x, weakFundamental: true)
        let estimate = try #require(detector.estimate(x[2400..<6000]))
        #expect(abs(cents(estimate.midi, midi)) < 5)
    }

    @Test func detunedByTwentyCents() throws {
        let detector = MPMPitchDetector(sampleRate: sr, config: PitchDSPConfig())
        var x = [Float](repeating: 0, count: Int(0.2 * sr))
        pluck(midi: 64.2, at: 0, length: 0.2, into: &x)
        let estimate = try #require(detector.estimate(x[2400..<6000]))
        #expect(abs(cents(estimate.midi, 64.2)) < 3)
    }

    @Test func noiseIsNotPitched() {
        let detector = MPMPitchDetector(sampleRate: sr, config: PitchDSPConfig())
        var rng = TestRandom(state: 9)
        let noise = (0..<4000).map { _ in Float(rng.next() * 0.3) }
        let estimate = detector.estimate(noise[...])
        #expect(estimate == nil || estimate!.clarity < 0.8)
    }

    @Test func silenceAndShortInputReturnNil() {
        let detector = MPMPitchDetector(sampleRate: sr, config: PitchDSPConfig())
        #expect(detector.estimate([Float](repeating: 0, count: 4000)[...]) == nil)
        #expect(detector.estimate([Float](repeating: 0.1, count: 10)[...]) == nil)
    }
}

// MARK: - Transcriber

typealias Expected = (time: Double, midi: Double)

func render(_ notes: [Expected], length: Double = 2.5, amplitude: Double = 0.5, noise: Double = 0,
            sampleRate: Double = sr, damped: Bool = true) -> [Float] {
    var x = [Float](repeating: 0, count: Int(length * sampleRate))
    for (i, n) in notes.enumerated() {
        let next = i + 1 < notes.count ? notes[i + 1].time : min(length, n.time + 0.5)
        pluck(midi: n.midi, at: n.time, length: damped ? next - n.time : length - n.time,
              amplitude: amplitude, into: &x, sampleRate: sampleRate, damped: damped, seed: UInt64(i + 1))
    }
    // A real string never drops to digital zero: fade the end of the buffer.
    let fade = Int(0.03 * sampleRate)
    for i in 0..<min(fade, x.count) { x[x.count - 1 - i] *= Float(i) / Float(fade) }
    if noise > 0 {
        var rng = TestRandom(state: 5)
        for i in x.indices { x[i] += Float(noise * rng.next()) }
    }
    return x
}

func check(_ result: Transcription, against notes: [Expected], tolerance: Double = 0.006,
           sourceLocation: SourceLocation = #_sourceLocation) {
    let attacks = result.notes.filter { $0.kind == .attack }
    #expect(attacks.count == notes.count, "detected \(attacks.map(\.time))", sourceLocation: sourceLocation)
    for (detected, expected) in zip(attacks, notes) {
        #expect(abs(detected.time - expected.time) < tolerance, "onset \(detected.time) vs \(expected.time)", sourceLocation: sourceLocation)
        #expect(detected.midi.map { abs($0 - expected.midi) < 0.3 } == true,
                "pitch \(String(describing: detected.midi)) vs \(expected.midi)", sourceLocation: sourceLocation)
    }
}

struct TranscriberTests {
    static let melody: [Expected] = [(0.20, 64), (0.45, 67), (0.70, 69), (0.95, 69), (1.20, 52), (1.45, 76), (1.70, 40)]

    @Test(arguments: [48_000.0, 44_100.0])
    func detectsMelodyOnsetsAndPitches(sampleRate: Double) {
        let audio = render(Self.melody, sampleRate: sampleRate)
        check(NoteTranscriber.transcribe(audio, sampleRate: sampleRate), against: Self.melody)
    }

    @Test func quietInputWorks() {
        check(NoteTranscriber.transcribe(render(Self.melody, amplitude: 0.02), sampleRate: sr), against: Self.melody)
    }

    @Test func backgroundNoiseDoesNotCreateNotes() {
        let result = NoteTranscriber.transcribe(render(Self.melody, noise: 0.003), sampleRate: sr)
        check(result, against: Self.melody)
        #expect(!result.notes.contains { $0.time < 0.19 })
    }

    @Test func silenceGivesNothing() {
        let result = NoteTranscriber.transcribe([Float](repeating: 0, count: Int(sr)), sampleRate: sr)
        #expect(result.notes.isEmpty)
        #expect(result.frames.allSatisfy { $0.midi == nil })
    }

    @Test func noteAtTimeZero() {
        let notes: [Expected] = [(0.0, 64), (0.3, 67)]
        check(NoteTranscriber.transcribe(render(notes, length: 0.8), sampleRate: sr), against: notes)
    }

    @Test func streamingWithOddBlocksMatchesOffline() {
        let audio = render(Self.melody)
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
        let padding = Int((streaming.config.pitchEnd + streaming.config.pitchWindow) * sr)
        notes += streaming.process([Float](repeating: 0, count: padding)).notes + streaming.flush()
        #expect(notes == offline.notes)
    }

    @Test func invalidConfigDoesNotTrap() {
        var config = PitchDSPConfig()
        config.hop = 0
        config.pitchWindow = 0.001
        config.minFrequency = .nan
        let result = NoteTranscriber.transcribe(render(Self.melody), sampleRate: sr, config: config)
        #expect(!result.notes.isEmpty)
    }
}

struct RealisticPlayingTests {
    @Test func fastPickedRun() {
        // Sixteenths at 150 bpm (100 ms), damped by the next pick.
        let pitches: [Double] = [64, 66, 67, 69, 71, 69, 67, 66]
        let run: [Expected] = pitches.indices.map { (0.2 + Double($0) * 0.1, pitches[$0]) }
        check(NoteTranscriber.transcribe(render(run, length: 1.3), sampleRate: sr), against: run)
    }

    @Test func tremoloOnRingingString() {
        // Same note picked every 80 ms; previous picks are NOT damped (worst case).
        let tremolo: [Expected] = (0..<6).map { (0.2 + Double($0) * 0.08, 64) }
        check(NoteTranscriber.transcribe(render(tremolo, length: 1.0, damped: false), sampleRate: sr), against: tremolo)
    }

    @Test func attacksOverAnotherRingingString() {
        let notes: [Expected] = [(0.2, 57), (0.5, 64), (0.8, 69)]
        let result = NoteTranscriber.transcribe(render(notes, length: 1.4, damped: false), sampleRate: sr)
        let attacks = result.notes.filter { $0.kind == .attack }
        #expect(attacks.count == 3, "\(attacks.map(\.time))")
        for (a, e) in zip(attacks, notes) { #expect(abs(a.time - e.time) < 0.006, "\(a.time) vs \(e.time)") }
    }

    @Test func lowNoteAfterRingingNoteIsTimedPrecisely() {
        let notes: [Expected] = [(0.2, 64), (0.6, 40)]
        let result = NoteTranscriber.transcribe(render(notes, length: 1.2, damped: false), sampleRate: sr)
        let attacks = result.notes.filter { $0.kind == .attack }
        #expect(attacks.count == 2)
        #expect(attacks.last.map { abs($0.time - 0.6) < 0.006 } == true, "\(attacks.map(\.time))")
    }

    @Test func longDecayIntoNoiseIsOneNote() {
        var x = [Float](repeating: 0, count: Int(3.5 * sr))
        pluck(midi: 52, at: 0.2, length: 3.2, amplitude: 0.5, into: &x, damped: false)
        var rng = TestRandom(state: 11)
        for i in x.indices { x[i] += Float(0.0015 * rng.next()) }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.filter { $0.kind != .glide }.count == 1, "\(result.notes)")
    }

    @Test func hammerOnIsANewNote() {
        var x = [Float](repeating: 0, count: Int(1.3 * sr))
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in t >= 0.4 ? 2 : 0 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 2, "\(result.notes)")
        #expect(result.notes.last?.kind == .pitchChange)
        #expect(result.notes.last.map { abs($0.time - 0.6) < 0.025 } == true, "at \(String(describing: result.notes.last?.time))")
        #expect(result.notes.last?.midi.map { abs($0 - 66) < 0.3 } == true)
    }

    @Test func fastHammerOnAfterPickKeepsBothPitches() {
        // Hammer-on 70 ms after the pick (sixteenth triplets at ~140 bpm).
        var x = [Float](repeating: 0, count: Int(1.0 * sr))
        pluck(midi: 64, at: 0.2, length: 0.6, into: &x) { t in t >= 0.07 ? 2 : 0 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 2, "\(result.notes)")
        #expect(result.notes.first?.midi.map { abs($0 - 64) < 0.3 } == true, "\(result.notes)")
        #expect(result.notes.last?.midi.map { abs($0 - 66) < 0.3 } == true)
        #expect(result.notes.last.map { abs($0.time - 0.27) < 0.025 } == true, "\(result.notes)")
    }

    @Test func octaveLegatoJump() {
        var x = [Float](repeating: 0, count: Int(1.2 * sr))
        pluck(midi: 52, at: 0.2, length: 0.9, into: &x) { t in t >= 0.3 ? 12 : 0 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 2, "\(result.notes)")
        #expect(result.notes.last?.midi.map { abs($0 - 64) < 0.3 } == true, "\(result.notes)")
    }

    @Test func legatoSlideIsAPitchChangeOrGlide() {
        var x = [Float](repeating: 0, count: Int(1.3 * sr))
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in min(max((t - 0.4) / 0.03, 0), 1) * 2 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 2, "\(result.notes)")
        #expect(result.notes.last?.kind != .attack)
        #expect(result.notes.last?.midi.map { abs($0 - 66) < 0.3 } == true)
    }

    @Test func vibratoIsNotANewNote() {
        var x = [Float](repeating: 0, count: Int(1.2 * sr))
        // ±0.7 semitone vibrato starting 100 ms after the pick, as usually played.
        pluck(midi: 64, at: 0.2, length: 1.0, into: &x) { t in t < 0.1 ? 0 : 0.7 * sin(2 * Double.pi * 5.5 * (t - 0.1)) }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.filter { $0.kind != .glide }.count == 1, "\(result.notes)")
        #expect(result.notes.first?.midi.map { abs($0 - 64) < 0.3 } == true, "\(result.notes)")
    }

    @Test func bendAndReleaseAreGlidesNotNotes() {
        // Full-step bend over 150 ms, hold, release.
        var x = [Float](repeating: 0, count: Int(1.6 * sr))
        pluck(midi: 64, at: 0.2, length: 1.3, into: &x) { t in
            if t < 0.1 { return 0 }
            if t < 0.25 { return (t - 0.1) / 0.15 * 2 }
            if t < 0.8 { return 2 }
            if t < 0.95 { return 2 - (t - 0.8) / 0.15 * 2 }
            return 0
        }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.filter { $0.kind != .glide }.count == 1, "\(result.notes)")
        let glides = result.notes.filter { $0.kind == .glide }
        #expect(glides.contains { $0.midi.map { abs($0 - 66) < 0.3 } == true }, "\(result.notes)")
        let held = result.frames.filter { $0.time > 0.55 && $0.time < 0.95 }.compactMap(\.midi)
        #expect(!held.isEmpty && held.allSatisfy { abs($0 - 66) < 0.2 })
    }
}

struct DCOffsetTests {
    @Test func dcOffsetDoesNotHidePitch() throws {
        var x = [Float](repeating: 0.2, count: Int(0.2 * sr))   // strong DC offset
        pluck(midi: 69, at: 0, length: 0.2, into: &x)
        let estimate = try #require(MPMPitchDetector(sampleRate: 44_100, config: PitchDSPConfig()).estimate(x[2400..<6000]))
        #expect(abs(estimate.midi - (69 + 12 * log2(44_100 / sr))) < 0.05)
    }
}

struct OverlapAndOctaveTests {
    private func attacks(_ result: Transcription) -> [DetectedNote] { result.notes.filter { $0.kind == .attack } }

    // Equally loud consonant intervals (fifth, fourth, third) have a common period below both notes;
    // the transcriber resolves it using the note known to be ringing.
    @Test(arguments: [(76.0, 64.0), (64.0, 67.0), (67.0, 63.0), (69.0, 62.0), (64.0, 57.0)])
    func noteOverRingingString(ringing: Double, picked: Double) {
        var x = [Float](repeating: 0, count: Int(1.4 * sr))
        pluck(midi: ringing, at: 0.2, length: 1.2, into: &x, damped: false)
        pluck(midi: picked, at: 0.6, length: 0.8, into: &x, seed: 2)
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        let notes = result.notes.filter { $0.kind != .glide }
        #expect(notes.count == 2, "\(result.notes)")
        #expect(notes.last?.kind == .attack)
        #expect(notes.last?.midi.map { abs($0 - picked) < 0.3 } == true, "\(result.notes)")
    }

    @Test func octaveUpPicked() {
        let notes: [Expected] = [(0.2, 52), (0.6, 64)]
        check(NoteTranscriber.transcribe(render(notes, length: 1.2), sampleRate: sr), against: notes)
    }

    @Test func repeatedPitchThenFastHammerOnStaysTwoNotes() {
        // 64 picked, 64 re-picked while still ringing, hammer-on to 66 40 ms later.
        var x = [Float](repeating: 0, count: Int(1.2 * sr))
        pluck(midi: 64, at: 0.2, length: 0.3, into: &x)
        pluck(midi: 64, at: 0.5, length: 0.6, into: &x, seed: 2) { t in t >= 0.04 ? 2 : 0 }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.count == 3, "\(result.notes)")
        #expect(result.notes.map(\.kind) == [.attack, .attack, .pitchChange], "\(result.notes)")
        #expect(result.notes[1].midi.map { abs($0 - 64) < 0.3 } == true, "\(result.notes)")
        #expect(result.notes[2].midi.map { abs($0 - 66) < 0.3 } == true)
    }

    @Test func slideDownAnOctaveIsAGlide() {
        var x = [Float](repeating: 0, count: Int(1.4 * sr))
        pluck(midi: 64, at: 0.2, length: 1.1, into: &x) { t in -12 * min(max((t - 0.3) / 0.15, 0), 1) }
        let result = NoteTranscriber.transcribe(x, sampleRate: sr)
        #expect(result.notes.first?.kind == .attack)
        #expect(result.notes.dropFirst().contains { $0.kind != .attack && $0.midi.map { abs($0 - 52) < 0.3 } == true }, "\(result.notes)")
    }
}
