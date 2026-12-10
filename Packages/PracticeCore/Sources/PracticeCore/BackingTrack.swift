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

/// Where the backing track must be played for a phrase take.
public struct BackingSegment: Sendable, Hashable {
    /// Audio time (seconds into the file) of the first sample to play: the count-in lead, then the phrase.
    /// Negative values mean silence before the audio starts.
    public var audioStart: Double
    /// Audio seconds consumed per output second (backing `rate` × practice speed): 0.5 plays at half speed.
    public var stretch: Double
    /// Output seconds before the phrase (the count-in), heard once per take.
    public var leadDuration: Double
    /// Output seconds of one pass of the phrase (repeated when looping).
    public var passDuration: Double

    public init(audioStart: Double, stretch: Double, leadDuration: Double, passDuration: Double) {
        self.audioStart = audioStart
        self.stretch = stretch
        self.leadDuration = leadDuration
        self.passDuration = passDuration
    }

    /// Audio seconds covered (lead + one pass).
    public var audioDuration: Double { (leadDuration + passDuration) * stretch }
}

public enum BackingAlignment {
    /// Tab time (seconds at 100% speed from the start of bar 1, repeats expanded) at which written bar `bar`
    /// (0-based) is first played; nil if the bar does not exist or is never played.
    public static func tabTime(ofBar bar: Int, in song: Song, trackIndex: Int) -> Double? {
        guard !song.masterBars.isEmpty, song.masterBars.indices.contains(bar),
              let timeline = try? TimelineBuilder().build(song: song, trackIndex: trackIndex,
                                                          bars: 0...(song.masterBars.count - 1), speed: 1)
        else { return nil }
        return timeline.bars.first { $0.barIndex == bar }?.startTime
    }

    /// The segment of the backing track for a phrase take.
    /// - Parameters:
    ///   - phraseTabTime: `tabTime(ofBar: phrase.firstBar ...)`.
    ///   - timeline: the phrase timeline at the practised speed (`PracticeSession.timeline`).
    ///   - countInDuration: `PracticeSession.countInDuration` (0 for "Ascolta").
    public static func segment(for track: BackingTrack, phraseTabTime: Double, timeline: Timeline,
                               countInDuration: Double) -> BackingSegment {
        let speed = timeline.speed > 0 ? timeline.speed : 1
        let stretch = track.rate * speed
        let lead = max(countInDuration, 0)
        return BackingSegment(audioStart: track.audioTime(atTabTime: phraseTabTime) - lead * stretch,
                              stretch: stretch, leadDuration: lead, passDuration: timeline.duration)
    }
}
