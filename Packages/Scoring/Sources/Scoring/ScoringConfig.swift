/// Every scoring rule that can be tuned (part of the app's single configuration file).
public struct ScoringConfig: Sendable, Hashable, Codable {
    /// Half-width of the timing window per difficulty, seconds (easy ±150 ms, normal ±100 ms, hard ±60 ms).
    public var easyWindow: Double
    public var normalWindow: Double
    public var hardWindow: Double
    /// Central part of the window counted as "perfect" (0.4 = the middle 40%).
    public var perfectFraction: Double
    /// A bend counts when at least this many pitch samples (or a glide) reach the target during the note.
    public var bendTargetSamples: Int
    /// Extra time after a note's end in which the bend target may still be reached, seconds.
    public var bendGrace: Double
    /// A legato note with no detected event is still hit if this many pitch samples show its pitch in the window.
    public var legatoSamples: Int
    /// For an attack reported without pitch, the pitch track between these times after it is used instead.
    public var unpitchedPitchStart: Double
    public var unpitchedPitchEnd: Double

    public init(easyWindow: Double = 0.150, normalWindow: Double = 0.100, hardWindow: Double = 0.060,
                perfectFraction: Double = 0.4, bendTargetSamples: Int = 2, bendGrace: Double = 0.03,
                legatoSamples: Int = 3, unpitchedPitchStart: Double = 0.02, unpitchedPitchEnd: Double = 0.1) {
        self.unpitchedPitchStart = unpitchedPitchStart
        self.unpitchedPitchEnd = unpitchedPitchEnd
        self.easyWindow = easyWindow
        self.normalWindow = normalWindow
        self.hardWindow = hardWindow
        self.perfectFraction = perfectFraction
        self.bendTargetSamples = bendTargetSamples
        self.bendGrace = bendGrace
        self.legatoSamples = legatoSamples
    }

    public func window(for difficulty: Difficulty) -> Double {
        let w: Double = switch difficulty {
        case .easy: easyWindow
        case .normal: normalWindow
        case .hard: hardWindow
        }
        return w.isFinite ? min(max(w, 0.005), 1) : 0.1
    }

    var safePerfectFraction: Double { perfectFraction.isFinite ? min(max(perfectFraction, 0), 1) : 0.4 }
}
