/// A fretted note on one string.
public struct Note: Sendable, Hashable, Codable {
    /// 1-based string number, 1 = highest-pitched string.
    public var string: Int
    public var fret: Int
    public var techniques: Techniques

    public init(string: Int, fret: Int, techniques: Techniques = Techniques()) {
        self.string = string
        self.fret = fret
        self.techniques = techniques
    }
}

/// Playing techniques attached to a note.
public struct Techniques: Sendable, Hashable, Codable {
    /// Tied to the previous note on the same string: no new attack.
    public var isTieDestination: Bool
    /// Hammer-on / pull-off starts from this note towards the next one on the same string.
    public var isHammerPullOrigin: Bool
    /// This note is reached by a hammer-on / pull-off (weak attack expected).
    public var isHammerPullDestination: Bool
    public var bend: Bend?
    public var slides: Set<Slide>
    public var isPalmMuted: Bool
    public var vibrato: Vibrato?
    public var isDeadNote: Bool
    public var isGhost: Bool
    public var harmonic: Harmonic?
    public var isLetRing: Bool

    public init(
        isTieDestination: Bool = false,
        isHammerPullOrigin: Bool = false,
        isHammerPullDestination: Bool = false,
        bend: Bend? = nil,
        slides: Set<Slide> = [],
        isPalmMuted: Bool = false,
        vibrato: Vibrato? = nil,
        isDeadNote: Bool = false,
        isGhost: Bool = false,
        harmonic: Harmonic? = nil,
        isLetRing: Bool = false
    ) {
        self.isTieDestination = isTieDestination
        self.isHammerPullOrigin = isHammerPullOrigin
        self.isHammerPullDestination = isHammerPullDestination
        self.bend = bend
        self.slides = slides
        self.isPalmMuted = isPalmMuted
        self.vibrato = vibrato
        self.isDeadNote = isDeadNote
        self.isGhost = isGhost
        self.harmonic = harmonic
        self.isLetRing = isLetRing
    }
}

/// Bend curve. Values in cents relative to the fretted pitch (100 = half step, 200 = full step).
public struct Bend: Sendable, Hashable, Codable {
    public struct Point: Sendable, Hashable, Codable {
        /// Position within the note duration, 0...1.
        public var position: Double
        public var cents: Int

        public init(position: Double, cents: Int) {
            self.position = position
            self.cents = cents
        }
    }

    public var points: [Point]

    public init(points: [Point]) {
        self.points = points.sorted { $0.position < $1.position }
    }

    /// Simple bend from `origin` to `destination` cents.
    public init(from origin: Int = 0, to destination: Int) {
        self.init(points: [Point(position: 0, cents: origin), Point(position: 1, cents: destination)])
    }

    public var originCents: Int { points.first?.cents ?? 0 }
    public var destinationCents: Int { points.last?.cents ?? 0 }
    public var maxCents: Int { points.map(\.cents).max() ?? 0 }
}

public enum Slide: String, Sendable, Hashable, Codable, CaseIterable {
    /// Slide to the next note, which is attacked again.
    case shift
    /// Slide to the next note, which is NOT attacked again.
    case legato
    case inFromBelow
    case inFromAbove
    case outDownwards
    case outUpwards
}

public enum Vibrato: String, Sendable, Hashable, Codable {
    case slight, wide
}

public enum Harmonic: String, Sendable, Hashable, Codable {
    case natural, artificial, pinch, tapped, semi, feedback
}
