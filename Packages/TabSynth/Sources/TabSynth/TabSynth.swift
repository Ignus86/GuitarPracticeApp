import Foundation
import TabModel

/// Tunable sound parameters of the synthetic guitar.
public struct TabSynthConfig: Sendable, Hashable, Codable {
    /// Time for a normal note to decay by 60 dB, in seconds.
    public var decaySeconds: Double
    /// Decay time for palm-muted notes.
    public var palmMuteDecaySeconds: Double
    /// Fade-out when a note is stopped, in seconds.
    public var releaseSeconds: Double
    /// Excitation level of hammer-ons, pull-offs and legato slides relative to picked notes.
    public var legatoLevel: Double
    /// Fraction of the note length spent gliding at the end of a slide.
    public var slideFraction: Double
    /// Output gain applied to the mix.
    public var masterGain: Double
    /// Vibrato depth in cents (slight / wide) and rate in Hz.
    public var slightVibratoCents: Double
    public var wideVibratoCents: Double
    public var vibratoRate: Double
    /// Length of a dead (muted) note's noise burst, seconds.
    public var deadNoteSeconds: Double
    /// Velocity of picked and ghost notes (0...1).
    public var velocity: Double
    public var ghostVelocity: Double
    /// Excitation brightness (0...1, lowpass of the noise burst) for picked, palm-muted and legato notes.
    public var brightness: Double
    public var palmMuteBrightness: Double
    public var legatoBrightness: Double

    public init(decaySeconds: Double = 3, palmMuteDecaySeconds: Double = 0.18, releaseSeconds: Double = 0.01,
                legatoLevel: Double = 0.35, slideFraction: Double = 0.4, masterGain: Double = 0.5,
                slightVibratoCents: Double = 25, wideVibratoCents: Double = 60, vibratoRate: Double = 5.5,
                deadNoteSeconds: Double = 0.04, velocity: Double = 0.8, ghostVelocity: Double = 0.35,
                brightness: Double = 0.8, palmMuteBrightness: Double = 0.4, legatoBrightness: Double = 0.3) {
        self.decaySeconds = decaySeconds
        self.palmMuteDecaySeconds = palmMuteDecaySeconds
        self.releaseSeconds = releaseSeconds
        self.legatoLevel = legatoLevel
        self.slideFraction = slideFraction
        self.masterGain = masterGain
        self.slightVibratoCents = slightVibratoCents
        self.wideVibratoCents = wideVibratoCents
        self.vibratoRate = vibratoRate
        self.deadNoteSeconds = deadNoteSeconds
        self.velocity = velocity
        self.ghostVelocity = ghostVelocity
        self.brightness = brightness
        self.palmMuteBrightness = palmMuteBrightness
        self.legatoBrightness = legatoBrightness
    }
}

/// Plucked-string synthesizer (Karplus-Strong with fractional delay), deterministic for a given seed.
/// Offline renderer: allocates freely, so it must not run on the real-time audio thread.
public struct TabSynth: Sendable {
    public let config: TabSynthConfig
    public let sampleRate: Double

    public init(sampleRate: Double = 48_000, config: TabSynthConfig = TabSynthConfig()) {
        precondition(sampleRate >= 8_000 && sampleRate <= 192_000, "Unsupported sample rate")
        self.sampleRate = sampleRate
        self.config = config
    }

    /// Renders mono audio, `duration` seconds long (plus nothing: notes are cut at the end).
    public func render(_ notes: [PerformedNote], duration: Double, noiseLevel: Double = 0, seed: UInt64 = 1) -> [Float] {
        let length = max(0, Int((duration * sampleRate).rounded()))
        var output = [Float](repeating: 0, count: length)
        var random = SeededRandom(seed: seed)

        let sorted = notes.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        for (i, note) in sorted.enumerated() where note.time.isFinite && note.pitch.isFinite {
            // Let ring: not damped at the end of its duration. A later note on the same string always stops it.
            var stop = note.time + (note.letRing ? config.decaySeconds : max(note.duration, 0) + max(note.ringExtra, 0))
            if let next = sorted[(i + 1)...].first(where: { $0.string == note.string && $0.time > note.time }) {
                stop = min(stop, next.time)
            }
            renderNote(note, stop: stop, into: &output, random: &random)
        }

        if noiseLevel > 0 {
            for i in output.indices { output[i] += Float(noiseLevel * random.nextSigned()) }
        }
        for i in output.indices { output[i] = Self.softLimit(output[i]) }
        return output
    }

    /// Transparent below 0.9, smoothly saturating to ±1 above (chords never clip).
    static func softLimit(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.9 else { return x }
        let limited = 0.9 + 0.1 * Float(tanh(Double((a - 0.9) / 0.1)))
        return x < 0 ? -limited : limited
    }

    // MARK: - One string

    private func renderNote(_ note: PerformedNote, stop: Double, into output: inout [Float], random: inout SeededRandom) {
        let start = Int((note.time * sampleRate).rounded())
        guard start < output.count else { return }
        let end = min(output.count, Int(((stop + config.releaseSeconds) * sampleRate).rounded()))
        guard end > start else { return }

        let level = Float(note.velocity * config.masterGain * (note.isLegato ? config.legatoLevel : 1))
        if note.isDead {
            renderDeadNote(start: start, end: min(end, start + Int(config.deadNoteSeconds * sampleRate)), level: level, into: &output, random: &random)
            return
        }

        let baseFrequency = Self.frequency(midi: note.pitch)
        let minFrequency = baseFrequency * pow(2, -2) // room for slides/bends downwards
        let bufferSize = Int(sampleRate / max(minFrequency, 20)) + 4
        var delay = [Float](repeating: 0, count: bufferSize)

        // Excitation: band-limited noise burst one period long (a lowpass makes softer legato attacks).
        let period = max(2, Int(sampleRate / baseFrequency))
        var smoothed: Float = 0
        let brightness = Float(note.isLegato ? config.legatoBrightness : (note.isPalmMuted ? config.palmMuteBrightness : config.brightness))
        let burst = min(period, bufferSize)
        for i in 0..<burst {
            smoothed += brightness * (Float(random.nextSigned()) - smoothed)
            delay[i] = smoothed
        }
        // Zero-mean excitation: a string has no DC, and a DC offset would ring as long as the note.
        let mean = delay[0..<burst].reduce(0, +) / Float(burst)
        for i in 0..<burst { delay[i] -= mean }
        var writeIndex = min(period, bufferSize - 1)

        let decay = note.isPalmMuted ? config.palmMuteDecaySeconds : config.decaySeconds
        // Bend, slide and vibrato curves follow the written duration, even when the note rings longer.
        let noteLength = max(min(note.duration, stop - note.time), 1 / sampleRate)
        let releaseStart = Int((stop * sampleRate).rounded())
        let releaseLength = max(1, Int(config.releaseSeconds * sampleRate))
        var previous: Float = 0
        var allpassIn: Float = 0, allpassOut: Float = 0
        let isGliding = note.bend != nil || note.slideTo != nil || note.vibrato != nil

        for n in start..<end {
            let t = Double(n - start) / sampleRate
            let frequency = baseFrequency * pow(2, centsOffset(note, t: t, length: noteLength) / 1200)
            // Damping filter (1-s)·x[n] + s·x[n-1]: s = 0.5 (classic averaging) on low notes, lighter on high
            // notes, whose per-period losses would otherwise exceed the wanted decay. Its delay is s samples.
            let s = min(0.5, 100 / frequency)
            // Loop delay = integer delay line + first-order allpass fraction (lossless, unlike linear
            // interpolation, Jaffe & Smith) + damping filter.
            let wanted = min(max(sampleRate / frequency - s, 2.1), Double(bufferSize - 2))
            let y: Float
            if isGliding {
                // Pitch moving (bend, slide, vibrato): linear interpolation, which never clicks when the
                // integer delay changes (the allpass state would jump and sound like a pick attack).
                var readPosition = Double(writeIndex) - wanted
                if readPosition < 0 { readPosition += Double(bufferSize) }
                let i0 = Int(readPosition) % bufferSize
                let i1 = (i0 + 1) % bufferSize
                let frac = Float(readPosition - Double(Int(readPosition)))
                y = delay[i0] + frac * (delay[i1] - delay[i0])
            } else {
                let integerDelay = Int(wanted - 0.1)
                let fraction = wanted - Double(integerDelay)          // 0.1 ..< 1.1
                let eta = Float((1 - fraction) / (1 + fraction))
                let x = delay[(writeIndex - integerDelay + bufferSize) % bufferSize]
                y = eta * x + allpassIn - eta * allpassOut
                allpassIn = x
                allpassOut = y
            }

            // Loop gain for the wanted T60 at the fundamental, divided by the damping filter's loss there.
            let omega = 2 * Double.pi * frequency / sampleRate
            let dampingLoss = max(((1 - s) * (1 - s) + s * s + 2 * s * (1 - s) * cos(omega)).squareRoot(), 0.5)
            let gain = Float(min(pow(10, -3 / (decay * frequency)) / dampingLoss, 0.9999))

            let filtered = gain * (Float(1 - s) * y + Float(s) * previous)
            previous = y
            delay[writeIndex] = filtered
            writeIndex = (writeIndex + 1) % bufferSize

            var envelope: Float = 1
            if n >= releaseStart {
                envelope = max(0, 1 - Float(n - releaseStart) / Float(releaseLength))
            }
            output[n] += level * y * envelope * 2
        }
    }

    private func renderDeadNote(start: Int, end: Int, level: Float, into output: inout [Float], random: inout SeededRandom) {
        guard end > start else { return }
        var lowpassed: Float = 0
        for n in start..<end {
            let envelope = 1 - Float(n - start) / Float(end - start)
            lowpassed += 0.2 * (Float(random.nextSigned()) - lowpassed)
            output[n] += level * lowpassed * envelope
        }
    }

    /// Pitch deviation in cents at time `t` into the note: bend curve, slide glide and vibrato.
    func centsOffset(_ note: PerformedNote, t: Double, length: Double) -> Double {
        var cents = 0.0
        let x = min(max(t / length, 0), 1)
        if let bend = note.bend, let first = bend.points.first {
            cents += Self.interpolate(bend.points, at: x, default: Double(first.cents))
        }
        if let target = note.slideTo {
            let glideStart = 1 - config.slideFraction
            if x > glideStart {
                cents += (target - note.pitch) * 100 * (x - glideStart) / config.slideFraction
            }
        }
        if let vibrato = note.vibrato {
            let depth = vibrato == .wide ? config.wideVibratoCents : config.slightVibratoCents
            cents += depth * sin(2 * Double.pi * config.vibratoRate * t)
        }
        return cents
    }

    private static func interpolate(_ points: [Bend.Point], at x: Double, default value: Double) -> Double {
        guard let first = points.first, let last = points.last else { return value }
        if x <= first.position { return Double(first.cents) }
        if x >= last.position { return Double(last.cents) }
        for (a, b) in zip(points, points.dropFirst()) where x >= a.position && x <= b.position {
            let span = b.position - a.position
            let f = span > 0 ? (x - a.position) / span : 1
            return Double(a.cents) + f * Double(b.cents - a.cents)
        }
        return Double(last.cents)
    }

    public static func frequency(midi: Double) -> Double {
        440 * pow(2, (midi - 69) / 12)
    }
}

/// SplitMix64: small, fast, deterministic on every platform.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in -1...1.
    mutating func nextSigned() -> Double {
        Double(next() >> 11) / Double(1 << 52) - 1
    }
}

extension TabSynthConfig {
    /// Values from an editable file, clamped to safe ranges.
    public func validated() -> TabSynthConfig {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double {
            v.isFinite ? min(max(v, lo), hi) : fallback
        }
        let d = TabSynthConfig()
        var c = self
        c.decaySeconds = clamp(decaySeconds, 0.05, 20, d.decaySeconds)
        c.palmMuteDecaySeconds = clamp(palmMuteDecaySeconds, 0.01, 5, d.palmMuteDecaySeconds)
        c.releaseSeconds = clamp(releaseSeconds, 0.001, 1, d.releaseSeconds)
        c.legatoLevel = clamp(legatoLevel, 0, 1, d.legatoLevel)
        c.slideFraction = clamp(slideFraction, 0.01, 1, d.slideFraction)
        c.masterGain = clamp(masterGain, 0, 2, d.masterGain)
        c.slightVibratoCents = clamp(slightVibratoCents, 0, 200, d.slightVibratoCents)
        c.wideVibratoCents = clamp(wideVibratoCents, 0, 300, d.wideVibratoCents)
        c.vibratoRate = clamp(vibratoRate, 0.1, 20, d.vibratoRate)
        c.deadNoteSeconds = clamp(deadNoteSeconds, 0.001, 0.5, d.deadNoteSeconds)
        c.velocity = clamp(velocity, 0, 1, d.velocity)
        c.ghostVelocity = clamp(ghostVelocity, 0, 1, d.ghostVelocity)
        c.brightness = clamp(brightness, 0.01, 1, d.brightness)
        c.palmMuteBrightness = clamp(palmMuteBrightness, 0.01, 1, d.palmMuteBrightness)
        c.legatoBrightness = clamp(legatoBrightness, 0.01, 1, d.legatoBrightness)
        return c
    }
}
