/// Every scoring rule that can be tuned (part of the app's single configuration file).
public struct ScoringConfig: Sendable, Hashable, Codable {
    /// Half-width of the timing window per difficulty, seconds (easy ±150 ms, normal ±100 ms, hard ±60 ms).
    public var easyWindow: Double
    public var normalWindow: Double
    public var hardWindow: Double
    /// Central part of the window counted as "perfect" (0.4 = the middle 40% of the full width).
    public var perfectFraction: Double
    /// A bend counts when at least this many pitch samples (or a glide) reach the target during the note.
    public var bendTargetSamples: Int
    /// Extra time after a note's end in which the bend target may still be reached, seconds.
    public var bendGrace: Double
    /// A legato note with no detected event is still hit if a run of this many pitch samples enters its pitch in the window.
    public var legatoSamples: Int
    /// For an attack reported without pitch, the pitch track between these times after it is used instead
    /// (needs `unpitchedSamples` samples).
    public var unpitchedPitchStart: Double
    public var unpitchedPitchEnd: Double
    public var unpitchedSamples: Int
    /// A detected pitch one octave off counts as right if the pitch track shows the exact note within this time.
    public var octaveCheckSeconds: Double
    /// Events this long after the start of a note that is shown but not scored (chord, dead note) are absorbed
    /// instead of counting as extra notes.
    public var absorbSeconds: Double

    public init(easyWindow: Double = 0.150, normalWindow: Double = 0.100, hardWindow: Double = 0.060,
                perfectFraction: Double = 0.4, bendTargetSamples: Int = 2, bendGrace: Double = 0.03,
                legatoSamples: Int = 3, unpitchedPitchStart: Double = 0.02, unpitchedPitchEnd: Double = 0.1,
                unpitchedSamples: Int = 3, absorbSeconds: Double = 0.3, octaveCheckSeconds: Double = 0.2) {
        self.octaveCheckSeconds = octaveCheckSeconds
        self.easyWindow = easyWindow
        self.normalWindow = normalWindow
        self.hardWindow = hardWindow
        self.perfectFraction = perfectFraction
        self.bendTargetSamples = bendTargetSamples
        self.bendGrace = bendGrace
        self.legatoSamples = legatoSamples
        self.unpitchedPitchStart = unpitchedPitchStart
        self.unpitchedPitchEnd = unpitchedPitchEnd
        self.unpitchedSamples = unpitchedSamples
        self.absorbSeconds = absorbSeconds
    }

    public func window(for difficulty: Difficulty) -> Double {
        switch difficulty {
        case .easy: easyWindow
        case .normal: normalWindow
        case .hard: hardWindow
        }
    }

    /// Values from an editable file are clamped to safe ranges.
    public func validated() -> ScoringConfig {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double {
            v.isFinite ? min(max(v, lo), hi) : fallback
        }
        var c = self
        c.easyWindow = clamp(easyWindow, 0.005, 1, 0.15)
        c.normalWindow = clamp(normalWindow, 0.005, 1, 0.1)
        c.hardWindow = clamp(hardWindow, 0.005, 1, 0.06)
        c.perfectFraction = clamp(perfectFraction, 0, 1, 0.4)
        c.bendTargetSamples = min(max(bendTargetSamples, 1), 100)
        c.bendGrace = clamp(bendGrace, 0, 1, 0.03)
        c.legatoSamples = min(max(legatoSamples, 1), 100)
        c.unpitchedPitchStart = clamp(unpitchedPitchStart, 0, 0.5, 0.02)
        c.unpitchedPitchEnd = clamp(unpitchedPitchEnd, c.unpitchedPitchStart, 1, 0.1)
        c.unpitchedSamples = min(max(unpitchedSamples, 1), 100)
        c.absorbSeconds = clamp(absorbSeconds, 0, 5, 0.3)
        c.octaveCheckSeconds = clamp(octaveCheckSeconds, 0, 1, 0.2)
        return c
    }
}
