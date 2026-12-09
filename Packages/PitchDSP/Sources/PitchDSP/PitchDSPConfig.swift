/// Every tunable threshold of the detection (part of the app's single configuration file).
/// Times are in seconds so the same values work at 44.1 and 48 kHz.
public struct PitchDSPConfig: Sendable, Hashable, Codable {
    // Range
    /// Lowest detectable frequency (Hz); low E is ~82 Hz, lower for drop tunings.
    public var minFrequency: Double
    /// Highest detectable frequency (Hz); 24th fret of high E is ~1319 Hz.
    public var maxFrequency: Double

    // Pitch (MPM)
    /// Analysis window for pitch, seconds (≥ 2 periods of the lowest note).
    public var pitchWindow: Double
    /// MPM peak threshold: first NSDF peak above `k` × highest peak.
    public var mpmK: Double
    /// Minimum NSDF clarity (0...1) for a pitch estimate to be trusted.
    public var clarityThreshold: Double

    // Onsets (spectral flux)
    public var onsetWindow: Double
    /// Hop between analysis frames, seconds.
    public var hop: Double
    /// Flux must exceed `onsetMultiplier` × recent mean flux + `onsetDelta`.
    public var onsetMultiplier: Double
    public var onsetDelta: Double
    /// Seconds of flux history for the adaptive threshold.
    public var onsetHistory: Double
    /// Minimum time between two onsets.
    public var minInterOnset: Double
    /// Frames quieter than this (dBFS RMS) are silence: no onset, no pitch.
    public var silenceDB: Double
    /// An attack must raise the energy by this factor (10 ms after vs 20 ms before), so vibrato,
    /// damping and hammer-ons are not attacks.
    public var onsetEnergyRise: Double
    /// Frequency band used by the spectral flux (Hz).
    public var fluxLowFrequency: Double
    public var fluxHighFrequency: Double

    // Note segmentation
    /// The note pitch is the median of estimates between these two times after the onset.
    public var pitchStart: Double
    public var pitchEnd: Double
    /// A stable pitch this far (semitones) from the current note, without an onset, is a new legato note.
    public var pitchChangeSemitones: Double
    /// How long the new pitch must be stable.
    public var pitchChangeStable: Double

    public init(
        minFrequency: Double = 70, maxFrequency: Double = 1400,
        pitchWindow: Double = 0.040, mpmK: Double = 0.9, clarityThreshold: Double = 0.8,
        onsetWindow: Double = 0.021, hop: Double = 0.005,
        onsetMultiplier: Double = 1.5, onsetDelta: Double = 0.2, onsetHistory: Double = 0.1,
        minInterOnset: Double = 0.05, silenceDB: Double = -60,
        onsetEnergyRise: Double = 2, fluxLowFrequency: Double = 50, fluxHighFrequency: Double = 4000,
        pitchStart: Double = 0.015, pitchEnd: Double = 0.07,
        pitchChangeSemitones: Double = 0.8, pitchChangeStable: Double = 0.04
    ) {
        self.onsetEnergyRise = onsetEnergyRise
        self.fluxLowFrequency = fluxLowFrequency
        self.fluxHighFrequency = fluxHighFrequency
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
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
        self.pitchStart = pitchStart
        self.pitchEnd = pitchEnd
        self.pitchChangeSemitones = pitchChangeSemitones
        self.pitchChangeStable = pitchChangeStable
    }
}
