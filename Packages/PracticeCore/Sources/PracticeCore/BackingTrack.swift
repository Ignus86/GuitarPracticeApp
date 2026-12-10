import TabModel
import Timeline

/// An audio backing track (MP3, M4A, WAV...) attached to a song, with its manual alignment to the tab.
///
/// Alignment model: tab time `t` (seconds from the start of bar 1 at 100% speed, repeats played as written)
/// is heard at audio time `offset + rate * t`.
/// - `offset`: where bar 1 starts in the audio file (negative if the audio starts after bar 1).
/// - `rate`: audio seconds per tab second; 1 when the recording has exactly the tempo of the file, 1.02 when
///   the recording is 2% slower. A constant tempo is assumed (recordings that drift cannot be followed).
public struct BackingTrack: Sendable, Hashable, Codable {
    /// Name of the imported file, for display.
    public var fileName: String
    /// Length of the audio, seconds (0 when unknown).
    public var duration: Double
    public var offset: Double
    public var rate: Double

    public static let rateRange = 0.8...1.25
    public static let offsetRange = -600.0...3600.0

    public init(fileName: String, duration: Double = 0, offset: Double = 0, rate: Double = 1) {
        self.fileName = fileName
        self.duration = duration.isFinite ? max(duration, 0) : 0
        self.offset = offset
        self.rate = rate
        self = validated()
    }

    /// Values clamped to the accepted ranges (also for data from older or damaged files).
    public func validated() -> BackingTrack {
        var copy = self
        copy.offset = offset.isFinite ? min(max(offset, Self.offsetRange.lowerBound), Self.offsetRange.upperBound) : 0
        copy.rate = rate.isFinite ? min(max(rate, Self.rateRange.lowerBound), Self.rateRange.upperBound) : 1
        return copy
    }

    /// Audio time at which tab time `tabTime` is heard.
    public func audioTime(atTabTime tabTime: Double) -> Double { offset + rate * tabTime }

    /// Two-point alignment: bar 1 at `offset` and a later bar, `barTabTime` seconds into the tab, heard at
    /// `barAudioTime`. Returns nil if the two points are too close or the rate is out of range.
    public static func rate(offset: Double, barTabTime: Double, barAudioTime: Double) -> Double? {
        guard barTabTime >= 1, barAudioTime.isFinite, offset.isFinite else { return nil }
        let rate = (barAudioTime - offset) / barTabTime
        return rateRange.contains(rate) ? rate : nil
    }
}

/// A contiguous stretch of the recording used by a pass.
public struct BackingPiece: Sendable, Hashable {
    /// Audio time (seconds into the file) where the piece starts; negative = silence before the file.
    public var audioStart: Double
    /// Output seconds (at the practised speed).
    public var outputDuration: Double

    public init(audioStart: Double, outputDuration: Double) {
        self.audioStart = audioStart
        self.outputDuration = outputDuration
    }
}

/// Where the backing track must be played for a phrase take.
public struct BackingSegment: Sendable, Hashable {
    /// Audio time of the first sample of the count-in lead (the music just before the phrase).
    public var audioStart: Double
    /// Audio seconds consumed per output second (backing `rate` × practice speed): 0.5 plays at half speed.
    public var stretch: Double
    /// Output seconds before the phrase (the count-in), heard once per take.
    public var leadDuration: Double
    /// The pass, as pieces of the recording played one after the other. Usually one piece; more when the
    /// phrase repeats bars in a different order from the whole song (a repeat that starts before the phrase).
    public var pieces: [BackingPiece]

    public init(audioStart: Double, stretch: Double, leadDuration: Double, pieces: [BackingPiece]) {
        self.audioStart = audioStart
        self.stretch = stretch
        self.leadDuration = leadDuration
        self.pieces = pieces
    }

    /// Single-piece segment: the pass follows the lead in the recording.
    public init(audioStart: Double, stretch: Double, leadDuration: Double, passDuration: Double) {
        self.init(audioStart: audioStart, stretch: stretch, leadDuration: leadDuration,
                  pieces: [BackingPiece(audioStart: audioStart + leadDuration * stretch, outputDuration: passDuration)])
    }

    /// Output seconds of one pass (repeated when looping).
    public var passDuration: Double { pieces.reduce(0) { $0 + $1.outputDuration } }
}

public enum BackingAlignment {
    private static func songTimeline(_ song: Song, trackIndex: Int) -> Timeline? {
        guard !song.masterBars.isEmpty else { return nil }
        return try? TimelineBuilder().build(song: song, trackIndex: trackIndex, bars: 0...(song.masterBars.count - 1), speed: 1)
    }

    /// Tab time (seconds at 100% speed from the start of bar 1, repeats expanded) at which written bar `bar`
    /// (0-based) is first played; nil if the bar does not exist or is never played.
    public static func tabTime(ofBar bar: Int, in song: Song, trackIndex: Int) -> Double? {
        guard song.masterBars.indices.contains(bar), let timeline = songTimeline(song, trackIndex: trackIndex) else { return nil }
        return timeline.bars.first { $0.barIndex == bar }?.startTime
    }

    /// The segment of the backing track for a phrase take.
    ///
    /// Each played bar of the phrase is matched, in order, with its next occurrence in the whole song (as the
    /// recording plays it). Every occurrence of the phrase's first bar is tried as the start and the one giving
    /// the fewest pieces (fewest jumps in the recording) wins; ties go to the earliest. Consecutive bars that are
    /// also consecutive in the recording form one piece.
    /// - Parameters:
    ///   - timeline: the phrase timeline at the practised speed (`PracticeSession.timeline`).
    ///   - countInDuration: `PracticeSession.countInDuration` (0 for "Ascolta").
    /// - Returns: nil if the phrase's first bar is never played in the song.
    public static func segment(for track: BackingTrack, song: Song, trackIndex: Int, timeline: Timeline,
                               countInDuration: Double) -> BackingSegment? {
        guard let first = timeline.bars.first, let whole = songTimeline(song, trackIndex: trackIndex) else { return nil }
        let speed = timeline.speed > 0 ? timeline.speed : 1
        let stretch = track.rate * speed
        var best: [BackingPiece]?
        for start in whole.bars.indices where whole.bars[start].barIndex == first.barIndex {
            guard let pieces = pieces(for: track, whole: whole, phrase: timeline, from: start, stretch: stretch) else { continue }
            if best == nil || pieces.count < best!.count { best = pieces }
            if pieces.count == 1 { break }
        }
        guard let pieces = best, !pieces.isEmpty else { return nil }
        let lead = max(countInDuration, 0)
        return BackingSegment(audioStart: pieces[0].audioStart - lead * stretch, stretch: stretch, leadDuration: lead, pieces: pieces)
    }

    private static func pieces(for track: BackingTrack, whole: Timeline, phrase timeline: Timeline, from start: Int,
                               stretch: Double) -> [BackingPiece]? {
        var next = start
        var pieces: [BackingPiece] = []
        for bar in timeline.bars {
            let audio: Double
            if let match = whole.bars[next...].firstIndex(where: { $0.barIndex == bar.barIndex }) {
                audio = track.audioTime(atTabTime: whole.bars[match].startTime)
                next = match + 1
            } else if let last = pieces.last {
                audio = last.audioStart + last.outputDuration * stretch          // not found: keep going
            } else {
                return nil
            }
            if let last = pieces.last, abs(last.audioStart + last.outputDuration * stretch - audio) < 1e-6 {
                pieces[pieces.count - 1].outputDuration += bar.duration
            } else {
                pieces.append(BackingPiece(audioStart: audio, outputDuration: bar.duration))
            }
        }
        return pieces
    }
}
