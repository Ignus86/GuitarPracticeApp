import Foundation

/// Writes small Guitar Pro 5 files for tests, following the documented GP5 layout.
/// Only the features the tests need; everything else is written as neutral defaults.
struct GP5TestWriter {
    enum Version: String { case v500 = "FICHIER GUITAR PRO v5.00", v510 = "FICHIER GUITAR PRO v5.10" }

    struct NoteSpec {
        var string: Int
        var fret: Int
        var type = 1                    // 1 normal, 2 tie, 3 dead
        var ghost = false
        var hammer = false
        var letRing = false
        var palmMute = false
        var vibrato = false
        var slideMask: Int?
        var harmonicType: Int?          // 1 natural, 2 artificial, 3 tapped, 4 pinch, 5 semi
        var bend: [(position: Int, value: Int)]?
        var grace = false
        var withDynamicsFingeringAndPercent = false
    }

    struct BeatSpec {
        var durationCode = 0            // -2 whole ... 0 quarter ... 3 32nd
        var dotted = false
        var tupletCode: Int?
        var rest = false
        var empty = false
        var notes: [NoteSpec] = []
        var tempo: Int?
        var text: String?
        var chord = false
        var oldChord = false
        var beatEffects = false         // wide vibrato + stroke + tremolo bar
        var breakSecondaryBeams = false
    }

    struct HeaderSpec {
        var numerator: Int?
        var denominator: Int?
        var repeatOpen = false
        var repeatClose: Int?
        var alternativeMask: Int?
        var marker: String?
        var keySignature = false
        var tripletFeel = 0
    }

    struct TrackSpec {
        var name: String
        var tuning: [Int] = [64, 59, 55, 50, 45, 40]
        var capo = 0
        var percussion = false
        var program = 30               // General MIDI program of the track channel
    }

    var version: Version
    var title = ""
    var artist = ""
    var album = ""
    var tempo = 120
    var headers: [HeaderSpec] = []
    var tracks: [TrackSpec] = []
    /// measures[bar][track] = (voice 1 beats, voice 2 beats)
    var measures: [[(voice1: [BeatSpec], voice2: [BeatSpec])]] = []

    private var out: [UInt8] = []

    init(version: Version) {
        self.version = version
    }

    func data() -> Data {
        var w = self
        w.out = []
        w.writeSong()
        return Data(w.out)
    }

    // MARK: - Primitives

    private mutating func u8(_ v: Int) { out.append(UInt8(truncatingIfNeeded: v)) }
    private mutating func i16(_ v: Int) { let x = UInt16(truncatingIfNeeded: v); out += [UInt8(x & 0xFF), UInt8(x >> 8)] }
    private mutating func i32(_ v: Int) { let x = UInt32(truncatingIfNeeded: v); out += (0..<4).map { UInt8((x >> (8 * $0)) & 0xFF) } }
    private mutating func zeros(_ n: Int) { out += [UInt8](repeating: 0, count: n) }
    private mutating func byteSizeString(_ s: String, _ size: Int) {
        let b = Array(s.utf8.prefix(size))
        u8(b.count); out += b; zeros(size - b.count)
    }
    private mutating func intSizeString(_ s: String) { let b = Array(s.utf8); i32(b.count); out += b }
    private mutating func intByteSizeString(_ s: String) { let b = Array(s.utf8); i32(b.count + 1); u8(b.count); out += b }

    private var is510: Bool { version == .v510 }

    // MARK: - Song

    private mutating func writeSong() {
        byteSizeString(version.rawValue, 30)
        for s in [title, "", artist, album, "", "", "", "", ""] { intByteSizeString(s) }
        i32(1); intByteSizeString("notice")
        i32(0); for _ in 0..<5 { i32(1); intSizeString("") }        // lyrics
        if is510 { zeros(19) }
        zeros(30); for _ in 0..<10 { intByteSizeString("%TITLE%") }  // page setup
        intByteSizeString("Moderate"); i32(tempo)
        if is510 { u8(0) }
        u8(0); i32(0)                                                // key, octave
        for i in 0..<64 { i32(i < tracks.count ? tracks[i].program : 25); zeros(8) } // channels
        for _ in 0..<19 { i16(-1) }; i32(0)                          // directions, reverb
        i32(headers.count); i32(tracks.count)
        for (i, h) in headers.enumerated() { writeHeader(h, index: i) }
        for (i, t) in tracks.enumerated() { writeTrack(t, index: i) }
        zeros(is510 ? 1 : 2)
        for bar in measures {
            for (trackIndex, voices) in bar.enumerated() {
                let stringCount = tracks[trackIndex].tuning.count
                for voice in [voices.voice1, voices.voice2] {
                    i32(voice.count)
                    for beat in voice { writeBeat(beat, stringCount: stringCount) }
                }
                u8(0)                                                // line break
            }
        }
    }

    private mutating func writeHeader(_ h: HeaderSpec, index: Int) {
        if index > 0 { u8(0) }
        var flags = 0
        if h.numerator != nil { flags |= 0x01 }
        if h.denominator != nil { flags |= 0x02 }
        if h.repeatOpen { flags |= 0x04 }
        if h.repeatClose != nil { flags |= 0x08 }
        if h.alternativeMask != nil { flags |= 0x10 }
        if h.marker != nil { flags |= 0x20 }
        if h.keySignature { flags |= 0x40 }
        u8(flags)
        if let n = h.numerator { u8(n) }
        if let d = h.denominator { u8(d) }
        if let r = h.repeatClose { u8(r) }
        if let m = h.marker { intByteSizeString(m); zeros(4) }
        if h.keySignature { u8(1); u8(0) }
        if let a = h.alternativeMask { u8(a) }
        if flags & 0x03 != 0 { zeros(4) }
        if flags & 0x10 == 0 { u8(0) }
        u8(h.tripletFeel)
    }

    private mutating func writeTrack(_ t: TrackSpec, index: Int) {
        if index == 0 || !is510 { u8(0) }
        u8(t.percussion ? 0x09 : 0x08)
        byteSizeString(t.name, 40)
        i32(t.tuning.count)
        for i in 0..<7 { i32(i < t.tuning.count ? t.tuning[i] : 0) }
        i32(1); i32(index + 1); i32(64); i32(24); i32(t.capo)
        zeros(4)                                                     // color
        if is510 {
            zeros(49); intByteSizeString(""); intByteSizeString("")
        } else {
            zeros(44)
        }
    }

    private mutating func writeBeat(_ b: BeatSpec, stringCount: Int) {
        var flags = 0
        if b.dotted { flags |= 0x01 }
        if b.chord || b.oldChord { flags |= 0x02 }
        if b.text != nil { flags |= 0x04 }
        if b.beatEffects { flags |= 0x08 }
        if b.tempo != nil { flags |= 0x10 }
        if b.tupletCode != nil { flags |= 0x20 }
        if b.rest || b.empty { flags |= 0x40 }
        u8(flags)
        if b.rest || b.empty { u8(b.empty ? 0x00 : 0x02) }
        u8(b.durationCode)
        if let t = b.tupletCode { i32(t) }
        if b.chord { u8(1); zeros(106) }
        if b.oldChord { u8(0); intByteSizeString("Am"); i32(5); for f in [0, 1, 2, 2, 0, -1] { i32(f) } }
        if let text = b.text { intByteSizeString(text) }
        if b.beatEffects {
            u8(0x02 | 0x40); u8(0x04)                                // wide vibrato, stroke; tremolo bar
            writeBend([(0, 0), (60, -100)])
            u8(2); u8(0)                                             // stroke down/up
        }
        if let tempo = b.tempo {
            u8(-1); zeros(16)                                        // instrument, RSE
            u8(10); u8(-1); u8(-1); u8(-1); u8(-1); u8(-1)            // volume changes, others unchanged
            intByteSizeString("Fast"); i32(tempo)
            u8(0)                                                    // volume duration
            u8(0); if is510 { u8(0) }                                // tempo duration, hide tempo
            u8(0); u8(-1)                                            // flags, wah
            if is510 { intByteSizeString(""); intByteSizeString("") }
        }
        var mask = 0
        for n in b.notes { mask |= 1 << (7 - n.string) }
        u8(mask)
        for string in 1...7 where string <= stringCount {
            if let n = b.notes.first(where: { $0.string == string }) { writeNote(n) }
        }
        i16(b.breakSecondaryBeams ? 0x0800 : 0)
        if b.breakSecondaryBeams { u8(1) }
    }

    private mutating func writeNote(_ n: NoteSpec) {
        let hasEffects = n.hammer || n.letRing || n.palmMute || n.vibrato || n.slideMask != nil
            || n.harmonicType != nil || n.bend != nil || n.grace
        var flags = 0x20
        if n.ghost { flags |= 0x04 }
        if hasEffects { flags |= 0x08 }
        if n.withDynamicsFingeringAndPercent { flags |= 0x10 | 0x80 | 0x01 }
        u8(flags)
        u8(n.type)
        if n.withDynamicsFingeringAndPercent { u8(6) }
        u8(n.fret)
        if n.withDynamicsFingeringAndPercent { u8(1); u8(-1); out += [0, 0, 0, 0, 0, 0, 0xF0, 0x3F] }
        u8(0)                                                        // flags2
        guard hasEffects else { return }
        var f1 = 0, f2 = 0
        if n.bend != nil { f1 |= 0x01 }
        if n.hammer { f1 |= 0x02 }
        if n.letRing { f1 |= 0x08 }
        if n.grace { f1 |= 0x10 }
        if n.palmMute { f2 |= 0x02 }
        if n.slideMask != nil { f2 |= 0x08 }
        if n.harmonicType != nil { f2 |= 0x10 }
        if n.vibrato { f2 |= 0x40 }
        u8(f1); u8(f2)
        if let bend = n.bend { writeBend(bend) }
        if n.grace { u8(3); u8(6); u8(1); u8(1); u8(0) }
        if let s = n.slideMask { u8(s) }
        if let h = n.harmonicType {
            u8(h)
            if h == 2 { u8(0); u8(0); u8(1) }
            if h == 3 { u8(12) }
        }
    }

    private mutating func writeBend(_ points: [(position: Int, value: Int)]) {
        u8(1); i32(points.map(\.value).max() ?? 0); i32(points.count)
        for p in points { i32(p.position); i32(p.value); u8(0) }
    }
}
