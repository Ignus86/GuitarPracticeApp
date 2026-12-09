# TabModel

**Purpose:** pure data model of a tablature. No dependencies, no I/O, no audio.

**Platforms:** iOS, macOS, Linux, Windows (pure Swift, no Apple frameworks).

**Public interface:**
- `Song` — title, artist, `masterBars`, `tempoChanges`, `tracks`, `initialTempo`, `defaultTrackIndex`.
- `MasterBar` — time signature, repeat start, repeat count, alternate endings, marker (shared by all tracks).
- `TempoChange` — bar index + offset (whole notes) + BPM (quarter notes/min).
- `Track` — name, `tuning` (MIDI, index 0 = string 1 = highest), capo, `bars`, `midiPitch(string:fret:)`.
- `Bar` → `Voice` → `Beat` (duration + notes; no notes = rest, several = chord) → `Note` (string 1-based, fret, `Techniques`).
- `Techniques` — tie, hammer-on/pull-off, bend (cents curve), slides, palm mute, vibrato, dead note, ghost, harmonic, let ring.
- `Duration` (`NoteValue`, dots, `Tuplet`) with exact `wholeNotes` as `Fraction`.
- `InstrumentKind` (guitar, bass, drums, other), `TripletFeel` per master bar.
- `TabModelInfo.schemaVersion` for persistence migrations. All types are `Sendable`, `Hashable`, `Codable`.

**Persistence:** `schemaVersion` is not stored inside `Song`; Persistence must save `{schemaVersion, song}` and migrate on load. Decoding validates `Fraction`, `Tuplet`, `TimeSignature` and clamps dots, so a damaged file throws instead of crashing.

**Conventions:** positions and durations are exact `Fraction`s of a whole note; tempo is quarter notes per minute.

**Tests:**

```sh
cd Packages/TabModel
swift test
```
