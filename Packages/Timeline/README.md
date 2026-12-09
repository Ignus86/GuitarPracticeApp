# Timeline

**Purpose:** turn a tablature phrase into expected notes with absolute times in seconds, given a track, a range of written bars and a speed factor.

**Platforms:** iOS, macOS, Linux, Windows (pure Swift, depends only on TabModel).

**Public interface:**
- `TimelineBuilder().build(song:trackIndex:bars:speed:) throws(TimelineError) -> Timeline`
- `Timeline` — `notes: [ExpectedNote]` (time order), `bars: [BarTiming]` (playback order), `clicks: [Click]` (metronome), `duration`, `speed`, `scoredNotes`.
- `ExpectedNote` — `time`, `duration`, `pitch` (MIDI, tuning + capo + fret), `targetPitch` (bent pitch for bends), string, fret, written `barIndex`, `playedBarIndex`, written `position`, `attack` (`.picked` / `.legato`), `skipReason` (`.chord`, `.deadNote`, `.ghostNote`, `.harmonic`).
- `TimelineError` — `invalidTrack`, `invalidBarRange`, `invalidSpeed`, `repeatsTooLong`.

**Rules:**
- Repeats and alternate endings are expanded **only inside the chosen range**; a repeat whose start lies before the range restarts at the range start.
- Tempo in force at the range start comes from the full tempo map; tempo changes inside bars apply on every pass.
- Ties extend the previous note on the same string and voice (no new expected note).
- Hammer-on/pull-off destinations and notes reached by a legato slide get `attack = .legato` (weak onset expected).
- Chords (in one beat or across voices), dead, ghost notes and harmonics are kept for display but not scored.
- Triplet feel swings note positions (first of each pair = 2/3); metronome clicks stay straight.
- One click per time-signature beat (6/8 = six clicks), downbeat flagged.

**Tests:**

```sh
cd Packages/Timeline
swift test
```
