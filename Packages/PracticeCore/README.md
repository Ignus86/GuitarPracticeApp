# PracticeCore

**Purpose:** the practice session logic, orchestrating Timeline, PitchDSP, Scoring (and TabSynth config) through small adapters and protocols. Pure Swift, no audio I/O.

**Public interface:**
- `PracticeSession(song:phrase:settings:config:sampleRate:latency:store:detector:now:)` — `start(at:)`, `process(_:at:)` (clean input samples with their stream time), `tick(now:) -> PracticeSnapshot`, `pause()`, `resume(at:)`, `stop()`, `clicks(from:to:)` (count-in + metronome for the AudioEngine), `passStart(_:)`, `effectiveBPM`, `countInDuration`.
- `PracticeState` — ready, countIn, playing(pass), paused, finished. `PracticeSnapshot` — state, phrase time, count-in beats left, live results (stabilized), finished passes.
- `Phrase` (song, track, bars, name), `PracticeSettings` (speed 40–120%, difficulty, loop, metronome, guide), `Attempt` (date, phrase, speed, BPM, difficulty, pass, per-note results).
- `AttemptStore` protocol (implemented by Persistence; `InMemoryAttemptStore` for tests/previews).
- `NoteDetecting` protocol + `TranscriberDetector` (PitchDSP adapter); `ScoringAdapter` (Timeline → `ScoringNote`, `DetectedNote` → `PlayedEvent`).
- `PracticeConfig` — the single configuration file (`Config/PracticeConfig.json`): Timeline, PitchDSP, Scoring, TabSynth settings, count-in bars, live margin. Partial files keep defaults for missing keys; values are validated.

**Rules:**
- Stream time = the audio clock shared with AudioEngine. Detected notes are shifted by `-latency` (measured round trip).
- Count-in of `countInBars` bars of the phrase's first time signature and tempo.
- Loop: passes follow each other without a gap; each pass is scored and saved separately; extra notes in the last window of a looping pass are attributed to the next pass.
- Live: `judgedUntil = phrase time − detector delay − margin`, results stabilized so shown outcomes never change.
- Pause abandons the current pass; resume restarts it with a count-in.

**Threading:** not thread-safe; run on the analysis thread.

```sh
cd Packages/PracticeCore && swift test
```
