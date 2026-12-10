# AudioCore

**Purpose:** real-time building blocks shared by the iOS AudioEngine and the fake engine used in tests and the simulator. Pure Swift plus a tiny C11 target (`CAtomics`) for lock-free atomics; builds and tests on Linux and Windows.

**Public interface:**
- `TimedSampleRing` — lock-free SPSC ring of clean input samples with capture timestamps. The real-time thread `write`s (never blocks, never allocates; overwrites when the reader lags); the analysis thread `read`s chunks with the stream time of the first sample and the frames dropped.
- `PlaybackMixer` + `ScheduledAudio` — pre-rendered tracks (count-in, metronome, guide) published with an atomic pointer swap and mixed sample-accurately in the render callback; repeating tracks follow loop passes; per-track gain; replaced tracks are released after a grace period.
- `PlaybackPlanner` — `PracticeSchedule` → tracks (click sound, TabSynth guide), `apply(_:to:now:)`.
- `LevelMeter` — real-time peak/RMS, "too low" / "clipping" warnings.
- `AudioIO` protocol (`@MainActor`; `input`, `mixer`, `meter`, `streamTime` usable from any thread), `AudioEvent`, `LatencyReport`; `FakeAudioIO` (deterministic `pump`).
- `WAVFile`, `DiagnosticTake` — diagnostic recordings of the clean signal with click times.
- `AtomicCounter`.

**Real-time rules:** in `write`, `render` and `measure`: no allocation, no locks, no async/await, no logging.

**Tests:** ordering, timestamps, wrap-around, overruns, a two-thread stress test; mixer placement/repeats/gain/swap; meter; planner clicks at scheduled times; a full practice session through the fake device; WAV round trip.

```sh
cd Packages/AudioCore && swift test
```
