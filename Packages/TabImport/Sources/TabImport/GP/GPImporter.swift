import Foundation
import TabModel

/// Guitar Pro 7/8 `.gp`: a zip archive containing `Content/score.gpif` (XML, "GPIF").
/// Format knowledge from studying the file structure and public format notes; see docs/DECISIONS.md.
public struct GPImporter: TabImporter {
    public init() {}

    public var fileExtensions: Set<String> { ["gp"] }

    public func canImport(_ data: Data) -> Bool {
        ZipArchive.looksLikeZip(Array(data.prefix(4)))
    }

    public func importSong(from data: Data) throws(TabImportError) -> Song {
        let gpif = try extractScore(from: [UInt8](data))
        return try GPIFReader(root: try XMLNode.parse(Data(gpif))).song()
    }

    private func extractScore(from bytes: [UInt8]) throws(TabImportError) -> [UInt8] {
        do {
            let archive = try ZipArchive(bytes: bytes)
            guard let entry = archive.entry(named: "Content/score.gpif") else {
                throw TabImportError.invalidContent("score.gpif not found in archive")
            }
            return try archive.extract(entry)
        } catch let error as TabImportError {
            throw error
        } catch {
            throw .corruptArchive("\(error)")
        }
    }
}

/// Maps the GPIF XML tree onto TabModel. GPIF stores every object once in flat lists
/// (Bars, Voices, Beats, Notes, Rhythms) referenced by id.
struct GPIFReader {
    let root: XMLNode

    private var bars: [Int: XMLNode] = [:]
    private var voices: [Int: XMLNode] = [:]
    private var beats: [Int: XMLNode] = [:]
    private var notes: [Int: XMLNode] = [:]
    private var rhythms: [Int: XMLNode] = [:]

    init(root: XMLNode) throws(TabImportError) {
        guard root.name == "GPIF" else { throw .invalidContent("root element is \(root.name), expected GPIF") }
        self.root = root
        bars = Self.index(root["Bars"])
        voices = Self.index(root["Voices"])
        beats = Self.index(root["Beats"])
        notes = Self.index(root["Notes"])
        rhythms = Self.index(root["Rhythms"])
    }

    private static func index(_ list: XMLNode?) -> [Int: XMLNode] {
        var map: [Int: XMLNode] = [:]
        for node in list?.children ?? [] {
            if let id = node.attributes["id"].flatMap({ Int($0) }) { map[id] = node }
        }
        return map
    }

    func song() throws(TabImportError) -> Song {
        let masterBarNodes = root["MasterBars"]?.children("MasterBar") ?? []
        guard !masterBarNodes.isEmpty else { throw .invalidContent("no master bars") }
        let masterBars = try masterBarNodes.map { node throws(TabImportError) in try masterBar(node) }

        // Each track may have several staves; MasterBar/Bars lists one bar per staff, in track order.
        let trackNodes = root["Tracks"]?.children("Track") ?? []
        var tracks: [Track] = []
        var staffOffset = 0
        for trackNode in trackNodes {
            var track = trackHeader(trackNode)
            for (barIndex, masterBarNode) in masterBarNodes.enumerated() {
                let barIDs = masterBarNode["Bars"]?.intList ?? []
                guard staffOffset < barIDs.count else {
                    throw .invalidContent("master bar \(barIndex + 1) has no bar for track \(track.name)")
                }
                track.bars.append(try bar(id: barIDs[staffOffset], stringCount: track.stringCount))
            }
            staffOffset += max(trackNode["Staves"]?.children("Staff").count ?? 1, 1)
            tracks.append(track)
        }

        return Song(
            title: root["Score", "Title"]?.trimmedText ?? "",
            artist: root["Score", "Artist"]?.trimmedText ?? "",
            album: root["Score", "Album"]?.trimmedText ?? "",
            masterBars: masterBars,
            tempoChanges: tempoChanges(masterBars),
            tracks: tracks
        )
    }

    // MARK: - Structure

    private func masterBar(_ node: XMLNode) throws(TabImportError) -> MasterBar {
        var result = MasterBar()
        if let time = node["Time"]?.trimmedText {
            let parts = time.split(separator: "/").compactMap { Int($0) }
            guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { throw .invalidContent("time signature \(time)") }
            result.timeSignature = TimeSignature(parts[0], parts[1])
        }
        if let repeatNode = node["Repeat"] {
            result.isRepeatStart = repeatNode.attributes["start"] == "true"
            if repeatNode.attributes["end"] == "true" {
                result.repeatCount = max(Int(repeatNode.attributes["count"] ?? "") ?? 2, 2)
            }
        }
        result.alternateEndings = node["AlternateEndings"]?.intList ?? []
        let marker = node["Section", "Text"]?.trimmedText ?? ""
        result.marker = marker.isEmpty ? nil : marker
        return result
    }

    private func tempoChanges(_ masterBars: [MasterBar]) -> [TempoChange] {
        let automations = root["MasterTrack", "Automations"]?.children("Automation") ?? []
        let changes = automations.compactMap { node -> TempoChange? in
            guard node["Type"]?.trimmedText == "Tempo",
                  let barIndex = node["Bar"]?.intValue, barIndex >= 0, barIndex < masterBars.count
            else { return nil }
            let values = (node["Value"]?.trimmedText ?? "").split(separator: " ").compactMap { Double($0) }
            guard let bpm = values.first, bpm > 0 else { return nil }
            // Second value = beat unit of the tempo marking; normalize to quarter notes.
            let unitFactor: Double = switch values.count > 1 ? Int(values[1]) : 2 {
            case 1: 0.5   // eighth
            case 3: 1.5   // dotted quarter
            case 4: 2     // half
            case 5: 3     // dotted half
            default: 1    // quarter
            }
            // Position is a ratio (0...1) of the bar length.
            let ratio = min(max(node["Position"]?.doubleValue ?? 0, 0), 1)
            let offset = Fraction(Int((ratio * 960).rounded()), 960) * masterBars[barIndex].timeSignature.barLength
            return TempoChange(barIndex: barIndex, offset: offset, bpm: bpm * unitFactor)
        }
        return changes.sorted { ($0.barIndex, $0.offset) < ($1.barIndex, $1.offset) }
    }

    private func trackHeader(_ node: XMLNode) -> Track {
        let pitches = node.property("Tuning")?["Pitches"]?.intList ?? []
        let instrumentType = node["InstrumentSet", "Type"]?.trimmedText.lowercased() ?? ""
        let isPercussion = instrumentType.contains("drum") || instrumentType.contains("percussion")
        return Track(
            name: node["Name"]?.trimmedText ?? "",
            // GPIF lists pitches from the lowest string; TabModel index 0 is the highest.
            tuning: pitches.isEmpty ? Track.standardTuning : pitches.reversed(),
            capo: node.property("CapoFret")?["Fret"]?.intValue ?? 0,
            isPercussion: isPercussion
        )
    }

    private func bar(id: Int, stringCount: Int) throws(TabImportError) -> Bar {
        guard let barNode = bars[id] else { throw .invalidContent("missing bar \(id)") }
        let voiceIDs = (barNode["Voices"]?.intList ?? []).filter { $0 >= 0 }
        var result = Bar()
        for voiceID in voiceIDs {
            guard let voiceNode = voices[voiceID] else { throw .invalidContent("missing voice \(voiceID)") }
            var voice = Voice()
            for beatID in voiceNode["Beats"]?.intList ?? [] {
                guard let beatNode = beats[beatID] else { throw .invalidContent("missing beat \(beatID)") }
                // Grace notes take no rhythmic time in GP; skipped in Alpha 1 (see DECISIONS).
                if beatNode["GraceNotes"] != nil { continue }
                voice.beats.append(try beat(beatNode, stringCount: stringCount))
            }
            result.voices.append(voice)
        }
        return result
    }

    private func beat(_ node: XMLNode, stringCount: Int) throws(TabImportError) -> Beat {
        guard let rhythmID = node["Rhythm"]?.attributes["ref"].flatMap({ Int($0) }),
              let rhythmNode = rhythms[rhythmID]
        else { throw .invalidContent("beat without rhythm") }
        let noteList = try (node["Notes"]?.intList ?? []).map { id throws(TabImportError) in
            guard let noteNode = notes[id] else { throw .invalidContent("missing note \(id)") }
            return try note(noteNode, stringCount: stringCount)
        }
        return Beat(duration: try duration(rhythmNode), notes: noteList)
    }

    private func duration(_ node: XMLNode) throws(TabImportError) -> Duration {
        let names: [String: NoteValue] = [
            "Whole": .whole, "Half": .half, "Quarter": .quarter, "Eighth": .eighth,
            "16th": .sixteenth, "32nd": .thirtySecond, "64th": .sixtyFourth, "128th": .oneTwentyEighth,
        ]
        let valueName = node["NoteValue"]?.trimmedText ?? ""
        guard let value = names[valueName] else { throw .invalidContent("note value \(valueName)") }
        let dots = node["AugmentationDot"]?.attributes["count"].flatMap { Int($0) } ?? 0
        var tuplet = Tuplet.none
        if let tupletNode = node["PrimaryTuplet"],
           let num = tupletNode.attributes["num"].flatMap({ Int($0) }),
           let den = tupletNode.attributes["den"].flatMap({ Int($0) }),
           num > 0, den > 0 {
            tuplet = Tuplet(notes: num, inTimeOf: den)
        }
        return Duration(value, dots: dots, tuplet: tuplet)
    }

    // MARK: - Notes

    private func note(_ node: XMLNode, stringCount: Int) throws(TabImportError) -> Note {
        guard let gpString = node.property("String")?["String"]?.intValue,
              let fret = node.property("Fret")?["Fret"]?.intValue
        else { throw .invalidContent("note without string or fret") }
        // GPIF string 0 = lowest string; TabModel string 1 = highest.
        let string = stringCount - gpString
        guard string >= 1, string <= stringCount else { throw .invalidContent("string \(gpString) out of range") }

        var t = Techniques()
        t.isTieDestination = node["Tie"]?.attributes["destination"] == "true"
        t.isHammerPullOrigin = node.property("HopoOrigin")?["Enable"] != nil
        t.isHammerPullDestination = node.property("HopoDestination")?["Enable"] != nil
        t.isPalmMuted = node.property("PalmMuted")?["Enable"] != nil
        t.isDeadNote = node.property("Muted")?["Enable"] != nil
        t.isGhost = node["AntiAccent"] != nil
        t.isLetRing = node["LetRing"] != nil
        t.vibrato = switch node["Vibrato"]?.trimmedText {
        case "Slight": .slight
        case "Wide": .wide
        default: nil
        }
        t.harmonic = switch node.property("HarmonicType")?["HType"]?.trimmedText {
        case "Natural": .natural
        case "Artificial": .artificial
        case "Pinch": .pinch
        case "Tap": .tapped
        case "Semi": .semi
        case "Feedback": .feedback
        default: nil
        }
        if let flags = node.property("Slide")?["Flags"]?.intValue {
            let map: [(Int, Slide)] = [(0x01, .shift), (0x02, .legato), (0x04, .outDownwards),
                                       (0x08, .outUpwards), (0x10, .inFromBelow), (0x20, .inFromAbove)]
            t.slides = Set(map.filter { flags & $0.0 != 0 }.map(\.1))
        }
        t.bend = bend(node)
        return Note(string: string, fret: fret, techniques: t)
    }

    /// GPIF bend values: 100 = one whole tone (200 cents); offsets are percent of the note duration.
    private func bend(_ node: XMLNode) -> Bend? {
        guard node.property("Bended")?["Enable"] != nil else { return nil }
        func value(_ name: String) -> Double? { node.property(name)?["Float"]?.doubleValue }
        func cents(_ v: Double) -> Int { Int((v * 2).rounded()) }

        var points = [Bend.Point(position: (value("BendOriginOffset") ?? 0) / 100, cents: cents(value("BendOriginValue") ?? 0))]
        if let middle = value("BendMiddleValue") {
            points.append(.init(position: (value("BendMiddleOffset1") ?? 50) / 100, cents: cents(middle)))
            if let second = value("BendMiddleOffset2"), second != value("BendMiddleOffset1") {
                points.append(.init(position: second / 100, cents: cents(middle)))
            }
        }
        points.append(.init(position: (value("BendDestinationOffset") ?? 100) / 100, cents: cents(value("BendDestinationValue") ?? 0)))
        return Bend(points: points)
    }
}

private extension XMLNode {
    /// `<Properties><Property name="...">` lookup (direct child list or anywhere below, for track tuning).
    func property(_ name: String) -> XMLNode? {
        if let direct = self["Properties"]?.children("Property").first(where: { $0.attributes["name"] == name }) {
            return direct
        }
        return firstDescendant { $0.name == "Property" && $0.attributes["name"] == name }
    }

    func firstDescendant(where predicate: (XMLNode) -> Bool) -> XMLNode? {
        for child in children {
            if predicate(child) { return child }
            if let found = child.firstDescendant(where: predicate) { return found }
        }
        return nil
    }
}
