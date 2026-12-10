/// Every tunable threshold of the detection (part of the app's single configuration file).
/// Times are in seconds so the same values work at 44.1 and 48 kHz.
public struct PitchDSPConfig: Sendable, Hashable, Codable {
    // Range
    /// Lowest detectable frequency (Hz); low E is ~82 Hz, lower for drop tunings.
    public var minFrequency: Double
    /// Highest detectable frequency (Hz); 24th fret of high E is ~1319 Hz.
    public var maxFrequency: Double
    /// Estimates slightly outside the range are still accepted (ratio, e.g. 0.03 = 3%).
    public var rangeMargin: Double

    // Pitch (MPM)
    /// Analysis window for pitch, seconds (raised to ≥ 2 periods of `minFrequency`).
    public var pitchWindow: Double
    /// MPM peak threshold: first NSDF peak above `k` × highest peak.
    public var mpmK: Double
    /// Minimum NSDF clarity (0...1) for a pitch estimate to be trusted.
    public var clarityThreshold: Double

    // Onsets
    public var onsetWindow: Double
    /// Hop between analysis frames, seconds.
    public var hop: Double
    /// Flux must exceed `onsetMultiplier` × recent mean flux + `onsetDelta`.
    public var onsetMultiplier: Double
    public var onsetDelta: Double
    /// Seconds of flux history for the adaptive threshold.
    public var onsetHistory: Double
    /// Minimum time between two attacks.
    public var minInterOnset: Double
    /// Frames quieter than this (dBFS RMS) are silence: no onset, no pitch.
    public var silenceDB: Double
    /// Frequency band used by the spectral flux (Hz).
    public var fluxLowFrequency: Double
    public var fluxHighFrequency: Double
    /// Log compression of magnitudes: log(1 + γ|X|).
    public var fluxCompression: Double
    /// An attack must raise the high-frequency (pick transient) energy by this factor,
    /// measured `energyAfter` after vs `energyBefore` before it. Vibrato, damping and hammer-ons don't.
    public var onsetEnergyRise: Double
    public var energyBefore: Double
    public var energyAfter: Double
    /// Onset time refinement: block length (s), number of baseline blocks, and the minimum
    /// energy jump to trust the refined time (otherwise the flux frame time is used).
    public var refineBlock: Double
    public var refineBaselineBlocks: Int
    public var refineMinRatio: Double

    // Note segmentation
    /// The note pitch is the median of estimates between these two times after the attack
    /// (start ≥ half the pitch window, so frames don't include the previous note).
    public var pitchStart: Double
    public var pitchEnd: Double
    /// A new pitch this far (semitones) from the current note, stable for `pitchChangeStable`, is a new note.
    public var pitchChangeSemitones: Double
    public var pitchChangeStable: Double
    /// Frames within this distance (semitones) of each other count as the same stable pitch.
    public var stableTolerance: Double
    /// Frames this close (semitones) to the current note confirm it.
    public var sameNoteTolerance: Double
    /// A change preceded by at least this many frames of intermediate pitch is a glide (bend/slide), not a new note.
    public var glideFrames: Int
    /// Common-period correction: relative tolerance for "period is an integer multiple" (0.03 = 3%).
    public var commonPeriodTolerance: Double
    /// Overlapping-note rule: minimum interval (semitones) between the ringing note and the new pitch.
    public var overlapMinInterval: Double
    /// A legato jump of exactly an octave must be stable this long (octave errors are short).
    public var octaveChangeStable: Double
    /// After this long in silence the current pitch is forgotten (short dips keep it).
    public var pitchHold: Double

    public init(
        minFrequency: Double = 70, maxFrequency: Double = 1400, rangeMargin: Double = 0.03,
        pitchWindow: Double = 0.040, mpmK: Double = 0.9, clarityThreshold: Double = 0.8,
        onsetWindow: Double = 0.021, hop: Double = 0.005,
        onsetMultiplier: Double = 1.5, onsetDelta: Double = 0.2, onsetHistory: Double = 0.1,
        minInterOnset: Double = 0.04, silenceDB: Double = -60,
        fluxLowFrequency: Double = 50, fluxHighFrequency: Double = 4000, fluxCompression: Double = 10_000,
        onsetEnergyRise: Double = 2, energyBefore: Double = 0.02, energyAfter: Double = 0.01,
        refineBlock: Double = 0.0007, refineBaselineBlocks: Int = 4, refineMinRatio: Double = 3,
        pitchStart: Double = 0.025, pitchEnd: Double = 0.07,
        pitchChangeSemitones: Double = 0.8, pitchChangeStable: Double = 0.03,
        stableTolerance: Double = 0.5, sameNoteTolerance: Double = 0.35,
        glideFrames: Int = 3, pitchHold: Double = 0.15, octaveChangeStable: Double = 0.08,
        overlapMinInterval: Double = 5, commonPeriodTolerance: Double = 0.03
    ) {
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
        self.rangeMargin = rangeMargin
        self.pitchWindow = pitchWindow
        self.mpmK = mpmK
        self.clarityThreshold = clarityThreshold
        self.onsetWindow = onsetWindow
        self.hop = hop
        self.onsetMultiplier = onsetMultiplier
        self.onsetDelta = onsetDelta
        self.onsetHistory = onsetHistory
        self.minInterOnset = minInterOnset
        self.silenceDB = silenceDB
        self.fluxLowFrequency = fluxLowFrequency
        self.fluxHighFrequency = fluxHighFrequency
        self.fluxCompression = fluxCompression
        self.onsetEnergyRise = onsetEnergyRise
        self.energyBefore = energyBefore
        self.energyAfter = energyAfter
        self.refineBlock = refineBlock
        self.refineBaselineBlocks = refineBaselineBlocks
        self.refineMinRatio = refineMinRatio
        self.pitchStart = pitchStart
        self.pitchEnd = pitchEnd
        self.pitchChangeSemitones = pitchChangeSemitones
        self.pitchChangeStable = pitchChangeStable
        self.stableTolerance = stableTolerance
        self.sameNoteTolerance = sameNoteTolerance
        self.glideFrames = glideFrames
        self.pitchHold = pitchHold
        self.octaveChangeStable = octaveChangeStable
        self.overlapMinInterval = overlapMinInterval
        self.commonPeriodTolerance = commonPeriodTolerance
    }

    /// Values from an editable file are clamped to safe ranges so nothing can trap or misbehave.
    public func validated() -> PitchDSPConfig {
        var c = self
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double {
            v.isFinite ? min(max(v, lo), hi) : fallback
        }
        c.minFrequency = clamp(minFrequency, 20, 1000, 70)
        c.maxFrequency = clamp(maxFrequency, c.minFrequency * 2, 5000, 1400)
        c.rangeMargin = clamp(rangeMargin, 0, 0.2, 0.03)
        c.pitchWindow = max(clamp(pitchWindow, 0.005, 0.2, 0.04), 2 / c.minFrequency)
        c.mpmK = clamp(mpmK, 0.5, 1, 0.9)
        c.clarityThreshold = clamp(clarityThreshold, 0, 1, 0.8)
        c.onsetWindow = clamp(onsetWindow, 0.005, 0.1, 0.021)
        c.hop = clamp(hop, 0.001, 0.05, 0.005)
        c.onsetMultiplier = clamp(onsetMultiplier, 0, 100, 1.5)
        c.onsetDelta = clamp(onsetDelta, 0, 100, 0.2)
        c.onsetHistory = clamp(onsetHistory, c.hop, 2, 0.1)
        c.minInterOnset = clamp(minInterOnset, 0, 1, 0.04)
        c.silenceDB = clamp(silenceDB, -150, 0, -60)
        c.fluxLowFrequency = clamp(fluxLowFrequency, 0, 10_000, 50)
        c.fluxHighFrequency = clamp(fluxHighFrequency, c.fluxLowFrequency + 100, 24_000, 4000)
        c.fluxCompression = clamp(fluxCompression, 1, 1e7, 10_000)
        c.onsetEnergyRise = clamp(onsetEnergyRise, 1, 100, 2)
        c.energyBefore = clamp(energyBefore, 0.002, 0.2, 0.02)
        c.energyAfter = clamp(energyAfter, 0.002, 0.1, 0.01)
        c.refineBlock = clamp(refineBlock, 0.0002, 0.01, 0.0007)
        c.refineBaselineBlocks = min(max(refineBaselineBlocks, 1), 32)
        c.refineMinRatio = clamp(refineMinRatio, 1, 1000, 3)
        c.pitchEnd = clamp(pitchEnd, 0.01, 0.5, 0.07)
        c.pitchStart = clamp(pitchStart, 0, c.pitchEnd - 0.005, 0.025)
        c.pitchChangeSemitones = clamp(pitchChangeSemitones, 0.2, 12, 0.8)
        c.pitchChangeStable = clamp(pitchChangeStable, c.hop, 0.5, 0.03)
        c.stableTolerance = clamp(stableTolerance, 0.05, 2, 0.5)
        c.sameNoteTolerance = clamp(sameNoteTolerance, 0.05, c.pitchChangeSemitones, 0.35)
        c.glideFrames = min(max(glideFrames, 1), 100)
        c.pitchHold = clamp(pitchHold, 0, 5, 0.15)
        c.octaveChangeStable = clamp(octaveChangeStable, c.pitchChangeStable, 1, 0.08)
        c.overlapMinInterval = clamp(overlapMinInterval, 1, 24, 5)
        c.commonPeriodTolerance = clamp(commonPeriodTolerance, 0.001, 0.2, 0.03)
        return c
    }
}
