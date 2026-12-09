import Foundation
import Testing
import TabModel
@testable import TabImport

struct GPImporterTests {
    private func importFixture() throws -> Song {
        try GPImporter().importSong(from: GPIFFixtures.gpFile(GPIFFixtures.fullSong))
    }

    private func leadBeats(_ song: Song, bar: Int) -> [Beat] {
        song.tracks[1].bars[bar].voices[0].beats
    }

    @Test func readsMetadataAndTracks() throws {
        let song = try importFixture()
        #expect(song.title == "Test Solo")
        #expect(song.artist == "Tester")
        #expect(song.album == "Fixtures")
        #expect(song.tracks.map(\.name) == ["Drums", "Lead"])
        #expect(song.tracks[0].isPercussion)
        #expect(!song.tracks[1].isPercussion)
        #expect(song.defaultTrackIndex == 1)
        #expect(song.tracks.allSatisfy { $0.bars.count == 3 })
    }

    @Test func readsTuningHighestStringFirstAndCapo() throws {
        let lead = try importFixture().tracks[1]
        #expect(lead.tuning == [64, 59, 55, 50, 45, 38])
        #expect(lead.capo == 2)
        #expect(lead.midiPitch(string: 6, fret: 0) == 40)
    }

    @Test func readsBarStructure() throws {
        let bars = try importFixture().masterBars
        #expect(bars.count == 3)
        #expect(bars[0].isRepeatStart && !bars[0].isRepeatEnd)
        #expect(bars[1].repeatCount == 2)
        #expect(bars[1].alternateEndings == [1])
        #expect(bars[2].alternateEndings == [2])
        #expect(bars[2].timeSignature == TimeSignature(6, 8))
        #expect(bars[2].marker == "Outro")
        #expect(bars[0].marker == nil)
    }

    @Test func readsTempoMapNormalizedToQuarterNotes() throws {
        let tempos = try importFixture().tempoChanges
        #expect(tempos == [
            TempoChange(barIndex: 0, offset: .zero, bpm: 120),
            // 180 eighths/min = 90 quarters/min, at half of a 6/8 bar = 3/8 whole notes.
            TempoChange(barIndex: 2, offset: Fraction(3, 8), bpm: 90),
        ])
    }

    @Test func mapsStringsFretsAndDurations() throws {
        let beats = leadBeats(try importFixture(), bar: 0)
        #expect(beats.count == 4)
        #expect(beats.allSatisfy { $0.duration == Duration(.quarter) })
        #expect(beats[0].notes == [Note(string: 6, fret: 0, techniques: Techniques(isPalmMuted: true))])
        #expect(beats[1].notes.first?.string == 1)
        #expect(beats[1].notes.first?.fret == 12)
        #expect(beats[3].isChord)
        #expect(beats[3].notes.map(\.string) == [2, 3])
    }

    @Test func readsTechniques() throws {
        let beats = leadBeats(try importFixture(), bar: 0)
        let bent = try #require(beats[1].notes.first).techniques
        #expect(bent.bend == Bend(points: [.init(position: 0, cents: 0), .init(position: 0.6, cents: 200)]))
        #expect(bent.vibrato == .wide)
        #expect(bent.isHammerPullOrigin)

        let slid = try #require(beats[2].notes.first).techniques
        #expect(slid.isHammerPullDestination)
        #expect(slid.slides == [.legato])

        #expect(beats[3].notes[0].techniques.harmonic == .natural)
        let dead = beats[3].notes[1].techniques
        #expect(dead.isDeadNote && dead.isGhost && dead.isLetRing)
    }

    @Test func readsTupletsAndDotsAndRests() throws {
        let beats = leadBeats(try importFixture(), bar: 1)
        #expect(beats.allSatisfy { $0.isRest })
        #expect(beats[0].duration == Duration(.eighth, tuplet: .triplet))
        #expect(beats[3].duration == Duration(.half, dots: 1))
        let total = beats.reduce(Fraction.zero) { $0 + $1.duration.wholeNotes }
        #expect(total == Fraction(1))
    }

    @Test func readsTiesAndSkipsGraceNotes() throws {
        let beats = leadBeats(try importFixture(), bar: 2)
        #expect(beats.count == 2)
        let tied = try #require(beats[0].notes.first)
        #expect(tied.techniques.isTieDestination)
        #expect(tied.techniques.slides == [.shift, .inFromBelow])
        #expect(beats[1].isRest)
    }

    @Test func missingScoreIsInvalidContent() {
        var writer = TestZipWriter()
        writer.add("VERSION", "7.0")
        #expect(throws: TabImportError.invalidContent("score.gpif not found in archive")) {
            try GPImporter().importSong(from: writer.data())
        }
    }

    @Test func malformedXMLIsInvalidContent() {
        let data = GPIFFixtures.gpFile("<GPIF><Score></GPIF>")
        #expect {
            try GPImporter().importSong(from: data)
        } throws: { error in
            if case .invalidContent = error as? TabImportError { return true }
            return false
        }
    }

    @Test func wrongRootIsInvalidContent() {
        #expect(throws: TabImportError.invalidContent("root element is Foo, expected GPIF")) {
            try GPImporter().importSong(from: GPIFFixtures.gpFile("<Foo/>"))
        }
    }

    @Test func corruptZipIsCorruptArchive() {
        var writer = TestZipWriter()
        writer.add("Content/score.gpif", GPIFFixtures.fullSong)
        let data = writer.data(corruptCRC: true)
        #expect {
            try GPImporter().importSong(from: data)
        } throws: { error in
            if case .corruptArchive = error as? TabImportError { return true }
            return false
        }
    }

    @Test func danglingReferenceIsInvalidContent() {
        let broken = GPIFFixtures.fullSong.replacingOccurrences(of: "<Beats>1 2 3 4</Beats>", with: "<Beats>1 2 3 99</Beats>")
        #expect(throws: TabImportError.invalidContent("missing beat 99")) {
            try GPImporter().importSong(from: GPIFFixtures.gpFile(broken))
        }
    }
}

struct TabImportServiceTests {
    @Test func picksImporterByExtensionAndContent() throws {
        let data = GPIFFixtures.gpFile(GPIFFixtures.fullSong)
        #expect(try TabImportService.standard.importSong(from: data, fileExtension: "GP").title == "Test Solo")
        // Wrong extension, but content is recognized.
        #expect(try TabImportService.standard.importSong(from: data, fileExtension: "bin").title == "Test Solo")
        #expect(TabImportService.standard.supportedExtensions.contains("gp"))
    }

    @Test func unknownFormatIsReported() {
        #expect(throws: TabImportError.unsupportedFormat(fileExtension: "txt")) {
            try TabImportService.standard.importSong(from: Data("hello".utf8), fileExtension: ".txt")
        }
    }

    @Test func gpxIsReportedAsUnsupportedVersion() {
        #expect(throws: TabImportError.unsupportedVersion("Guitar Pro 6 (.gpx)")) {
            try TabImportService.standard.importSong(from: Data("BCFZ....".utf8), fileExtension: "gpx")
        }
    }

    @Test func songWithoutTracksIsRejected() {
        let empty = """
        <GPIF><Score><Title>x</Title></Score><MasterBars><MasterBar><Time>4/4</Time><Bars></Bars></MasterBar></MasterBars></GPIF>
        """
        #expect(throws: TabImportError.noTracks) {
            try TabImportService.standard.importSong(from: GPIFFixtures.gpFile(empty), fileExtension: "gp")
        }
    }
}
