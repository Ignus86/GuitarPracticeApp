# PracticeCore

**Purpose:** the practice session logic, orchestrating Timeline, PitchDSP, Scoring and TabSynth through small adapters and protocols. Pure Swift, no audio I/O.

**Dependencies:** TabModel, Timeline, TabSynth, PitchDSP, Scoring. Only the App depends on PracticeCore.

**Public interface:**
- `PracticeSession(song:phrase:settings:config:sampleRate:latency:detector:now:)`
  - `start(at:) -> PracticeSchedule?`, `pause(at:)`, `resume(at:) -> PracticeSchedule?`, `stop(at:)`
  - `process(_:at:)` — clean input samples with their **capture** stream time (dropouts are detected and re-anchored)
  - `tick(now:) -> PracticeSnapshot` — **now** = current stream time; judging never goes past the analysed input
- `PracticeSnapshot` — state, current pass and phrase time, count-in beats left, live results per unfinalized pass (stabilized), `newlyFinished` passes (the app saves their `Attempt`s), all passes, input gaps.
- `PracticeSchedule` (Sendable, immutable) — for the AudioEngine thread: `clicks(from:to:)` (count-in + metronome), `guide(from:to:)` (guide notes at the chosen speed for every pass), `passStart(_:)`, `end`. `PracticeSchedule.listen(timeline:at:metronome:)` = "Ascolta" (guide, clicks only if asked, no scoring).
- `BackingTrack` (file name, duration, `offset` = where bar 1 starts in the audio, `rate` = audio seconds per tab second; `rate(offset:barTabTime:barAudioTime:)` for two-point alignment) and `BackingAlignment` (`tabTime(ofBar:in:trackIndex:)` with repeats expanded, `segment(for:phraseTabTime:timeline:countInDuration:)` → `BackingSegment`: audio start, stretch = rate × speed, count-in lead, pass).
- `LatencyCalibrator.estimate(clicks:onsets:)` — median click-to-onset offset with outlier rejection.
- Models: `Phrase`, `PracticeSettings` (speed 40–120%, difficulty, loop, metronome, guide — fixed per session), `Attempt` (pass start date, phrase bars/track, speed, BPM, difficulty, pass, latency, config hash, per-note results), `SongEntry`, `LastSession`.
- `PracticeStore` protocol (async, Sendable): songs, phrases, attempts, backing tracks (alignment + audio file URL), last session — implemented by Persistence (which owns the schema version). `InMemoryPracticeStore` actor for tests/previews.
- `NoteDetecting` protocol + `TranscriberDetector` (PitchDSP adapter); `ScoringAdapter`.
- `PracticeConfig` — the single configuration file (`Config/PracticeConfig.json`): each section loads with its own fallback; unknown keys and bad values produce warnings; values are validated. `detectorDelay` (live) and `settleDelay` (final).

**Rules:**
- Detected notes are shifted by `-latency` (measured round trip): playing on the clicks you hear scores 0 ms.
- Live: judged up to `min(now, analysed input) − detector delay − margin`, stabilized so shown outcomes never change.
- Final: a pass is scored once the analysed input passes its end + window + `settleDelay`. Stop and pause first flush the detector and score every pass already played to the end; only the pass in progress is dropped.
- Loop: passes follow each other without a gap. An event matched by a pass is never reused by the next; extras near the boundary belong to the next pass.
- Pause abandons the current pass; resume restarts it with a count-in. Memory stays bounded over long loops.

**Threading:** not thread-safe; run on the analysis thread. Saving happens in the app, from `newlyFinished`.

```sh
cd Packages/PracticeCore && swift test
```
