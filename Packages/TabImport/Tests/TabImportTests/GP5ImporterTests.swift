import Foundation
import Testing
import TabModel
@testable import TabImport

struct GP5ImporterTests {
    typealias W = GP5TestWriter

    /// Two tracks (lead in drop D with capo 1, drums), three bars:
    /// bar 1: 4/4 repeat start, marker "Intro": quarters with techniques, chord diagram + text, tempo change on beat 3
    /// bar 2: repeat end x2, endings 1+2: eighth triplets (tie, dead), dotted quarter rest, half note with hammer origin
    /// bar 3: 3/4 inherited denominator: destination of the hammer, beat effects, second voice
    static func fixture(_ version: W.Version) -> Data {
        var w = W(version: version)
        w.title = "GP5 Solo"; w.artist = "Tester"; w.album = "Fixtures"; w.tempo = 100
        w.headers = [
            W.HeaderSpec(numerator: 4, denominator: 4, repeatOpen: true, marker: "Intro", keySignature: true),
            W.HeaderSpec(repeatClose: 2, alternativeMask: 0b11),
            W.HeaderSpec(numerator: 3),
        ]
        w.tracks = [
            W.TrackSpec(name: "Lead", tuning: [64, 59, 55, 50, 45, 38], capo: 1),
            W.TrackSpec(name: "Drums", percussion: true),
        ]
        // Real files store drum sounds as MIDI keys in the fret field (82 = shaker): beyond any fret range.
        let drumBar: (voice1: [W.BeatSpec], voice2: [W.BeatSpec]) = ([W.BeatSpec(durationCode: -2, notes: [W.NoteSpec(string: 1, fret: 82)])], [])
        w.measures = [
            [
                ([
                    W.BeatSpec(notes: [W.NoteSpec(string: 6, fret: 0, palmMute: true, withDynamicsFingeringAndPercent: true)]),
                    W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 12, vibrato: true, bend: [(0, 0), (30, 100), (60, 100)])], chord: true),
                    W.BeatSpec(notes: [W.NoteSpec(string: 2, fret: 10, ghost: true, slideMask: 0x02)], tempo: 140, text: "go!"),
                    W.BeatSpec(notes: [W.NoteSpec(string: 3, fret: 9, letRing: true, harmonicType: 2), W.NoteSpec(string: 4, fret: 12, harmonicType: 1)], oldChord: true),
                ], []),
                drumBar,
            ],
            [
                ([
                    W.BeatSpec(durationCode: 1, tupletCode: 3, notes: [W.NoteSpec(string: 2, fret: 7, grace: true)]),
                    W.BeatSpec(durationCode: 1, tupletCode: 3, notes: [W.NoteSpec(string: 2, fret: 99, type: 2)]),
                    W.BeatSpec(durationCode: 1, tupletCode: 3, notes: [W.NoteSpec(string: 5, fret: 0, type: 3)], breakSecondaryBeams: true),
                    W.BeatSpec(durationCode: 0, dotted: true, rest: true),
                    W.BeatSpec(durationCode: 0, dotted: true, notes: [W.NoteSpec(string: 1, fret: 5, hammer: true)]),
                ], []),
                drumBar,
            ],
            [
                ([
                    W.BeatSpec(notes: [W.NoteSpec(string: 1, fret: 7)], beatEffects: true),
                    W.BeatSpec(durationCode: -1, rest: true),
                ], [
                    W.BeatSpec(durationCode: -1, dotted: true, notes: [W.NoteSpec(string: 6, fret: 3)]),
                ]),
                ([W.BeatSpec(durationCode: -1, dotted: true, empty: true)], [W.BeatSpec(durationCode: -1, dotted: true, empty: true)]),
            ],
        ]
        return w.data()
    }

    private func load(_ version: W.Version) throws -> Song {
        try GP5Importer().importSong(from: Self.fixture(version))
    }

    @Test(arguments: [W.Version.v500, .v510])
    func readsMetadataAndTracks(version: W.Version) throws {
        let song = try load(version)
        #expect(song.title == "GP5 Solo")
        #expect(song.artist == "Tester")
        #expect(song.album == "Fixtures")
        #expect(song.tracks.map(\.name) == ["Lead", "Drums"])
        #expect(song.tracks[0].tuning == [64, 59, 55, 50, 45, 38])
        #expect(song.tracks[0].capo == 1)
        #expect(song.tracks[1].isPercussion)
        #expect(song.defaultTrackIndex == 0)
        #expect(song.tracks.allSatisfy { $0.bars.count == 3 })
    }

    @Test(arguments: [W.Version.v500, .v510])
    func readsBarStructure(version: W.Version) throws {
        let bars = try load(version).masterBars
        #expect(bars[0].timeSignature == .fourFour)
        #expect(bars[0].isRepeatStart)
        #expect(bars[0].marker == "Intro")
        #expect(bars[1].timeSignature == .fourFour)          // inherited
        #expect(bars[1].repeatCount == 2)
        #expect(bars[1].alternateEndings == [1, 2])
        #expect(bars[2].timeSignature == TimeSignature(3, 4)) // denominator inherited
        #expect(bars[2].alternateEndings.isEmpty)
    }

    @Test(arguments: [W.Version.v500, .v510])
    func readsTempoFromHeaderAndMixTable(version: W.Version) throws {
        let tempos = try load(version).tempoChanges
        #expect(tempos == [
            TempoChange(barIndex: 0, offset: .zero, bpm: 100),
            TempoChange(barIndex: 0, offset: Fraction(1, 2), bpm: 140),
        ])
    }

    @Test(arguments: [W.Version.v500, .v510])
    func readsNotesAndTechniques(version: W.Version) throws {
        let beats = try load(version).tracks[0].bars[0].voices[0].beats
        #expect(beats.count == 4)
        #expect(beats[0].notes == [Note(string: 6, fret: 0, techniques: Techniques(isPalmMuted: true))])

        let bent = try #require(beats[1].notes.first)
        #expect(bent.string == 1 && bent.fret == 12)
        #expect(bent.techniques.vibrato == .slight)
        #expect(bent.techniques.bend == Bend(points: [.init(position: 0, cents: 0), .init(position: 0.5, cents: 200), .init(position: 1, cents: 200)]))

        let slid = try #require(beats[2].notes.first)
        #expect(slid.techniques.isGhost)
        #expect(slid.techniques.slides == [.legato])

        #expect(beats[3].notes.map(\.string) == [3, 4])
        #expect(beats[3].notes[0].techniques.harmonic == .artificial)
        #expect(beats[3].notes[0].techniques.isLetRing)
        #expect(beats[3].notes[1].techniques.harmonic == .natural)
    }

    @Test(arguments: [W.Version.v500, .v510])
    func readsRhythmsTiesAndDeadNotes(version: W.Version) throws {
        let beats = try load(version).tracks[0].bars[1].voices[0].beats
        #expect(beats.count == 5)
        #expect(beats[0].duration == Duration(.eighth, tuplet: .triplet))
        // Tie: fret comes from the previous note on the same string, not from the file.
        #expect(beats[1].notes.first?.fret == 7)
        #expect(beats[1].notes.first?.techniques.isTieDestination == true)
        #expect(beats[2].notes.first?.techniques.isDeadNote == true)
        #expect(beats[3].isRest)
        #expect(beats[3].duration == Duration(.quarter, dots: 1))
        #expect(beats[4].notes.first?.techniques.isHammerPullOrigin == true)
        let total = beats.reduce(Fraction.zero) { $0 + $1.duration.wholeNotes }
        #expect(total == Fraction(1))
    }

    @Test(arguments: [W.Version.v500, .v510])
    func marksHammerDestinationAcrossBarsAndReadsSecondVoice(version: W.Version) throws {
        let bar = try load(version).tracks[0].bars[2]
        let destination = try #require(bar.voices[0].beats[0].notes.first)
        #expect(destination.techniques.isHammerPullDestination)
        #expect(destination.techniques.vibrato == .wide)       // from beat effects
        #expect(bar.voices.count == 2)
        #expect(bar.voices[1].beats.first?.notes.first == Note(string: 6, fret: 3))
    }

    @Test(arguments: [W.Version.v500, .v510])
    func drumTrackKeepsRhythmOnly(version: W.Version) throws {
        let drums = try load(version).tracks[1]
        #expect(drums.isPercussion)
        #expect(drums.bars[0].voices[0].beats.map(\.duration) == [Duration(.whole)])
        #expect(drums.bars.allSatisfy { $0.voices.allSatisfy { $0.beats.allSatisfy(\.notes.isEmpty) } })
    }

    @Test(arguments: [W.Version.v500, .v510])
    func dropsEmptySecondVoice(version: W.Version) throws {
        let drums = try load(version).tracks[1]
        #expect(drums.bars[0].voices.count == 1)
        #expect(drums.bars[2].voices.count == 1)
    }

    @Test func canImportChecksVersionString() {
        #expect(GP5Importer().canImport(Self.fixture(.v500)))
        #expect(GP5Importer().canImport(Self.fixture(.v510)))
        #expect(!GP5Importer().canImport(GPIFFixtures.gpFile("<GPIF/>")))
        #expect(!GP5Importer().canImport(Data()))
    }

    @Test func rejectsOtherVersions() {
        var bytes = [UInt8](Self.fixture(.v500))
        let gp4 = Array("FICHIER GUITAR PRO v4.06".utf8)
        bytes.replaceSubrange(1..<1 + gp4.count, with: gp4)
        #expect(throws: TabImportError.unsupportedVersion("FICHIER GUITAR PRO v4.06")) {
            try GP5Importer().importSong(from: Data(bytes))
        }
    }

    @Test(arguments: [40, 400, 2000])
    func truncatedFileIsInvalidContentNotACrash(length: Int) {
        let data = Self.fixture(.v510).prefix(length)
        #expect {
            try GP5Importer().importSong(from: Data(data))
        } throws: { error in
            if case .invalidContent = error as? TabImportError { return true }
            return false
        }
    }

    @Test func serviceRoutesGP5() throws {
        #expect(try TabImportService.standard.importSong(from: Self.fixture(.v510), fileExtension: "gp5").title == "GP5 Solo")
        #expect(TabImportService.standard.supportedExtensions == ["gp", "gp5"])
    }
}
