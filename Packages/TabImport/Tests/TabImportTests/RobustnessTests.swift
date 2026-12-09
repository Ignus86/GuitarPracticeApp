import Foundation
import Testing
import TabModel
@testable import TabImport

/// "A bad file shows a clear message and never crashes the app."
/// Any trap inside an importer would crash the test process, so passing = no crash.
struct FuzzTests {
    @Test(arguments: [GP5TestWriter.Version.v500, .v510])
    func gp5SurvivesTruncationAtEveryOffset(version: GP5TestWriter.Version) {
        let bytes = [UInt8](GP5ImporterTests.fixture(version))
        // The last byte (final line break) is optional, so stop one byte short.
        for length in 0..<bytes.count - 1 {
            #expect(throws: TabImportError.self) { try GP5Importer().importSong(from: Data(bytes.prefix(length))) }
        }
    }

    @Test(arguments: [GP5TestWriter.Version.v500, .v510])
    func gp5SurvivesEveryFlippedByte(version: GP5TestWriter.Version) {
        let original = [UInt8](GP5ImporterTests.fixture(version))
        for mask: UInt8 in [0xFF, 0x80, 0x01] {
            for i in original.indices {
                var bytes = original
                bytes[i] ^= mask
                _ = try? GP5Importer().importSong(from: Data(bytes))
            }
        }
    }

    @Test func gpifSurvivesDigitInjection() {
        // Replacing characters with "9" turns small numbers into huge ones and breaks references.
        let original = Array(GPIFFixtures.fullSong.utf8)
        for i in stride(from: 0, to: original.count, by: 3) {
            var bytes = original
            bytes[i] = UInt8(ascii: "9")
            _ = try? GPImporter().importSong(from: GPIFFixtures.gpFile(String(decoding: bytes, as: UTF8.self)))
        }
    }

    @Test func inflateSurvivesEveryFlippedByte() {
        let original = DeflateFixtures.bytes(DeflateFixtures.longDeflated)
        for i in original.indices {
            for mask: UInt8 in [0xFF, 0x10] {
                var bytes = original
                bytes[i] ^= mask
                _ = try? Inflate.decompress(bytes)
            }
        }
    }

    @Test func zipSurvivesTruncationAndFlips() {
        let original = [UInt8](GPIFFixtures.gpFile(GPIFFixtures.fullSong))
        for length in stride(from: 0, to: original.count, by: 7) {
            _ = try? GPImporter().importSong(from: Data(original.prefix(length)))
        }
        // Headers and central directory live in the first/last bytes.
        let headerOffsets = Array(0..<64) + Array(max(0, original.count - 160)..<original.count)
        for i in headerOffsets {
            var bytes = original
            bytes[i] ^= 0xFF
            _ = try? GPImporter().importSong(from: Data(bytes))
        }
    }
}

struct HostileValueTests {
    private func importReplacing(_ find: String, with replacement: String) throws -> Song {
        let gpif = GPIFFixtures.fullSong.replacingOccurrences(of: find, with: replacement)
        #expect(gpif != GPIFFixtures.fullSong, "fixture text not found: \(find)")
        return try GPImporter().importSong(from: GPIFFixtures.gpFile(gpif))
    }

    @Test(arguments: [
        ("<Position>0.5</Position>", "<Position>nan</Position>"),
        ("<Position>0.5</Position>", "<Position>-inf</Position>"),
        ("<Value>180 1</Value>", "<Value>inf 1e300</Value>"),
        ("<Value>180 1</Value>", "<Value>180 nan</Value>"),
        ("<Value>120 2</Value>", "<Value>-5 2</Value>"),
        ("<Float>100</Float>", "<Float>1e309</Float>"),
        ("<Float>60</Float>", "<Float>-1e300</Float>"),
        ("<Bar>2</Bar>", "<Bar>9223372036854775807</Bar>"),
        ("count=\"2\"", "count=\"9223372036854775807\""),
        ("<AlternateEndings>1</AlternateEndings>", "<AlternateEndings>-9223372036854775808 0 99</AlternateEndings>"),
    ])
    func nonFiniteOrHugeValuesAreIgnoredOrClamped(find: String, replace: String) throws {
        let song = try importReplacing(find, with: replace)
        #expect(song.tempoChanges.allSatisfy { $0.bpm.isFinite && $0.bpm > 0 })
        #expect(song.masterBars.allSatisfy { $0.repeatCount <= 99 && $0.alternateEndings.allSatisfy((1...8).contains) })
    }

    @Test(arguments: [
        ("<String>0</String>", "<String>-9223372036854775808</String>"),
        ("<String>0</String>", "<String>6</String>"),
        ("<Fret>10</Fret>", "<Fret>9223372036854775807</Fret>"),
        ("<Fret>10</Fret>", "<Fret>-1</Fret>"),
        ("<AugmentationDot count=\"1\"/></Rhythm>\n    <Rhythm id=\"4\">", "<AugmentationDot count=\"1000000\"/></Rhythm>\n    <Rhythm id=\"4\">"),
        ("num=\"3\"", "num=\"0\""),
        ("den=\"2\"", "den=\"1000000\""),
        ("<Time>6/8</Time>", "<Time>6/1000000</Time>"),
        ("<Time>6/8</Time>", "<Time>0/8</Time>"),
        ("<Pitches>38 45 50 55 59 64</Pitches>", "<Pitches>38 45 50 55 59 999</Pitches>"),
        ("<Property name=\"CapoFret\"><Fret>2</Fret>", "<Property name=\"CapoFret\"><Fret>9999</Fret>"),
    ])
    func outOfRangeValuesAreInvalidContent(find: String, replace: String) {
        #expect {
            try importReplacing(find, with: replace)
        } throws: { error in
            if case .invalidContent = error as? TabImportError { return true }
            return false
        }
    }
}

struct MultiTrackTests {
    private func load() throws -> Song {
        try GPImporter().importSong(from: GPIFFixtures.gpFile(MultiTrackFixture.gpif))
    }

    @Test func tracksWithoutTablatureDoNotFailTheSong() throws {
        let song = try load()
        #expect(song.tracks.map(\.name) == ["Piano", "Drums", "Bass", "Gtr"])
        #expect(song.tracks.map(\.instrument) == [.other, .drums, .bass, .guitar])
        // Piano and drums keep their rhythm, without notes.
        #expect(song.tracks[0].bars[0].voices[0].beats.count == 1)
        #expect(!song.tracks[0].hasNotes)
        #expect(!song.tracks[1].hasNotes)
        #expect(song.defaultTrackIndex == 3)
    }

    @Test func multiStaffTrackShiftsBarColumns() throws {
        let song = try load()
        // Columns: piano staff 1, piano staff 2, drums, bass, guitar.
        #expect(song.tracks[2].tuning == [43, 38, 33, 28])
        #expect(song.tracks[2].bars[0].voices[0].beats[0].notes == [Note(string: 3, fret: 3)])
        #expect(song.tracks[3].bars[0].voices[0].beats[0].notes == [Note(string: 5, fret: 3)])
    }

    @Test func simileMarkRepeatsPreviousBar() throws {
        let gtr = try load().tracks[3]
        #expect(gtr.bars[1] == gtr.bars[0])
    }

    @Test func barStructureAndFeel() throws {
        let bars = try load().masterBars
        #expect(bars[0].repeatCount == 3)
        #expect(bars[0].alternateEndings == [2, 3])
        #expect(bars[0].tripletFeel == .eighth)
        #expect(bars[1].timeSignature == TimeSignature(3, 4))   // inherited
        #expect(bars[1].tripletFeel == .none)
    }

    @Test func tempoUnitsAreNormalizedToQuarters() throws {
        #expect(try load().tempoChanges == [
            TempoChange(barIndex: 0, offset: .zero, bpm: 90),             // 60 dotted quarters
            TempoChange(barIndex: 1, offset: .zero, bpm: 100),            // 50 halves
            TempoChange(barIndex: 1, offset: Fraction(3, 8), bpm: 120),   // 40 dotted halves, half of 3/4
        ])
    }
}

struct GP5ExtraTests {
    typealias W = GP5TestWriter

    private func song(_ configure: (inout W) -> Void) throws -> Song {
        var w = W(version: .v510)
        w.headers = [W.HeaderSpec(numerator: 4, denominator: 4)]
        w.tracks = [W.TrackSpec(name: "T")]
        w.measures = [[([W.BeatSpec(durationCode: -2, notes: [W.NoteSpec(string: 1, fret: 0)])], [])]]
        configure(&w)
        return try GP5Importer().importSong(from: w.data())
    }

    @Test(arguments: [(30, InstrumentKind.guitar), (25, .guitar), (33, .bass), (0, .other)])
    func instrumentFromChannelProgram(program: Int, expected: InstrumentKind) throws {
        let s = try song { $0.tracks[0].program = program }
        #expect(s.tracks[0].instrument == expected)
    }

    @Test func tripletFeelIsRead() throws {
        let s = try song { $0.headers[0].tripletFeel = 2 }
        #expect(s.masterBars[0].tripletFeel == .sixteenth)
    }

    @Test func fretOutOfRangeIsInvalidContent() {
        #expect(throws: TabImportError.invalidContent("fret 50 out of range")) {
            try song { $0.measures[0][0].voice1[0].notes[0].fret = 50 }
        }
    }

    @Test func notesOnMissingStringsAreIgnored() throws {
        let s = try song { $0.tracks[0].tuning = [64, 59, 55, 50] }   // 4 strings
        #expect(s.tracks[0].stringCount == 4)
        let s2 = try song {
            $0.tracks[0].tuning = [43, 38, 33, 28]
            $0.measures[0][0].voice1[0].notes = [W.NoteSpec(string: 4, fret: 1)]
        }
        #expect(s2.tracks[0].bars[0].voices[0].beats[0].notes == [Note(string: 4, fret: 1)])
    }

    @Test func otherHarmonicsAndSlideOuts() throws {
        let s = try song {
            $0.measures[0][0].voice1 = [
                W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 12, slideMask: 0x04 | 0x08, harmonicType: 3)]),
                W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 5, harmonicType: 4)]),
                W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 5, harmonicType: 5)]),
                W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 5)]),
            ]
        }
        let notes = s.tracks[0].bars[0].voices[0].beats.map { $0.notes[0] }
        #expect(notes[0].techniques.harmonic == .tapped)
        #expect(notes[0].techniques.slides == [.outDownwards, .outUpwards])
        #expect(notes[1].techniques.harmonic == .pinch)
        #expect(notes[2].techniques.harmonic == .semi)
    }

    @Test func restInterruptsHammerOn() throws {
        let s = try song {
            $0.measures[0][0].voice1 = [
                W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 5, hammer: true)]),
                W.BeatSpec(rest: true),
                W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 7)]),
                W.BeatSpec(rest: true),
            ]
        }
        #expect(s.tracks[0].bars[0].voices[0].beats[2].notes[0].techniques.isHammerPullDestination == false)
    }

    @Test func windows1252TextIsDecoded() throws {
        var reader = BinaryReader(bytes: [3, 0x93, 0x41, 0x94])
        #expect(try reader.byteSizeString(3) == "\u{201C}A\u{201D}")
        var utf8 = BinaryReader(bytes: [2] + Array("è".utf8))
        #expect(try utf8.byteSizeString(2) == "è")
    }
}

struct InflateEdgeTests {
    @Test func distanceBeyondOutputIsRejected() {
        // Fixed Huffman block: length code 257 (3 bytes), distance code 0 (1 back) with empty output.
        // Bits (LSB first): BFINAL=1, BTYPE=01, then 0000001 (257, 7 bits), then 00000 (distance 0).
        #expect(throws: Inflate.Failure.invalidDistance) { try Inflate.decompress([0x03, 0x02, 0x00]) }
    }

    @Test func emptyStoredBlock() throws {
        #expect(try Inflate.decompress([0x01, 0x00, 0x00, 0xFF, 0xFF]) == [])
    }

    @Test func oversubscribedCodeLengthsDoNotCrash() {
        // Dynamic block whose code-length code gives length 1 to all 19 symbols.
        var bits: [Int] = [1, 0, 1]                                   // BFINAL, BTYPE=10
        func put(_ value: Int, _ count: Int) { for i in 0..<count { bits.append((value >> i) & 1) } }
        put(0, 5); put(0, 5); put(15, 4)                               // HLIT, HDIST, HCLEN=19
        for _ in 0..<19 { put(1, 3) }
        bits += [Int](repeating: 0, count: 64)
        var bytes = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (i, bit) in bits.enumerated() where bit == 1 { bytes[i / 8] |= 1 << (i % 8) }
        #expect(throws: (any Error).self) { try Inflate.decompress(bytes) }
    }
}
