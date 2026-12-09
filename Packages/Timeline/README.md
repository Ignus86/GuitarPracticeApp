# Timeline

**Purpose:** turn a tablature phrase into expected notes with absolute times in seconds, given a track, a range of written bars and a speed factor.

**Platforms:** iOS, macOS, Linux, Windows (pure Swift, depends only on TabModel).

**Public interface:**
- `TimelineBuilder().build(song:trackIndex:bars:speed:) throws(TimelineError) -> Timeline`
- `Timeline` — `notes: [ExpectedNote]` (time order), `bars: [BarTiming]` (playback order), `clicks: [Click]` (metronome), `duration`, `speed`, `scoredNotes`.
- `ExpectedNote` — `time`, `duration`, `pitch` (tuning + capo + fret), `onsetPitch` (pre-bends), `targetPitch` (bent pitch), string, fret, `techniques` (full, for synth/UI), written `barIndex`, `playedBarIndex`, `voice`/`beatIndex`/`noteIndex`, `position`, `attack` (`.picked`/`.legato`), `skipReason`, `isTieContinuation` + `tiedFrom`. `isScored` excludes skipped notes and tie continuations.
- `BarTiming` — start, duration, time signature, tempo segments, triplet feel; `seconds(at:)` converts a written position (for cursors, rests, beat lines). `Timeline.time(playedBar:position:)`.
- `TimelineConfig` — `minBendCentsForTarget` (default 75): smaller bends keep the fretted pitch as target.
- `TimelineError` — `invalidTrack`, `invalidBarRange`, `invalidSpeed`, `repeatsTooLong`, `emptyPhrase`.

**Rules:**
- Repeats and alternate endings are expanded **only inside the chosen range**; a repeat whose start lies before the range restarts at the range start; a range starting in ending N starts on pass N; a range ending on a repeat close inside an ending stops there. Passes = max(repeat count, highest ending number).
- Tempo in force at the range start comes from the full tempo map; tempo changes inside bars apply on every pass.
- Ties: a tie destination adjacent in time to a note with the same fret on the same string and voice extends it; it stays in `notes` as a continuation (drawn, not scored).
- Overfull bars are clipped at the time-signature length; incomplete bars keep the full length.
- Hammer-on/pull-off destinations and notes reached by a legato slide get `attack = .legato` (weak onset expected).
- Chords (two or more new pitched attacks in one beat, or across voices), dead, ghost notes and harmonics are kept for display but not scored. Held (tied) and dead notes do not make a chord.
- Triplet feel swings straight-written positions (first of each pair = 2/3); tuplets and metronome clicks stay straight.
- One click per time-signature beat (6/8 = six clicks), downbeat flagged.

**Tests:**

```sh
cd Packages/Timeline
swift test
```
