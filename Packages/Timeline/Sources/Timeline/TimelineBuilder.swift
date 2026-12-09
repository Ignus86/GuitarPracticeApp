import TabModel

/// Builds a `Timeline` from a song, a track, a range of written bars and a speed factor.
public struct TimelineBuilder: Sendable {
    /// Accepted speed factors (the UI offers 40%...120%).
    public static let speedRange = 0.1...4.0
    /// Hard cap on played bars, against corrupt repeat structures.
    public static let maxPlayedBars = 20_000

    public let config: TimelineConfig

    public init(config: TimelineConfig = TimelineConfig()) {
        self.config = config
    }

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
        guard !order.isEmpty else { throw .emptyPhrase }
        let tempoMap = TempoMap(changes: song.tempoChanges)

        var state = NoteState(config: config, track: track)
        var barTimings: [BarTiming] = []
        var clicks: [Click] = []
        var time = 0.0

        for (playedIndex, barIndex) in order.enumerated() {
            let masterBar = song.masterBars[barIndex]
            let length = masterBar.timeSignature.barLength
            var timing = BarTiming(
                barIndex: barIndex, startTime: time, duration: 0, timeSignature: masterBar.timeSignature, tempo: 0,
                tempoSegments: tempoMap.segments(inBar: barIndex, length: length),
                tripletFeel: masterBar.tripletFeel, speed: speed
            )
            timing.duration = timing.seconds(at: length)
            timing.tempo = timing.tempoSegments[0].bpm * speed
            barTimings.append(timing)

            let beatUnit = Fraction(1, masterBar.timeSignature.denominator)
            for beat in 0..<masterBar.timeSignature.numerator {
                let offset = beatUnit * Fraction(beat)
                clicks.append(Click(time: time + timing.seconds(at: offset, isTuplet: true), isDownbeat: beat == 0, playedBarIndex: playedIndex))
            }

            for (voiceIndex, voice) in track.bars[barIndex].voices.enumerated() {
                var position = Fraction.zero
                for (beatIndex, beat) in voice.beats.enumerated() {
                    // Overfull bars: content past the time signature is dropped (see DECISIONS).
                    guard position < length else { break }
                    let end = min(position + beat.duration.wholeNotes, length)
                    let isTuplet = beat.duration.tuplet != .none
                    let start = time + timing.seconds(at: position, isTuplet: isTuplet)
                    let stop = time + timing.seconds(at: end, isTuplet: isTuplet)
                    state.add(beat: beat, voice: voiceIndex, beatIndex: beatIndex, start: start, stop: stop,
                              barIndex: barIndex, playedBarIndex: playedIndex, position: position)
                    position = end
                }
            }
            time += timing.duration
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

    private struct ChordKey: Hashable {
        let playedBar: Int
        let position: Fraction
    }

    /// Times closer than this are considered contiguous (floating-point accumulation).
    private static let epsilon = 1e-6

    let config: TimelineConfig
    let track: Track
    private var notes: [ExpectedNote] = []
    /// Last note (origin or continuation) per voice and string, with the time it ends.
    private var last: [VoiceString: (index: Int, end: Double)] = [:]
    /// Tie origin of each entry (itself for non-continuations).
    private var originOf: [Int] = []

    init(config: TimelineConfig, track: Track) {
        self.config = config
        self.track = track
    }

    private static func attacks(_ note: Note) -> Bool {
        let t = note.techniques
        return !t.isTieDestination && !t.isDeadNote && !t.isGhost && t.harmonic == nil
    }

    mutating func add(beat: Beat, voice: Int, beatIndex: Int, start: Double, stop: Double,
                      barIndex: Int, playedBarIndex: Int, position: Fraction) {
        // A chord means two or more new pitched attacks; held (tied), dead or ghost notes don't count.
        let isChord = beat.notes.filter(Self.attacks).count >= 2

        for (noteIndex, note) in beat.notes.enumerated() {
            let key = VoiceString(voice: voice, string: note.string)
            let t = note.techniques
            guard let pitch = track.midiPitch(string: note.string, fret: note.fret) else { continue }
            let previous = last[key].flatMap { abs($0.end - start) < Self.epsilon ? $0.index : nil }

            var entry = ExpectedNote(
                id: 0, time: start, duration: max(stop - start, 0), pitch: pitch, onsetPitch: pitch, targetPitch: pitch,
                string: note.string, fret: note.fret, techniques: t, barIndex: barIndex, playedBarIndex: playedBarIndex,
                voice: voice, beatIndex: beatIndex, noteIndex: noteIndex, position: position,
                attack: .picked, skipReason: nil, isTieContinuation: false, tiedFrom: nil
            )

            // Tie: continuation of the adjacent note with the same fret on this string.
            if t.isTieDestination, let previous, notes[previous].fret == note.fret {
                let origin = originOf[previous]
                notes[origin].duration = max(notes[origin].duration, stop - notes[origin].time)
                entry.isTieContinuation = true
                entry.tiedFrom = origin
                entry.skipReason = notes[origin].skipReason
                notes.append(entry)
                originOf.append(origin)
                last[key] = (notes.count - 1, stop)
                continue
            }

            let slidIn = previous.map { notes[$0].techniques.slides.contains(.legato) } ?? false
            entry.attack = (t.isHammerPullDestination || slidIn) ? .legato : .picked
            entry.skipReason = if t.isDeadNote { .deadNote }
                else if t.isGhost { .ghostNote }
                else if t.harmonic != nil { .harmonic }
                else if isChord { .chord }
                else { nil }

            if let bend = t.bend {
                entry.onsetPitch = pitch + semitones(bend.originCents)
                entry.targetPitch = pitch + semitones(bend.maxCents)
            }
            notes.append(entry)
            originOf.append(notes.count - 1)
            last[key] = (notes.count - 1, stop)
        }
    }

    /// Bends below the configured threshold do not change the expected note.
    private func semitones(_ cents: Int) -> Int {
        abs(cents) < config.minBendCentsForTarget ? 0 : Int((Double(cents) / 100).rounded())
    }

    /// Marks notes attacked together from different voices as chords, sorts by time, assigns ids.
    func finished() -> [ExpectedNote] {
        var result = notes
        var groups: [ChordKey: [Int]] = [:]
        for (i, note) in result.enumerated() where note.isScored {
            groups[ChordKey(playedBar: note.playedBarIndex, position: note.position), default: []].append(i)
        }
        for indices in groups.values where indices.count > 1 {
            for i in indices { result[i].skipReason = .chord }
        }
        // Continuations inherit the final skip reason of their origin.
        for i in result.indices where result[i].isTieContinuation {
            result[i].skipReason = result[originOf[i]].skipReason
        }

        let order = result.indices.sorted {
            (result[$0].time, result[$0].voice, result[$0].string, $0) < (result[$1].time, result[$1].voice, result[$1].string, $1)
        }
        var newID = [Int](repeating: 0, count: result.count)
        for (newIndex, oldIndex) in order.enumerated() { newID[oldIndex] = newIndex }
        return order.enumerated().map { newIndex, oldIndex in
            var note = result[oldIndex]
            note.id = newIndex
            note.tiedFrom = note.tiedFrom.map { newID[$0] }
            return note
        }
    }
}

// MARK: - Tempo map

struct TempoMap {
    let changes: [TempoChange]

    init(changes: [TempoChange]) {
        self.changes = changes
            .filter { $0.bpm.isFinite && $0.bpm > 0 && $0.barIndex >= 0 && $0.offset >= .zero }
            .enumerated()
            .sorted { ($0.element.barIndex, $0.element.offset, $0.offset) < ($1.element.barIndex, $1.element.offset, $1.offset) }
            .map(\.element)
    }

    /// Tempo segments of a bar: the tempo in force at its start, then changes strictly inside it.
    func segments(inBar bar: Int, length: Fraction) -> [TempoSegment] {
        let before = changes.last { ($0.barIndex, $0.offset) <= (bar, .zero) }
        var result = [TempoSegment(offset: .zero, bpm: before?.bpm ?? Song.defaultTempo)]
        for change in changes where change.barIndex == bar && change.offset > .zero && change.offset < length {
            result.append(TempoSegment(offset: change.offset, bpm: change.bpm))
        }
        return result
    }
}

// MARK: - Repeats

enum PlaybackOrder {
    /// Written bar indices in playback order, expanding repeats and alternate endings inside `range`.
    ///
    /// - A repeat whose start lies before the range restarts at the range start.
    /// - A range starting inside an alternate ending starts on that ending's pass.
    /// - The number of passes is the larger of the repeat count and the highest ending number.
    /// - A range ending on a repeat close inside an ending stops there (no restart without the ending).
    static func expand(_ bars: [MasterBar], range: ClosedRange<Int>, limit: Int) throws(TimelineError) -> [Int] {
        var order: [Int] = []
        var i = range.lowerBound
        var sectionStart = range.lowerBound
        var pass = bars[range.lowerBound].alternateEndings.min() ?? 1
        var arrivedByJump = false

        func hasEndings(_ index: Int) -> Bool {
            range.contains(index) && !bars[index].alternateEndings.isEmpty
        }

        /// Highest ending number among the section's bars and the endings run that follows `close`.
        func highestEnding(sectionStart: Int, close: Int) -> Int {
            var j = close
            while hasEndings(j + 1) { j += 1 }
            return bars[sectionStart...j].flatMap(\.alternateEndings).max() ?? 0
        }

        while i <= range.upperBound {
            let bar = bars[i]
            if bar.isRepeatStart && !(arrivedByJump && i == sectionStart) {
                sectionStart = i
                pass = 1
            }
            arrivedByJump = false

            let plays = bar.alternateEndings.isEmpty || bar.alternateEndings.contains(pass)
            if plays {
                order.append(i)
                guard order.count <= limit else { throw .repeatsTooLong }

                let passes = max(bar.repeatCount, highestEnding(sectionStart: sectionStart, close: i))
                let endsInsideEnding = i == range.upperBound && !bar.alternateEndings.isEmpty
                if bar.isRepeatEnd && pass < passes && !endsInsideEnding {
                    pass += 1
                    i = sectionStart
                    arrivedByJump = true
                    continue
                }
                if bar.isRepeatEnd && bar.alternateEndings.isEmpty {
                    // Section finished: a following repeat without an explicit start begins after this bar.
                    sectionStart = i + 1
                    pass = 1
                }
            }
            // Leaving an endings run without jumping back: the repeated section is over.
            if !bar.alternateEndings.isEmpty && !hasEndings(i + 1) {
                sectionStart = i + 1
                pass = 1
            }
            i += 1
        }
        return order
    }
}
