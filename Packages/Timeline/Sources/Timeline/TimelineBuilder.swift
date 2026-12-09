import TabModel

/// Builds a `Timeline` from a song, a track, a range of written bars and a speed factor.
public struct TimelineBuilder: Sendable {
    /// Accepted speed factors (the UI offers 40%...120%).
    public static let speedRange = 0.1...4.0
    /// Hard cap on played bars, against corrupt repeat structures.
    public static let maxPlayedBars = 20_000

    public init() {}

    /// - Parameters:
    ///   - bars: written bar indices (0-based, inclusive). Repeats are expanded only inside this range.
    ///   - speed: tempo multiplier (0.5 = half speed).
    public func build(song: Song, trackIndex: Int, bars range: ClosedRange<Int>, speed: Double = 1) throws(TimelineError) -> Timeline {
        guard song.tracks.indices.contains(trackIndex) else { throw .invalidTrack }
        let track = song.tracks[trackIndex]
        guard song.masterBars.indices.contains(range.lowerBound), song.masterBars.indices.contains(range.upperBound),
              track.bars.count == song.masterBars.count
        else { throw .invalidBarRange }
        guard speed.isFinite, Self.speedRange.contains(speed) else { throw .invalidSpeed }

        let order = try PlaybackOrder.expand(song.masterBars, range: range, limit: Self.maxPlayedBars)
        let tempoMap = TempoMap(changes: song.tempoChanges)

        var state = NoteState()
        var barTimings: [BarTiming] = []
        var clicks: [Click] = []
        var time = 0.0

        for (playedIndex, barIndex) in order.enumerated() {
            let masterBar = song.masterBars[barIndex]
            let clock = BarClock(
                length: masterBar.timeSignature.barLength,
                segments: tempoMap.segments(inBar: barIndex, length: masterBar.timeSignature.barLength),
                speed: speed,
                feel: masterBar.tripletFeel
            )
            let barDuration = clock.seconds(at: clock.length, swung: false)
            barTimings.append(BarTiming(
                barIndex: barIndex, startTime: time, duration: barDuration,
                timeSignature: masterBar.timeSignature, tempo: clock.segments[0].bpm * speed
            ))

            let beatUnit = Fraction(1, masterBar.timeSignature.denominator)
            for beat in 0..<masterBar.timeSignature.numerator {
                let offset = beatUnit * Fraction(beat)
                clicks.append(Click(time: time + clock.seconds(at: offset, swung: false), isDownbeat: beat == 0, playedBarIndex: playedIndex))
            }

            for (voiceIndex, voice) in track.bars[barIndex].voices.enumerated() {
                var position = Fraction.zero
                for beat in voice.beats {
                    let end = position + beat.duration.wholeNotes
                    let start = time + clock.seconds(at: position, swung: true)
                    let stop = time + clock.seconds(at: end, swung: true)
                    for note in beat.notes {
                        state.add(note, beat: beat, track: track, voice: voiceIndex,
                                  start: start, stop: stop, barIndex: barIndex, playedBarIndex: playedIndex, position: position)
                    }
                    position = end
                }
            }
            time += barDuration
        }

        return Timeline(notes: state.finished(), bars: barTimings, clicks: clicks, duration: time, speed: speed)
    }
}

// MARK: - Note accumulation

private struct NoteState {
    private struct VoiceString: Hashable {
        let voice: Int
        let string: Int
    }

    var notes: [ExpectedNote] = []
    private var slides: [Set<Slide>] = []
    private var lastOnString: [VoiceString: Int] = [:]

    mutating func add(_ note: Note, beat: Beat, track: Track, voice: Int,
                      start: Double, stop: Double, barIndex: Int, playedBarIndex: Int, position: Fraction) {
        let key = VoiceString(voice: voice, string: note.string)
        let t = note.techniques

        // Tie: extend the note it continues, no new attack.
        if t.isTieDestination, let previous = lastOnString[key], notes[previous].fret == note.fret {
            notes[previous].duration = max(notes[previous].duration, stop - notes[previous].time)
            if t.slides.contains(.legato) || t.slides.contains(.shift) { slides[previous].formUnion(t.slides) }
            return
        }
        guard let pitch = track.midiPitch(string: note.string, fret: note.fret) else { return }

        let slidIntoFromPrevious = lastOnString[key].map { slides[$0].contains(.legato) } ?? false
        let attack: AttackKind = (t.isHammerPullDestination || slidIntoFromPrevious) ? .legato : .picked

        let skip: SkipReason? = if beat.isChord { .chord }
            else if t.isDeadNote { .deadNote }
            else if t.isGhost { .ghostNote }
            else if t.harmonic != nil { .harmonic }
            else { nil }

        var target = pitch
        if let bend = t.bend {
            target = pitch + Int((Double(bend.maxCents) / 100).rounded())
        }

        notes.append(ExpectedNote(
            id: 0, time: start, duration: max(stop - start, 0), pitch: pitch, targetPitch: target,
            string: note.string, fret: note.fret, barIndex: barIndex, playedBarIndex: playedBarIndex,
            position: position, attack: attack, skipReason: skip
        ))
        slides.append(t.slides)
        lastOnString[key] = notes.count - 1
    }

    /// Sorts by time, marks notes struck together from different voices as chords, assigns ids.
    func finished() -> [ExpectedNote] {
        var result = notes
        var groups: [String: [Int]] = [:]
        for (i, note) in result.enumerated() {
            groups["\(note.playedBarIndex)|\(note.position)", default: []].append(i)
        }
        for indices in groups.values where indices.count > 1 {
            for i in indices where result[i].skipReason == nil { result[i].skipReason = .chord }
        }
        result.sort { ($0.time, $0.string) < ($1.time, $1.string) }
        for i in result.indices { result[i].id = i }
        return result
    }
}

// MARK: - Timing inside a bar

/// Converts a written offset inside one bar into seconds, with tempo changes and swing feel.
struct BarClock {
    struct Segment {
        let from: Fraction
        let bpm: Double
    }

    let length: Fraction
    /// Sorted, first segment starts at 0.
    let segments: [Segment]
    let speed: Double
    let feel: TripletFeel

    /// Seconds from the bar start to `offset` (whole notes). `swung` applies the triplet feel.
    func seconds(at offset: Fraction, swung: Bool) -> Double {
        let x = swung ? Self.warp(offset, feel: feel) : offset
        var total = 0.0
        for (i, segment) in segments.enumerated() where segment.from < x {
            let segmentEnd = i + 1 < segments.count ? segments[i + 1].from : x
            let end = min(x, segmentEnd)
            // One whole note = 4 quarter notes = 240 / bpm seconds.
            total += (end - segment.from).doubleValue * 240 / (segment.bpm * speed)
        }
        return total
    }

    /// Triplet feel: within each pair of eighths (or sixteenths), the first lasts 2/3 of the pair.
    /// Piecewise-linear warp of the position, so beat boundaries do not move.
    static func warp(_ x: Fraction, feel: TripletFeel) -> Fraction {
        let pair: Fraction
        switch feel {
        case .none: return x
        case .eighth: pair = Fraction(1, 4)
        case .sixteenth: pair = Fraction(1, 8)
        }
        let index = (x.numerator * pair.denominator) / (x.denominator * pair.numerator)
        let pairStart = pair * Fraction(index)
        let r = x - pairStart
        let half = pair * Fraction(1, 2)
        let warped = r <= half
            ? r * Fraction(4, 3)
            : pair * Fraction(2, 3) + (r - half) * Fraction(2, 3)
        return pairStart + warped
    }
}

// MARK: - Tempo map

struct TempoMap {
    let changes: [TempoChange]

    init(changes: [TempoChange]) {
        self.changes = changes
            .filter { $0.bpm.isFinite && $0.bpm > 0 }
            .sorted { ($0.barIndex, $0.offset) < ($1.barIndex, $1.offset) }
    }

    /// Tempo segments of a bar: the tempo in force at its start, then changes strictly inside it.
    func segments(inBar bar: Int, length: Fraction) -> [BarClock.Segment] {
        let before = changes.last { ($0.barIndex, $0.offset) <= (bar, .zero) }
        var result = [BarClock.Segment(from: .zero, bpm: before?.bpm ?? Song.defaultTempo)]
        for change in changes where change.barIndex == bar && change.offset > .zero && change.offset < length {
            result.append(BarClock.Segment(from: change.offset, bpm: change.bpm))
        }
        return result
    }
}

// MARK: - Repeats

enum PlaybackOrder {
    /// Written bar indices in playback order, expanding repeats and alternate endings inside `range`.
    /// A repeat whose start lies before the range restarts at the range start.
    static func expand(_ bars: [MasterBar], range: ClosedRange<Int>, limit: Int) throws(TimelineError) -> [Int] {
        var order: [Int] = []
        var i = range.lowerBound
        var sectionStart = range.lowerBound
        var pass = 1
        var arrivedByJump = false

        while i <= range.upperBound {
            let bar = bars[i]
            if bar.isRepeatStart && !(arrivedByJump && i == sectionStart) {
                sectionStart = i
                pass = 1
            }
            arrivedByJump = false

            if !bar.alternateEndings.isEmpty && !bar.alternateEndings.contains(pass) {
                i += 1
                continue
            }
            order.append(i)
            guard order.count <= limit else { throw .repeatsTooLong }

            if bar.isRepeatEnd && pass < bar.repeatCount {
                pass += 1
                i = sectionStart
                arrivedByJump = true
                continue
            }
            if bar.isRepeatEnd {
                // Section finished: a following repeat without an explicit start begins after this bar.
                sectionStart = i + 1
                pass = 1
            }
            i += 1
        }
        return order
    }
}
