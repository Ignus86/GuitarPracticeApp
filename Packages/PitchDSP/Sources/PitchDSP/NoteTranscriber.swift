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

/// An event found in the input.
///
/// Contract for Scoring:
/// - `.attack`: a picked note. `midi == nil` means an unpitched attack (muted strum, pick or string noise):
///   it is a timing event without a pitch.
/// - `.pitchChange`: a new note without a pick (hammer-on, pull-off, fast legato slide).
/// - `.glide`: the pitch moved continuously to a new value (bend, bend release, slow slide). It is evidence
///   that a target pitch was reached, **never** a new or extra note.
public struct DetectedNote: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case attack, pitchChange, glide
    }

    /// Event time, seconds since the transcriber started.
    public var time: Double
    /// Median fractional MIDI pitch (nil if no reliable pitch).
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
///
/// Latency: a picked note is reported ~`pitchEnd` + half the pitch window after its attack (~90 ms),
/// a legato note ~`pitchChangeStable` + the pitch window after the change. Times are exact, only late.
/// Runs on the analysis thread (allocates); never on the real-time audio thread.
public final class NoteTranscriber {
    public let sampleRate: Double
    public let config: PitchDSPConfig

    private let hopSize: Int
    private let pitch: MPMPitchDetector
    private let flux: SpectralFlux
    private let maxHistory: Int

    /// Recent audio; `samples[0]` is absolute sample `bufferStart` (negative at start: zero history).
    private var samples: [Float]
    private var bufferStart: Int
    private var nextFrameEnd: Int

    private var fluxHistory: [Double] = []
    private var lastFlux: (value: Double, end: Int, loud: Bool)?
    private var beforeLastFlux: Double = 0
    private var lastOnsetTime = -Double.infinity

    private struct Pitched {
        let time: Double
        let midi: Double
        let clarity: Double
    }

    private var pending: (time: Double, frames: [Pitched])?
    /// Pitch that was sounding when the pending attack happened (to recognise overlapping notes).
    private var pitchBeforeAttack: Double?
    private var currentPitch: Double?
    private var silentSince: Double?
    private var changeRun: [Pitched] = []
    private var intermediateFrames = 0

    public init(sampleRate: Double, config: PitchDSPConfig = PitchDSPConfig(), fftFactory: FFTFactory = RadixTwoFFT.factory) {
        precondition(sampleRate >= 8_000 && sampleRate <= 192_000, "Unsupported sample rate")
        let config = config.validated()
        self.sampleRate = sampleRate
        self.config = config
        hopSize = max(1, Int((config.hop * sampleRate).rounded()))
        pitch = MPMPitchDetector(sampleRate: sampleRate, config: config, fftFactory: fftFactory)
        flux = SpectralFlux(sampleRate: sampleRate, config: config, fftFactory: fftFactory)
        let longest = max(pitch.windowSize, flux.windowSize)
        maxHistory = 2 * longest + 2 * hopSize + Int(config.energyBefore * sampleRate)
        // Silent history before the first sample, so a note at time 0 is analysed like any other.
        samples = [Float](repeating: 0, count: longest)
        bufferStart = -longest
        nextFrameEnd = hopSize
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
        emitPending(before: nil, into: &notes)
        return notes
    }

    /// Whole-buffer convenience for tests and offline analysis.
    public static func transcribe(_ samples: [Float], sampleRate: Double, config: PitchDSPConfig = PitchDSPConfig(),
                                  fftFactory: FFTFactory = RadixTwoFFT.factory) -> Transcription {
        let transcriber = NoteTranscriber(sampleRate: sampleRate, config: config, fftFactory: fftFactory)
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
        let padding = Int((transcriber.config.pitchEnd + transcriber.config.pitchWindow) * sampleRate)
        let tail = transcriber.process([Float](repeating: 0, count: padding))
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

        detectAttack(currentFlux: flux.flux(onsetFrame), end: end, loud: loud, notes: &notes)

        let frameTime = (Double(end) - Double(pitch.windowSize) / 2) / sampleRate
        var frame = PitchFrame(time: frameTime, midi: nil, clarity: 0, levelDB: level)
        if loud, let estimate = pitch.estimate(slice(endingAt: end, length: pitch.windowSize)) {
            frame.clarity = estimate.clarity
            if estimate.clarity >= config.clarityThreshold,
               estimate.frequency >= config.minFrequency * (1 - config.rangeMargin), estimate.frequency <= config.maxFrequency * (1 + config.rangeMargin) {
                frame.midi = estimate.midi
            }
        }
        frames.append(frame)

        if loud {
            silentSince = nil
        } else {
            silentSince = silentSince ?? frameTime
            if let since = silentSince, frameTime - since > config.pitchHold { currentPitch = nil }
        }
        track(frame, notes: &notes)
    }

    /// Attack = flux peak above the adaptive threshold, confirmed by a high-frequency energy rise.
    private func detectAttack(currentFlux f: Double, end: Int, loud: Bool, notes: inout [DetectedNote]) {
        defer { lastFlux = (f, end, loud) }
        guard let last = lastFlux else { return }
        let mean = fluxHistory.isEmpty ? 0 : fluxHistory.reduce(0, +) / Double(fluxHistory.count)
        let isPeak = last.value > beforeLastFlux && last.value >= f
        if isPeak && last.loud && last.value > config.onsetMultiplier * mean + config.onsetDelta {
            let time = refineOnset(frameEnd: last.end)
            if time - lastOnsetTime >= config.minInterOnset,
               energyRises(at: Int((time * sampleRate).rounded()), availableUntil: end) {
                emitPending(before: nil, into: &notes)
                pitchBeforeAttack = currentPitch
                pending = (time, [])
                lastOnsetTime = time
                changeRun.removeAll()
                intermediateFrames = 0
            }
        }
        beforeLastFlux = last.value
        fluxHistory.append(last.value)
        let historyFrames = max(1, Int((config.onsetHistory / config.hop).rounded()))
        if fluxHistory.count > historyFrames { fluxHistory.removeFirst(fluxHistory.count - historyFrames) }
    }

    /// Pitch of the pending note, then legato changes and glides against the current pitch.
    private func track(_ frame: PitchFrame, notes: inout [DetectedNote]) {
        if let p = pending, frame.time > p.time + config.pitchEnd {
            emitPending(before: nil, into: &notes)
        }
        guard let midi = frame.midi else {
            changeRun.removeAll()
            return
        }
        let current = Pitched(time: frame.time, midi: midi, clarity: frame.clarity)

        // Reference: the pending note once it has two estimates, else the last confirmed pitch.
        var reference = currentPitch
        if var p = pending, frame.time >= p.time + config.pitchStart {
            if p.frames.count < 2 {
                p.frames.append(current)
                pending = p
                return
            }
            reference = Self.median(p.frames.map(\.midi))
        } else if pending != nil {
            return    // still inside the pick transient
        }

        if let reference, abs(midi - reference) < config.sameNoteTolerance {
            changeRun.removeAll()
            intermediateFrames = 0
            if var p = pending { p.frames.append(current); pending = p }
            return
        }
        if let reference, abs(midi - reference) < config.pitchChangeSemitones {
            // Between the note and a change: vibrato, or the middle of a bend or slide.
            intermediateFrames += 1 + changeRun.count
            changeRun.removeAll()
            return
        }
        if !changeRun.isEmpty, abs(midi - Self.median(changeRun.map(\.midi))) >= config.stableTolerance {
            intermediateFrames += changeRun.count
            changeRun.removeAll()
        }
        changeRun.append(current)

        guard let first = changeRun.first, let last = changeRun.last, last.time - first.time >= config.pitchChangeStable else { return }

        // Octave ambiguity (two strings a fifth apart make MPM report the octave below):
        // inside the attack window keep the higher octave; later, ignore octave drops and ask
        // octave rises to be stable longer.
        let runPitch = Self.median(changeRun.map(\.midi))
        if let reference, abs(abs(runPitch - reference) - 12) < config.stableTolerance {
            if var p = pending {
                if runPitch > reference { p.frames = changeRun; pending = p }
                changeRun.removeAll()
                intermediateFrames = 0
                return
            }
            if runPitch < reference || last.time - first.time < config.octaveChangeStable {
                if runPitch < reference { changeRun.removeAll() }
                return
            }
        }

        // Overlapping notes: the first frames after an attack may still show the note that was already
        // ringing on another string. If so, the new pitch belongs to the attack itself, not to a new note.
        if var p = pending, let before = pitchBeforeAttack, !p.frames.isEmpty,
           abs(Self.median(p.frames.map(\.midi)) - before) < config.sameNoteTolerance {
            p.frames = changeRun
            pending = p
            currentPitch = Self.median(changeRun.map(\.midi))
            changeRun.removeAll()
            intermediateFrames = 0
            return
        }

        let kind: DetectedNote.Kind = intermediateFrames >= config.glideFrames ? .glide : .pitchChange
        emitPending(before: first.time, into: &notes)
        let note = DetectedNote(
            // The run starts once the window is mostly on the new pitch: step back a quarter window.
            time: first.time - config.pitchWindow / 4,
            midi: Self.median(changeRun.map(\.midi)),
            clarity: changeRun.map(\.clarity).reduce(0, +) / Double(changeRun.count),
            kind: kind
        )
        notes.append(note)
        currentPitch = note.midi
        changeRun.removeAll()
        intermediateFrames = 0
    }

    /// Emits the pending note using frames before `cutoff` (the start of a legato change), if any.
    private func emitPending(before cutoff: Double?, into notes: inout [DetectedNote]) {
        guard let p = pending else { return }
        let usable = p.frames.filter { cutoff == nil || $0.time < cutoff! }
        let midi = usable.isEmpty ? nil : Self.median(usable.map(\.midi))
        let clarity = usable.isEmpty ? 0 : usable.map(\.clarity).reduce(0, +) / Double(usable.count)
        pending = nil
        // The stream starting on background noise looks like an unpitched attack: ignore it.
        if midi == nil && p.time < config.onsetWindow { return }
        notes.append(DetectedNote(time: p.time, midi: midi, clarity: clarity, kind: .attack))
        if let midi { currentPitch = midi }
        pending = nil
    }

    // MARK: - Attack timing

    /// Energy of the second difference (pick transients are high-frequency; sustained low notes are not).
    private func highFrequencyEnergy(_ from: Int, _ to: Int) -> Double? {
        let a = max(from, bufferStart + 2), b = min(to, bufferStart + samples.count)
        guard b - a >= 8 else { return nil }
        var sum = 0.0
        for i in a..<b {
            let j = i - bufferStart
            let d = Double(samples[j]) - 2 * Double(samples[j - 1]) + Double(samples[j - 2])
            sum += d * d
        }
        return sum / Double(b - a)
    }

    /// Plain energy (mean square).
    private func broadbandEnergy(_ from: Int, _ to: Int) -> Double? {
        let a = max(from, bufferStart), b = min(to, bufferStart + samples.count)
        guard b - a >= 8 else { return nil }
        var sum = 0.0
        for i in a..<b { let v = Double(samples[i - bufferStart]); sum += v * v }
        return sum / Double(b - a)
    }

    /// True when the energy just after `sample` clearly exceeds the energy just before, either in the
    /// high frequencies (pick transient, works over ringing strings) or overall (low notes after high ones).
    private func energyRises(at sample: Int, availableUntil end: Int) -> Bool {
        // Windows of at least one (after) and two (before) periods of the lowest note: shorter windows follow
        // the waveform phase (or beating harmonics) of low notes instead of their level.
        let period = 1 / config.minFrequency
        let afterLength = max(config.energyAfter, period)
        let beforeLength = max(config.energyBefore, 2 * period)
        let measures: [(Int, Int) -> Double?] = [highFrequencyEnergy, broadbandEnergy]
        for measure in measures {
            let afterEnd = min(sample + Int(afterLength * sampleRate), end)
            guard let after = measure(sample, afterEnd) else { continue }
            let before = measure(sample - Int(beforeLength * sampleRate), sample) ?? 0
            if after > config.onsetEnergyRise * before + 1e-14 { return true }
        }
        return false
    }

    /// Sharpest rise of high-frequency energy near the detection frame; falls back to the frame time.
    private func refineOnset(frameEnd: Int) -> Double {
        let block = max(4, Int((config.refineBlock * sampleRate).rounded()))
        let baseline = config.refineBaselineBlocks
        let regionStart = max(bufferStart + 2, frameEnd - flux.windowSize - hopSize - baseline * block)
        let fallback = Double(frameEnd - flux.windowSize / 2) / sampleRate
        var energies: [Double] = []
        var b = regionStart
        while b + block <= frameEnd {
            energies.append(highFrequencyEnergy(b, b + block) ?? 0)
            b += block
        }
        guard energies.count > baseline, let maxEnergy = energies.max(), maxEnergy > 0 else { return fallback }
        var bestRatio = 0.0
        var bestBlock = -1
        for j in baseline..<energies.count where energies[j] > 0.1 * maxEnergy {
            let before = energies[(j - baseline)..<j].reduce(0, +) / Double(baseline)
            let ratio = energies[j] / (before + 1e-6 * maxEnergy + 1e-15)
            if ratio > bestRatio { bestRatio = ratio; bestBlock = j }
        }
        guard bestBlock >= 0, bestRatio >= config.refineMinRatio else { return fallback }
        return Double(regionStart + bestBlock * block) / sampleRate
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
