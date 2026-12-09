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
///
/// Every number read from the file is validated before use: a malformed file must produce
/// a `TabImportError`, never a crash.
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
        guard masterBarNodes.count <= 10_000 else { throw .invalidContent("too many bars") }
        var masterBars: [MasterBar] = []
        for node in masterBarNodes {
            masterBars.append(try masterBar(node, previous: masterBars.last))
        }

        // Each track may have several staves; MasterBar/Bars lists one bar per staff, in track order.
        let trackNodes = root["Tracks"]?.children("Track") ?? []
        var tracks: [Track] = []
        var staffOffset = 0
        for trackNode in trackNodes {
            let (header, hasTablature) = try trackHeader(trackNode)
            var track = header
            let barIDs = masterBarNodes.map { $0["Bars"]?.intList ?? [] }
            if hasTablature {
                track.bars = try trackBars(barIDs: barIDs, staff: staffOffset, stringCount: track.stringCount, name: track.name)
            } else {
                // Not practised (drums, keys, vocals): keep rhythm only, never fail the song because of it.
                track.bars = (try? trackBars(barIDs: barIDs, staff: staffOffset, stringCount: nil, name: track.name))
                    ?? Array(repeating: Bar(), count: masterBars.count)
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

    /// `stringCount == nil` reads rhythm only (notes dropped), for tracks without tablature.
    private func trackBars(barIDs: [[Int]], staff: Int, stringCount: Int?, name: String) throws(TabImportError) -> [Bar] {
        var result: [Bar] = []
        for (barIndex, ids) in barIDs.enumerated() {
            guard staff < ids.count else {
                throw .invalidContent("master bar \(barIndex + 1) has no bar for track \(name)")
            }
            guard let barNode = bars[ids[staff]] else { throw .invalidContent("missing bar \(ids[staff])") }
            // Simile marks: the bar repeats the previous one (or the one two bars back).
            let mark = barNode["SimileMark"]?.trimmedText ?? ""
            let back = mark == "Simple" ? 1 : (mark == "FirstOfDouble" || mark == "SecondOfDouble") ? 2 : 0
            if back > 0, barIndex >= back {
                result.append(result[barIndex - back])
            } else {
                result.append(try bar(barNode, stringCount: stringCount))
            }
        }
        return result
    }

    // MARK: - Structure

    private func masterBar(_ node: XMLNode, previous: MasterBar?) throws(TabImportError) -> MasterBar {
        var result = MasterBar(timeSignature: previous?.timeSignature ?? .fourFour)
        if let time = node["Time"]?.trimmedText {
            let parts = time.split(separator: "/").compactMap { Int($0) }
            guard parts.count == 2, let signature = TimeSignature(validating: parts[0], parts[1]) else {
                throw .invalidContent("time signature \(time)")
            }
            result.timeSignature = signature
        }
        if let repeatNode = node["Repeat"] {
            result.isRepeatStart = repeatNode.attributes["start"] == "true"
            if repeatNode.attributes["end"] == "true" {
                let count = repeatNode.attributes["count"].flatMap { Int($0) } ?? 2
                result.repeatCount = min(max(count, 2), 99)
            }
        }
        result.alternateEndings = (node["AlternateEndings"]?.intList ?? []).filter { (1...8).contains($0) }
        let marker = node["Section", "Text"]?.trimmedText ?? ""
        result.marker = marker.isEmpty ? nil : marker
        result.tripletFeel = switch node["TripletFeel"]?.trimmedText {
        case "Triplet8th": .eighth
        case "Triplet16th": .sixteenth
        default: .none
        }
        return result
    }

    private func tempoChanges(_ masterBars: [MasterBar]) -> [TempoChange] {
        let automations = root["MasterTrack", "Automations"]?.children("Automation") ?? []
        let changes = automations.compactMap { node -> TempoChange? in
            guard node["Type"]?.trimmedText == "Tempo",
                  let barIndex = node["Bar"]?.intValue, masterBars.indices.contains(barIndex)
            else { return nil }
            let values = (node["Value"]?.trimmedText ?? "").split(separator: " ").compactMap { Double($0) }
            guard let bpm = values.first, bpm.isFinite, (1...1000).contains(bpm) else { return nil }
            // Second value = beat unit of the tempo marking; normalize to quarter notes.
            let unit = values.count > 1 && values[1].isFinite ? values[1] : 2
            let unitFactor: Double = switch unit {
            case 1: 0.5   // eighth
            case 3: 1.5   // dotted quarter
            case 4: 2     // half
            case 5: 3     // dotted half
            default: 1    // quarter
            }
            // Position is a ratio (0...1) of the bar length.
            let rawRatio = node["Position"]?.doubleValue ?? 0
            let ratio = rawRatio.isFinite ? min(max(rawRatio, 0), 1) : 0
            let offset = Fraction(Int((ratio * 960).rounded()), 960) * masterBars[barIndex].timeSignature.barLength
            return TempoChange(barIndex: barIndex, offset: offset, bpm: bpm * unitFactor)
        }
        return changes.sorted { ($0.barIndex, $0.offset) < ($1.barIndex, $1.offset) }
    }

    /// Returns the track without bars, and whether it has a playable tablature.
    private func trackHeader(_ node: XMLNode) throws(TabImportError) -> (Track, Bool) {
        let name = node["Name"]?.trimmedText ?? ""
        let pitches = node.property("Tuning")?["Pitches"]?.intList ?? []
        guard pitches.count <= Track.maxStrings, pitches.allSatisfy(Track.pitchRange.contains) else {
            throw .invalidContent("tuning of track \(name)")
        }
        let capo = node.property("CapoFret")?["Fret"]?.intValue ?? 0
        guard Track.capoRange.contains(capo) else { throw .invalidContent("capo \(capo) on track \(name)") }

        let type = node["InstrumentSet", "Type"]?.trimmedText.lowercased() ?? ""
        let tuning = pitches.isEmpty ? Track.standardTuning : Array(pitches.reversed())
        let instrument: InstrumentKind
        if type.contains("drum") || type.contains("percussion") {
            instrument = .drums
        } else if type.contains("bass") {
            instrument = .bass
        } else if type.contains("guitar") {
            instrument = .guitar
        } else if type.isEmpty {
            instrument = pitches.isEmpty ? .other : Track.guessInstrument(tuning: tuning)
        } else {
            instrument = .other
        }
        let hasTablature = !pitches.isEmpty && instrument != .drums
        // GPIF lists pitches from the lowest string; TabModel index 0 is the highest.
        return (Track(name: name, tuning: tuning, capo: capo, instrument: instrument), hasTablature)
    }

    private func bar(_ barNode: XMLNode, stringCount: Int?) throws(TabImportError) -> Bar {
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

    private func beat(_ node: XMLNode, stringCount: Int?) throws(TabImportError) -> Beat {
        guard let rhythmID = node["Rhythm"]?.attributes["ref"].flatMap({ Int($0) }),
              let rhythmNode = rhythms[rhythmID]
        else { throw .invalidContent("beat without rhythm") }
        var noteList: [Note] = []
        if let stringCount {
            for id in node["Notes"]?.intList ?? [] {
                guard let noteNode = notes[id] else { throw .invalidContent("missing note \(id)") }
                noteList.append(try note(noteNode, stringCount: stringCount))
            }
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
        guard (0...Duration.maxDots).contains(dots) else { throw .invalidContent("\(dots) dots") }
        var tuplet = Tuplet.none
        if let tupletNode = node["PrimaryTuplet"] {
            guard let num = tupletNode.attributes["num"].flatMap({ Int($0) }),
                  let den = tupletNode.attributes["den"].flatMap({ Int($0) }),
                  let valid = Tuplet(validating: num, inTimeOf: den)
            else { throw .invalidContent("tuplet") }
            tuplet = valid
        }
        return Duration(value, dots: dots, tuplet: tuplet)
    }

    // MARK: - Notes

    private func note(_ node: XMLNode, stringCount: Int) throws(TabImportError) -> Note {
        guard let gpString = node.property("String")?["String"]?.intValue,
              let fret = node.property("Fret")?["Fret"]?.intValue
        else { throw .invalidContent("note without string or fret") }
        // GPIF string 0 = lowest string; TabModel string 1 = highest. Check before subtracting.
        guard (0..<stringCount).contains(gpString) else { throw .invalidContent("string \(gpString) out of range") }
        guard Track.fretRange.contains(fret) else { throw .invalidContent("fret \(fret) out of range") }
        let string = stringCount - gpString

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
    /// Non-finite or absurd values are clamped, never converted blindly.
    private func bend(_ node: XMLNode) -> Bend? {
        guard node.property("Bended")?["Enable"] != nil else { return nil }
        func value(_ name: String) -> Double? {
            guard let v = node.property(name)?["Float"]?.doubleValue, v.isFinite else { return nil }
            return v
        }
        func cents(_ v: Double) -> Int { Int((min(max(v, -1200), 1200) * 2).rounded()) }
        func position(_ v: Double) -> Double { min(max(v, 0), 100) / 100 }

        var points = [Bend.Point(position: position(value("BendOriginOffset") ?? 0), cents: cents(value("BendOriginValue") ?? 0))]
        if let middle = value("BendMiddleValue") {
            let first = value("BendMiddleOffset1") ?? 50
            points.append(.init(position: position(first), cents: cents(middle)))
            if let second = value("BendMiddleOffset2"), second != first {
                points.append(.init(position: position(second), cents: cents(middle)))
            }
        }
        points.append(.init(position: position(value("BendDestinationOffset") ?? 100), cents: cents(value("BendDestinationValue") ?? 0)))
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
