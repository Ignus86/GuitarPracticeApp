import Foundation

/// A pitch measurement on one analysis frame.
public struct PitchFrame: Sendable, Hashable {
    /// Centre of the analysis window, seconds since the transcriber started.
    public var time: Double
    /// Fractional MIDI pitch, nil when silent or not periodic enough.
    public var midi: Double?
    public var clarity: Double
    /// Level of the frame in dBFS (RMS).
    public var levelDB: Double
}

/// A note found in the input.
public struct DetectedNote: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// A picked attack (spectral-flux onset).
        case attack
        /// A clear, stable pitch change without attack (hammer-on, pull-off, legato slide).
        case pitchChange
    }

    /// Onset time, seconds since the transcriber started.
    public var time: Double
    /// Median fractional MIDI pitch shortly after the onset; nil if no reliable pitch (e.g. muted strum).
    public var midi: Double?
    public var clarity: Double
    public var kind: Kind
}

public struct Transcription: Sendable {
    public var notes: [DetectedNote]
    /// Every pitch frame (for bend/slide target checks and diagnostics).
    public var frames: [PitchFrame]
}

/// Streaming note detection: feed blocks of clean (pre-effects) samples, get notes as they are confirmed.
/// Runs on the analysis thread (allocates); never on the real-time audio thread.
public final class NoteTranscriber {
    public let sampleRate: Double
    public let config: PitchDSPConfig

    private let hopSize: Int
    private let pitch: MPMPitchDetector
    private let flux: SpectralFlux
    private let maxHistory: Int

    /// Recent audio; `samples[0]` is absolute sample `bufferStart`.
    private var samples: [Float] = []
    private var bufferStart = 0
    private var nextFrameEnd: Int

    private var fluxHistory: [Double] = []
    private var lastFlux: (value: Double, end: Int, loud: Bool)?
    private var beforeLastFlux: Double = 0
    private var lastOnsetTime = -Double.infinity

    private var pending: (time: Double, kind: DetectedNote.Kind, midis: [Double], clarities: [Double])?
    private var currentPitch: Double?
    private var changeRun: [(time: Double, midi: Double, clarity: Double)] = []

    public init(sampleRate: Double, config: PitchDSPConfig = PitchDSPConfig(), fftFactory: FFTFactory = RadixTwoFFT.factory) {
        precondition(sampleRate >= 8_000 && sampleRate <= 192_000, "Unsupported sample rate")
        self.sampleRate = sampleRate
        self.config = config
        hopSize = max(1, Int((config.hop * sampleRate).rounded()))
        pitch = MPMPitchDetector(sampleRate: sampleRate, config: config, fftFactory: fftFactory)
        flux = SpectralFlux(sampleRate: sampleRate, config: config, fftFactory: fftFactory)
        let longest = max(pitch.windowSize, flux.windowSize)
        maxHistory = 2 * longest + 2 * hopSize
        nextFrameEnd = longest
    }

    /// Feeds samples; returns the notes and pitch frames confirmed by this block.
    public func process(_ input: [Float]) -> Transcription {
        samples.append(contentsOf: input)
        var notes: [DetectedNote] = []
        var frames: [PitchFrame] = []

        while nextFrameEnd <= bufferStart + samples.count {
            analyzeFrame(endingAt: nextFrameEnd, notes: &notes, frames: &frames)
            nextFrameEnd += hopSize
        }
        // Keep only what the windows and onset refinement can still need.
        let keepFrom = nextFrameEnd - maxHistory
        if keepFrom - bufferStart > maxHistory {
            samples.removeFirst(keepFrom - bufferStart)
            bufferStart = keepFrom
        }
        return Transcription(notes: notes, frames: frames)
    }

    /// Emits a note still waiting for its pitch window (call at the end of a take).
    public func flush() -> [DetectedNote] {
        var notes: [DetectedNote] = []
        emitPending(into: &notes)
        return notes
    }

    /// Whole-buffer convenience for tests and offline analysis.
    public static func transcribe(_ samples: [Float], sampleRate: Double, config: PitchDSPConfig = PitchDSPConfig()) -> Transcription {
        let transcriber = NoteTranscriber(sampleRate: sampleRate, config: config)
        var result = Transcription(notes: [], frames: [])
        let block = 512
        var start = 0
        while start < samples.count {
            let part = transcriber.process(Array(samples[start..<min(start + block, samples.count)]))
            result.notes += part.notes
            result.frames += part.frames
            start += block
        }
        // Pad with silence so the last note's pitch window completes.
        let tail = transcriber.process([Float](repeating: 0, count: Int(config.pitchEnd * sampleRate) + transcriber.pitch.windowSize))
        result.notes += tail.notes + transcriber.flush()
        result.frames += tail.frames
        return result
    }

    // MARK: - Per frame

    private func slice(endingAt end: Int, length: Int) -> ArraySlice<Float> {
        let from = max(end - length, bufferStart) - bufferStart
        return samples[from..<(end - bufferStart)]
    }

    private func analyzeFrame(endingAt end: Int, notes: inout [DetectedNote], frames: inout [PitchFrame]) {
        let onsetFrame = slice(endingAt: end, length: flux.windowSize)
        let level = Self.levelDB(onsetFrame)
        let loud = level > config.silenceDB

        // Onset: frame k-1 is a peak of the flux and above the adaptive threshold.
        let f = flux.flux(onsetFrame)
        if let last = lastFlux {
            let mean = fluxHistory.isEmpty ? 0 : fluxHistory.reduce(0, +) / Double(fluxHistory.count)
            let isPeak = last.value > beforeLastFlux && last.value >= f
            let threshold = config.onsetMultiplier * mean + config.onsetDelta
            if isPeak && last.loud && last.value > threshold {
                let candidateTime = refineOnset(frameEnd: last.end)
                if candidateTime - lastOnsetTime >= config.minInterOnset,
                   energyRises(at: Int((candidateTime * sampleRate).rounded()), availableUntil: end) {
                    emitPending(into: &notes)
                    pending = (candidateTime, .attack, [], [])
                    lastOnsetTime = candidateTime
                    changeRun.removeAll()
                }
            }
            beforeLastFlux = last.value
            fluxHistory.append(last.value)
            let historyFrames = max(1, Int(config.onsetHistory / config.hop))
            if fluxHistory.count > historyFrames { fluxHistory.removeFirst(fluxHistory.count - historyFrames) }
        }
        lastFlux = (f, end, loud)

        // Pitch.
        let frameTime = (Double(end) - Double(pitch.windowSize) / 2) / sampleRate
        var frame = PitchFrame(time: frameTime, midi: nil, clarity: 0, levelDB: level)
        if loud, let estimate = pitch.estimate(slice(endingAt: end, length: pitch.windowSize)) {
            frame.clarity = estimate.clarity
            if estimate.clarity >= config.clarityThreshold,
               estimate.frequency >= config.minFrequency * 0.97, estimate.frequency <= config.maxFrequency * 1.03 {
                frame.midi = estimate.midi
            }
        }
        frames.append(frame)
        if !loud { currentPitch = nil; changeRun.removeAll() }
        track(frame, notes: &notes)
    }

    /// Collects the pitch of a pending note, then watches for legato pitch changes.
    private func track(_ frame: PitchFrame, notes: inout [DetectedNote]) {
        if var p = pending {
            if frame.time >= p.time + config.pitchStart, frame.time <= p.time + config.pitchEnd, let midi = frame.midi {
                p.midis.append(midi)
                p.clarities.append(frame.clarity)
                pending = p
            }
            if frame.time > p.time + config.pitchEnd { emitPending(into: &notes) }
            return
        }
        guard let midi = frame.midi else { return }
        if let current = currentPitch, abs(midi - current) < config.pitchChangeSemitones {
            changeRun.removeAll()
            return
        }
        if let first = changeRun.first, abs(midi - Self.median(changeRun.map(\.midi))) >= 0.5 {
            _ = first
            changeRun.removeAll()
        }
        changeRun.append((frame.time, midi, frame.clarity))
        if let first = changeRun.first, let last = changeRun.last, last.time - first.time >= config.pitchChangeStable {
            let note = DetectedNote(
                time: first.time - Double(pitch.windowSize) / sampleRate / 4,
                midi: Self.median(changeRun.map(\.midi)),
                clarity: changeRun.map(\.clarity).reduce(0, +) / Double(changeRun.count),
                kind: .pitchChange
            )
            notes.append(note)
            currentPitch = note.midi
            changeRun.removeAll()
        }
    }

    private func emitPending(into notes: inout [DetectedNote]) {
        guard let p = pending else { return }
        let midi = p.midis.isEmpty ? nil : Self.median(p.midis)
        let clarity = p.clarities.isEmpty ? 0 : p.clarities.reduce(0, +) / Double(p.clarities.count)
        notes.append(DetectedNote(time: p.time, midi: midi, clarity: clarity, kind: p.kind))
        if midi != nil { currentPitch = midi }
        pending = nil
    }

    /// Sharpest energy rise near the detection frame, in 32-sample blocks (a few ms precision).
    private func refineOnset(frameEnd: Int) -> Double {
        let block = 32
        let regionStart = max(bufferStart, frameEnd - flux.windowSize - hopSize)
        let regionEnd = frameEnd
        let fallback = Double(frameEnd - flux.windowSize / 2) / sampleRate
        guard regionEnd - regionStart >= block * 6 else { return fallback }

        var energies: [Double] = []
        var b = regionStart
        while b + block <= regionEnd {
            var e = 0.0
            for i in b..<(b + block) { let v = Double(samples[i - bufferStart]); e += v * v }
            energies.append(e)
            b += block
        }
        let maxEnergy = energies.max() ?? 0
        guard maxEnergy > 0 else { return fallback }
        var bestRatio = 0.0
        var bestBlock = -1
        for j in 4..<energies.count where energies[j] > 0.1 * maxEnergy {
            let before = energies[(j - 4)..<j].reduce(0, +) / 4
            let ratio = energies[j] / (before + 1e-9 * maxEnergy + 1e-12)
            if ratio > bestRatio { bestRatio = ratio; bestBlock = j }
        }
        guard bestBlock >= 0 else { return fallback }
        return Double(regionStart + bestBlock * block) / sampleRate
    }

    /// True when the 10 ms after `sample` carry clearly more energy than the 20 ms before it.
    private func energyRises(at sample: Int, availableUntil end: Int) -> Bool {
        func meanSquare(_ from: Int, _ to: Int) -> Double? {
            let a = max(from, bufferStart), b = min(to, end)
            guard b - a >= 32 else { return nil }
            var sum = 0.0
            for i in a..<b { let v = Double(samples[i - bufferStart]); sum += v * v }
            return sum / Double(b - a)
        }
        guard let after = meanSquare(sample, sample + Int(0.010 * sampleRate)) else { return true }
        let before = meanSquare(sample - Int(0.020 * sampleRate), sample) ?? 0
        return after > config.onsetEnergyRise * before + 1e-12
    }

    static func levelDB(_ x: ArraySlice<Float>) -> Double {
        guard !x.isEmpty else { return -200 }
        var sum = 0.0
        for v in x { sum += Double(v) * Double(v) }
        let rms = (sum / Double(x.count)).squareRoot()
        return rms > 0 ? 20 * log10(rms) : -200
    }

    static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
