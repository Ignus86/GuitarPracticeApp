import Foundation
import PitchDSP
import Scoring
import TabSynth
import Timeline

/// The single tunable-thresholds file of the app (`Config/PracticeConfig.json`): every module's settings in
/// one place. Missing keys take their default, so the file can list only what is being tuned.
public struct PracticeConfig: Sendable, Hashable, Codable {
    public var timeline: TimelineConfig
    public var pitch: PitchDSPConfig
    public var scoring: ScoringConfig
    public var synth: TabSynthConfig
    /// Bars of count-in before each take.
    public var countInBars: Int
    /// Extra safety margin for live judging, seconds (added to the detector's reporting delay).
    public var liveMargin: Double

    public init(timeline: TimelineConfig = TimelineConfig(), pitch: PitchDSPConfig = PitchDSPConfig(),
                scoring: ScoringConfig = ScoringConfig(), synth: TabSynthConfig = TabSynthConfig(),
                countInBars: Int = 1, liveMargin: Double = 0.02) {
        self.timeline = timeline
        self.pitch = pitch
        self.scoring = scoring
        self.synth = synth
        self.countInBars = countInBars
        self.liveMargin = liveMargin
    }

    /// Values from the editable file, clamped to safe ranges.
    public func validated() -> PracticeConfig {
        var c = self
        c.timeline = timeline.validated()
        c.synth = synth.validated()
        c.pitch = pitch.validated()
        c.scoring = scoring.validated()
        c.countInBars = min(max(countInBars, 0), 4)
        c.liveMargin = liveMargin.isFinite ? min(max(liveMargin, 0), 0.5) : 0.02
        return c
    }

    /// How long after a note the detector reports it (picked notes are confirmed after their pitch window).
    /// Used for live judging.
    public var detectorDelay: Double {
        let p = pitch.validated()
        return p.pitchEnd + p.pitchWindow / 2 + p.hop
    }

    /// Worst-case time after the end of a pass before every decision about it can be final: legato octave
    /// changes, unpitched attacks and octave checks look further ahead than picked notes.
    public var settleDelay: Double {
        let p = pitch.validated(), s = scoring.validated()
        return max(detectorDelay, p.octaveChangeStable + p.pitchWindow + p.hop, s.unpitchedPitchEnd, s.octaveCheckSeconds) + liveMargin
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case timeline, pitch, scoring, synth, countInBars, liveMargin }

    public init(from decoder: any Decoder) throws {
        let tree = try JSONValue(from: decoder)
        var warnings: [String] = []
        self = Self.decode(tree, warnings: &warnings)
    }

    /// Loads the configuration JSON. Each section falls back to its defaults on its own, so one bad value
    /// never discards the rest of the tuning; problems are returned as human-readable warnings.
    public static func load(from data: Data) -> (config: PracticeConfig, warnings: [String]) {
        var warnings: [String] = []
        guard let tree = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return (PracticeConfig().validated(), ["Configuration file is not valid JSON: defaults used."])
        }
        return (decode(tree, warnings: &warnings).validated(), warnings)
    }

    private static func decode(_ tree: JSONValue, warnings: inout [String]) -> PracticeConfig {
        let d = PracticeConfig()
        guard case .object(let root) = tree else {
            warnings.append("Configuration root is not an object: defaults used.")
            return d
        }
        let known = Set(CodingKeys.allCases.map(\.rawValue))
        for key in root.keys.sorted() where !known.contains(key) { warnings.append("Unknown key '\(key)' ignored.") }

        func section<T: Codable>(_ key: CodingKeys, _ value: T) -> T {
            guard let provided = root[key.rawValue] else { return value }
            do {
                let defaults = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
                if case .object(let given) = provided, case .object(let base) = defaults {
                    for k in given.keys.sorted() where base[k] == nil { warnings.append("Unknown key '\(key.rawValue).\(k)' ignored.") }
                }
                return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(defaults.merging(provided)))
            } catch {
                warnings.append("Section '\(key.rawValue)' has an invalid value: its defaults are used.")
                return value
            }
        }
        var c = d
        c.timeline = section(.timeline, d.timeline)
        c.pitch = section(.pitch, d.pitch)
        c.scoring = section(.scoring, d.scoring)
        c.synth = section(.synth, d.synth)
        c.countInBars = section(.countInBars, d.countInBars)
        c.liveMargin = section(.liveMargin, d.liveMargin)
        return c
    }
}

/// Minimal JSON tree used to merge a partial file over the defaults.
enum JSONValue: Codable, Hashable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    func merging(_ other: JSONValue) -> JSONValue {
        guard case .object(var base) = self, case .object(let over) = other else { return other }
        for (k, v) in over { base[k] = base[k].map { $0.merging(v) } ?? v }
        return .object(base)
    }
}
