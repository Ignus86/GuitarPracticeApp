import Foundation
import TabModel

/// Guitar Pro 5 `.gp5` (versions 5.00 and 5.10), binary format.
/// Layout studied from public format notes and the PyGuitarPro reader (LGPL) as reference only;
/// this is an independent implementation (see docs/DECISIONS.md).
public struct GP5Importer: TabImporter {
    public init() {}

    public var fileExtensions: Set<String> { ["gp5"] }

    public func canImport(_ data: Data) -> Bool {
        guard let length = data.first, length >= 21, data.count > Int(length) else { return false }
        let version = String(decoding: data.dropFirst().prefix(Int(length)), as: UTF8.self)
        return version.hasPrefix("FICHIER GUITAR PRO v5")
    }

    public func importSong(from data: Data) throws(TabImportError) -> Song {
        var reader = GP5Reader(reader: BinaryReader(bytes: [UInt8](data)))
        return try reader.song()
    }
}

struct GP5Reader {
    var reader: BinaryReader
    private var is510 = false
    private var channelPrograms: [Int] = []

    init(reader: BinaryReader) {
        self.reader = reader
    }

    private struct HeaderInfo {
        var masterBar: MasterBar
    }

    mutating func song() throws(TabImportError) -> Song {
        let version = try reader.byteSizeString(30)
        guard version.hasPrefix("FICHIER GUITAR PRO v5") else { throw .unsupportedVersion(version) }
        is510 = !version.hasSuffix("5.00")

        // Score information: title, subtitle, artist, album, words, music, copyright, tab, instructions.
        var info: [String] = []
        for _ in 0..<9 { info.append(try reader.intByteSizeString()) }
        let noticeCount = try reader.i32()
        try check(noticeCount, 0...1000, "notice lines")
        for _ in 0..<noticeCount { _ = try reader.intByteSizeString() }

        // Lyrics: track choice + 5 lines (start bar, text).
        try reader.skip(4)
        for _ in 0..<5 {
            try reader.skip(4)
            _ = try reader.intSizeString()
        }
        if is510 { try reader.skip(19) }               // RSE master effect
        try reader.skip(30)                             // page setup
        for _ in 0..<10 { _ = try reader.intByteSizeString() } // header/footer templates
        _ = try reader.intByteSizeString()              // tempo name
        let tempo = try reader.i32()
        if is510 { try reader.skip(1) }                 // hide tempo
        try reader.skip(1 + 4)                          // key signature, octave
        channelPrograms = []                            // MIDI channels: program, then 8 bytes of mixer values
        for _ in 0..<64 {
            channelPrograms.append(try reader.i32())
            try reader.skip(8)
        }
        try reader.skip(19 * 2 + 4)                     // musical directions, master reverb

        let measureCount = try reader.i32()
        let trackCount = try reader.i32()
        try check(measureCount, 1...10_000, "measure count")
        try check(trackCount, 1...128, "track count")

        var masterBars: [MasterBar] = []
        for index in 0..<measureCount {
            masterBars.append(try measureHeader(index: index, previous: masterBars.last))
        }

        var tracks: [Track] = []
        for index in 0..<trackCount { tracks.append(try track(index: index)) }
        try reader.skip(is510 ? 1 : 2)

        var tempoChanges = [TempoChange(barIndex: 0, bpm: Double(max(tempo, 1)))]
        // Last fret per track, per voice, per string: a tied note repeats it.
        var lastFret = tracks.map { [[Int]](repeating: [Int](repeating: 0, count: $0.stringCount + 1), count: 2) }
        for barIndex in 0..<measureCount {
            for trackIndex in 0..<trackCount {
                let (bar, tempos) = try measure(track: tracks[trackIndex], barIndex: barIndex, lastFret: &lastFret[trackIndex])
                tracks[trackIndex].bars.append(bar)
                tempoChanges.append(contentsOf: tempos)
            }
        }

        for i in tracks.indices { markHammerPullDestinations(&tracks[i]) }

        return Song(
            title: info[0], artist: info[2], album: info[3],
            masterBars: masterBars,
            tempoChanges: deduplicated(tempoChanges),
            tracks: tracks
        )
    }

    private func check(_ value: Int, _ range: ClosedRange<Int>, _ what: String) throws(TabImportError) {
        guard range.contains(value) else { throw .invalidContent("\(what) \(value) out of range") }
    }

    // MARK: - Headers and tracks

    private mutating func measureHeader(index: Int, previous: MasterBar?) throws(TabImportError) -> MasterBar {
        if index > 0 { try reader.skip(1) }
        let flags = try reader.u8()
        let inherited = previous?.timeSignature ?? .fourFour
        let numerator = flags & 0x01 != 0 ? try reader.i8() : inherited.numerator
        let denominator = flags & 0x02 != 0 ? try reader.i8() : inherited.denominator
        guard let signature = TimeSignature(validating: numerator, denominator) else {
            throw .invalidContent("time signature \(numerator)/\(denominator) in bar \(index + 1)")
        }
        var bar = MasterBar(timeSignature: signature)
        bar.isRepeatStart = flags & 0x04 != 0
        if flags & 0x08 != 0 { bar.repeatCount = min(max(try reader.i8(), 2), 99) }
        if flags & 0x20 != 0 {
            let text = try reader.intByteSizeString()
            try reader.skip(4)                          // color
            bar.marker = text.isEmpty ? nil : text
        }
        if flags & 0x40 != 0 { try reader.skip(2) }     // key signature
        if flags & 0x10 != 0 {
            let mask = try reader.u8()
            bar.alternateEndings = (0..<8).filter { mask & (1 << $0) != 0 }.map { $0 + 1 }
        }
        if flags & 0x03 != 0 { try reader.skip(4) }     // beam groups
        if flags & 0x10 == 0 { try reader.skip(1) }     // padding
        bar.tripletFeel = switch try reader.u8() {
        case 1: .eighth
        case 2: .sixteenth
        default: .none
        }
        return bar
    }

    private mutating func track(index: Int) throws(TabImportError) -> Track {
        if index == 0 || !is510 { try reader.skip(1) }
        let flags = try reader.u8()
        let name = try reader.byteSizeString(40)
        let stringCount = try reader.i32()
        try check(stringCount, 1...7, "string count")
        var tuning: [Int] = []
        for i in 0..<7 {
            let pitch = try reader.i32()
            if i < stringCount { tuning.append(pitch) }
        }
        guard tuning.allSatisfy(Track.pitchRange.contains) else { throw .invalidContent("tuning of track \(name)") }
        try reader.skip(4)                              // port
        let channel = try reader.i32()                  // 1-based index into the channel table
        try reader.skip(4 + 4)                          // effect channel, fret count
        let capo = try reader.i32()
        guard Track.capoRange.contains(capo) else { throw .invalidContent("capo \(capo) on track \(name)") }
        try reader.skip(4)                              // color
        if is510 {
            try reader.skip(49)
            _ = try reader.intByteSizeString()          // RSE effect name
            _ = try reader.intByteSizeString()          // RSE effect category
        } else {
            try reader.skip(44)
        }
        return Track(name: name, tuning: tuning, capo: capo, instrument: instrument(flags: flags, channel: channel, tuning: tuning))
    }

    /// Drums from the percussion flag; otherwise the General MIDI program of the track's channel.
    private func instrument(flags: Int, channel: Int, tuning: [Int]) -> InstrumentKind {
        if flags & 0x01 != 0 { return .drums }
        guard channelPrograms.indices.contains(channel - 1) else { return Track.guessInstrument(tuning: tuning) }
        switch channelPrograms[channel - 1] {
        case 24...31: return .guitar
        case 32...39: return .bass
        default: return .other
        }
    }

    // MARK: - Measures and beats

    private mutating func measure(track: Track, barIndex: Int, lastFret: inout [[Int]]) throws(TabImportError) -> (Bar, [TempoChange]) {
        var bar = Bar()
        var tempos: [TempoChange] = []
        for voiceIndex in 0..<2 {
            let beatCount = try reader.i32()
            try check(beatCount, 0...1024, "beat count")
            var voice = Voice()
            var offset = Fraction.zero
            var hasContent = false
            for _ in 0..<beatCount {
                let (beat, tempo, isEmpty) = try self.beat(track: track, lastFret: &lastFret[voiceIndex])
                if let tempo { tempos.append(TempoChange(barIndex: barIndex, offset: offset, bpm: Double(tempo))) }
                if !isEmpty { hasContent = true }
                voice.beats.append(beat)
                offset += beat.duration.wholeNotes
            }
            if voiceIndex == 0 || hasContent { bar.voices.append(voice) }
        }
        if !reader.isAtEnd { try reader.skip(1) }       // line break
        return (bar, tempos)
    }

    private mutating func beat(track: Track, lastFret: inout [Int]) throws(TabImportError) -> (Beat, Int?, Bool) {
        let flags = try reader.u8()
        let status = flags & 0x40 != 0 ? try reader.u8() : 1
        let durationCode = try reader.i8()
        guard let value = NoteValue(rawValue: 1 << max(durationCode + 2, 0)), (-2...5).contains(durationCode) else {
            throw .invalidContent("duration code \(durationCode)")
        }
        var tuplet = Tuplet.none
        if flags & 0x20 != 0 {
            let code = try reader.i32()
            let table = [3: 2, 5: 4, 6: 4, 7: 4, 9: 8, 10: 8, 11: 8, 12: 8, 13: 8]
            if let inTimeOf = table[code] { tuplet = Tuplet(notes: code, inTimeOf: inTimeOf) }
        }
        if flags & 0x02 != 0 { try chord() }
        if flags & 0x04 != 0 { _ = try reader.intByteSizeString() }
        var beatVibrato: Vibrato?
        if flags & 0x08 != 0 { beatVibrato = try beatEffects() }
        var tempo: Int?
        if flags & 0x10 != 0 { tempo = try mixTableChange() }

        let stringMask = try reader.u8()
        var notes: [Note] = []
        for string in 1...7 where stringMask & (1 << (7 - string)) != 0 && string <= track.stringCount {
            var note = try self.note(string: string, percussion: track.isPercussion, lastFret: &lastFret)
            if note.techniques.vibrato == nil { note.techniques.vibrato = beatVibrato }
            notes.append(note)
        }
        let flags2 = try reader.i16()
        if flags2 & 0x0800 != 0 { try reader.skip(1) }

        let duration = Duration(value, dots: flags & 0x01 != 0 ? 1 : 0, tuplet: tuplet)
        let isRest = status != 1
        // Percussion keeps the rhythm only: its "frets" are drum sounds (MIDI keys), not playable notes.
        return (Beat(duration: duration, notes: isRest || track.isPercussion ? [] : notes), tempo, status == 0)
    }

    private mutating func chord() throws(TabImportError) {
        if try reader.bool() {
            try reader.skip(106)                        // new-format chord diagram, fixed size
        } else {
            _ = try reader.intByteSizeString()
            if try reader.i32() != 0 { try reader.skip(6 * 4) }
        }
    }

    /// Returns a beat-level vibrato, applied to the beat's notes.
    private mutating func beatEffects() throws(TabImportError) -> Vibrato? {
        let flags1 = try reader.i8()
        let flags2 = try reader.i8()
        if flags1 & 0x20 != 0 { try reader.skip(1) }    // slap/pop
        if flags2 & 0x04 != 0 { _ = try bend() }        // tremolo bar
        if flags1 & 0x40 != 0 { try reader.skip(2) }    // stroke
        if flags2 & 0x02 != 0 { try reader.skip(1) }    // pick stroke
        if flags1 & 0x02 != 0 { return .wide }
        if flags1 & 0x01 != 0 { return .slight }
        return nil
    }

    /// Returns the new tempo if the mix table changes it.
    private mutating func mixTableChange() throws(TabImportError) -> Int? {
        try reader.skip(1)                              // instrument
        try reader.skip(16)                             // RSE instrument
        var changed = 0                                 // volume, balance, chorus, reverb, phaser, tremolo
        for _ in 0..<6 {
            if try reader.i8() >= 0 { changed += 1 }
        }
        _ = try reader.intByteSizeString()              // tempo name
        let tempo = try reader.i32()
        try reader.skip(changed)                        // transition durations
        if tempo >= 0 {
            try reader.skip(1)                          // tempo transition
            if is510 { try reader.skip(1) }             // hide tempo
        }
        try reader.skip(1 + 1)                          // all-tracks flags, wah
        if is510 {
            _ = try reader.intByteSizeString()
            _ = try reader.intByteSizeString()
        }
        return tempo > 0 ? tempo : nil
    }

    // MARK: - Notes

    private mutating func note(string: Int, percussion: Bool, lastFret: inout [Int]) throws(TabImportError) -> Note {
        let flags = try reader.u8()
        var t = Techniques()
        t.isGhost = flags & 0x04 != 0
        var type = 1
        if flags & 0x20 != 0 { type = try reader.u8() }
        if flags & 0x10 != 0 { try reader.skip(1) }     // dynamics
        var fret = 0
        if flags & 0x20 != 0 { fret = try reader.i8() }
        if flags & 0x80 != 0 { try reader.skip(2) }     // fingering
        if flags & 0x01 != 0 { try reader.skip(8) }     // duration percent
        try reader.skip(1)                              // flags2
        if flags & 0x08 != 0 { try noteEffects(&t) }

        switch type {
        case 2:
            t.isTieDestination = true
            fret = lastFret[string]
        case 3:
            t.isDeadNote = true
        default:
            break
        }
        if percussion { return Note(string: string, fret: 0, techniques: t) }  // drum sound number, discarded
        guard Track.fretRange.contains(fret) else { throw .invalidContent("fret \(fret) out of range") }
        lastFret[string] = fret
        return Note(string: string, fret: fret, techniques: t)
    }

    private mutating func noteEffects(_ t: inout Techniques) throws(TabImportError) {
        let flags1 = try reader.i8()
        let flags2 = try reader.i8()
        if flags1 & 0x01 != 0 { t.bend = try bend() }
        if flags1 & 0x10 != 0 { try reader.skip(5) }    // grace note (skipped in Alpha 1)
        if flags2 & 0x04 != 0 { try reader.skip(1) }    // tremolo picking
        if flags2 & 0x08 != 0 {
            let mask = try reader.u8()
            let map: [(Int, Slide)] = [(0x01, .shift), (0x02, .legato), (0x04, .outDownwards),
                                       (0x08, .outUpwards), (0x10, .inFromBelow), (0x20, .inFromAbove)]
            t.slides = Set(map.filter { mask & $0.0 != 0 }.map(\.1))
        }
        if flags2 & 0x10 != 0 {
            switch try reader.i8() {
            case 1: t.harmonic = .natural
            case 2: t.harmonic = .artificial; try reader.skip(3)
            case 3: t.harmonic = .tapped; try reader.skip(1)
            case 4: t.harmonic = .pinch
            case 5: t.harmonic = .semi
            case let other: throw .invalidContent("harmonic type \(other)")
            }
        }
        if flags2 & 0x20 != 0 { try reader.skip(2) }    // trill
        t.isHammerPullOrigin = flags1 & 0x02 != 0
        t.isLetRing = flags1 & 0x08 != 0
        t.isPalmMuted = flags2 & 0x02 != 0
        if flags2 & 0x40 != 0 { t.vibrato = .slight }
    }

    /// GP bend: positions 0...60 across the note, values in 1/50 semitone (100 = whole tone).
    private mutating func bend() throws(TabImportError) -> Bend? {
        try reader.skip(1 + 4)                          // type, overall value
        let count = try reader.i32()
        try check(count, 0...64, "bend point count")
        var points: [Bend.Point] = []
        for _ in 0..<count {
            let position = try reader.i32()
            let value = try reader.i32()
            try reader.skip(1)                          // vibrato
            points.append(.init(position: min(max(Double(position) / 60, 0), 1), cents: value * 2))
        }
        return points.isEmpty ? nil : Bend(points: points)
    }

    // MARK: - Post-processing

    /// GP5 only flags the hammer-on/pull-off origin; the destination is the next note on the same string.
    private func markHammerPullDestinations(_ track: inout Track) {
        let voiceCount = track.bars.map(\.voices.count).max() ?? 0
        for v in 0..<voiceCount {
            var pendingOrigin = Set<Int>()
            for b in track.bars.indices where v < track.bars[b].voices.count {
                for beatIndex in track.bars[b].voices[v].beats.indices {
                    // A rest interrupts any pending hammer-on/pull-off.
                    if track.bars[b].voices[v].beats[beatIndex].isRest { pendingOrigin.removeAll() }
                    for n in track.bars[b].voices[v].beats[beatIndex].notes.indices {
                        let string = track.bars[b].voices[v].beats[beatIndex].notes[n].string
                        if pendingOrigin.remove(string) != nil {
                            track.bars[b].voices[v].beats[beatIndex].notes[n].techniques.isHammerPullDestination = true
                        }
                        if track.bars[b].voices[v].beats[beatIndex].notes[n].techniques.isHammerPullOrigin {
                            pendingOrigin.insert(string)
                        }
                    }
                }
            }
        }
    }

    /// One tempo per position; later entries win (a mix table at bar 1 overrides the header tempo).
    private func deduplicated(_ changes: [TempoChange]) -> [TempoChange] {
        var byPosition: [String: TempoChange] = [:]
        for change in changes { byPosition["\(change.barIndex)|\(change.offset)"] = change }
        return byPosition.values.sorted { ($0.barIndex, $0.offset) < ($1.barIndex, $1.offset) }
    }
}
