import TabModel

/// Language-neutral texts shown after an import to check the file was read correctly.
public enum SongText {
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Note name of a MIDI pitch, without octave ("E", "F#").
    public static func noteName(_ midi: Int) -> String { names[((midi % 12) + 12) % 12] }

    /// Tuning from the lowest string to the highest, as guitarists read it: "E A D G B E", "D A D G B E".
    public static func tuning(_ track: Track) -> String {
        track.tuning.reversed().map(noteName).joined(separator: " ")
    }

    /// Tempo for display: "120", "92.5".
    public static func tempo(_ bpm: Double) -> String {
        let rounded = (bpm * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }
}
