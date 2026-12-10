import Scoring
import TabModel
import Timeline

/// How a note is coloured (spec: green = in time, yellow = right note slightly early/late, red = wrong or missed).
public enum NoteState: String, Sendable, Hashable {
    /// Not played yet / not judged yet.
    case upcoming
    case hit, early, late
    case wrong, missed
    /// Shown but not scored (chords, dead, ghost, harmonics).
    case skipped

    public init(_ outcome: NoteOutcome?) {
        switch outcome {
        case .perfect: self = .hit
        case .early: self = .early
        case .late: self = .late
        case .wrong: self = .wrong
        case .missed: self = .missed
        case .pending, .none: self = .upcoming
        }
    }
}

/// A note ready to draw: horizontal position in seconds, string row, label and colour state.
public struct LaidOutNote: Sendable, Hashable, Identifiable {
    public var id: Int
    /// Seconds from the phrase start (x = (time − now) × pixels per second + now-line position).
    public var time: Double
    public var duration: Double
    /// 0 = top row = string 1 (highest), as in a tablature.
    public var row: Int
    /// Fret number with technique marks, e.g. "12b", "7h", "(5)", "x".
    public var label: String
    public var state: NoteState
    /// Tie continuation: drawn lighter, in parentheses.
    public var isTied: Bool
}

public struct LaidOutBar: Sendable, Hashable {
    public var time: Double
    /// Written bar number, 1-based, as shown above the staff.
    public var number: Int
}

/// Pure layout of a phrase for the scrolling tablature.
public struct TabLayout: Sendable {
    public let notes: [LaidOutNote]
    public let bars: [LaidOutBar]
    public let beats: [Double]
    public let duration: Double
    public let stringCount: Int

    /// - Parameter outcomes: latest outcome by `ExpectedNote.id` (live or final results); tie continuations
    ///   take the colour of the note they continue.
    public init(timeline: Timeline, stringCount: Int, outcomes: [Int: NoteOutcome] = [:]) {
        self.stringCount = max(stringCount, 1)
        duration = timeline.duration
        bars = timeline.bars.map { LaidOutBar(time: $0.startTime, number: $0.barIndex + 1) }
        beats = timeline.clicks.map(\.time)
        notes = timeline.notes.map { note in
            let state: NoteState
            if note.skipReason != nil {                       // also continuations of a skipped note
                state = .skipped
            } else {
                state = NoteState(outcomes[note.tiedFrom ?? note.id])
            }
            return LaidOutNote(id: note.id, time: note.time, duration: note.duration, row: max(0, note.string - 1),
                               label: Self.label(note), state: state, isTied: note.isTieContinuation)
        }
    }

    /// Fret text with the usual tab marks.
    static func label(_ note: ExpectedNote) -> String {
        let t = note.techniques
        if t.isDeadNote { return "x" }
        var text = "\(note.fret)"
        if t.harmonic != nil { text = "<\(text)>" }
        if t.isGhost || note.isTieContinuation { text = "(\(text))" }
        if t.bend != nil { text += "b" }
        if t.isHammerPullOrigin { text += "h" }
        if t.slides.contains(.legato) || t.slides.contains(.shift) { text += "/" }
        if t.vibrato != nil { text += "~" }
        return text
    }

    /// Notes whose label (drawn at `time`) can be on screen between `start` and `end`; `margin` seconds
    /// of slack on the left for the label width. Notes are sorted by time, so this is a binary search.
    public func notes(from start: Double, to end: Double, margin: Double = 0.5) -> ArraySlice<LaidOutNote> {
        var lo = 0, hi = notes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if notes[mid].time < start - margin { lo = mid + 1 } else { hi = mid }
        }
        var last = lo
        while last < notes.count && notes[last].time <= end { last += 1 }
        return notes[lo..<last]
    }
}
