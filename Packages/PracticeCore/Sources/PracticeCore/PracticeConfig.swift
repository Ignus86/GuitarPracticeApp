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
        c.pitch = pitch.validated()
        c.scoring = scoring.validated()
        c.countInBars = min(max(countInBars, 0), 4)
        c.liveMargin = liveMargin.isFinite ? min(max(liveMargin, 0), 0.5) : 0.02
        return c
    }

    /// How long after a note the detector reports it (picked notes are confirmed after their pitch window).
    public var detectorDelay: Double {
        let p = pitch.validated()
        return p.pitchEnd + p.pitchWindow / 2 + p.hop
    }

    private enum CodingKeys: String, CodingKey { case timeline, pitch, scoring, synth, countInBars, liveMargin }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PracticeConfig()
        timeline = try c.decodeIfPresent(TimelineConfig.self, forKey: .timeline) ?? d.timeline
        pitch = try Self.partial(c, .pitch, default: d.pitch)
        scoring = try Self.partial(c, .scoring, default: d.scoring)
        synth = try Self.partial(c, .synth, default: d.synth)
        countInBars = try c.decodeIfPresent(Int.self, forKey: .countInBars) ?? d.countInBars
        liveMargin = try c.decodeIfPresent(Double.self, forKey: .liveMargin) ?? d.liveMargin
    }

    /// Decodes a nested config where only some keys may be present: missing keys keep the defaults.
    private static func partial<T: Codable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys, default value: T) throws -> T {
        guard c.contains(key) else { return value }
        let provided = try c.decode(JSONValue.self, forKey: key)
        let defaults = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        let merged = defaults.merging(provided)
        return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(merged))
    }

    /// Loads the configuration JSON; any problem falls back to the defaults for the affected part.
    public static func load(from data: Data) -> PracticeConfig {
        ((try? JSONDecoder().decode(PracticeConfig.self, from: data)) ?? PracticeConfig()).validated()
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
