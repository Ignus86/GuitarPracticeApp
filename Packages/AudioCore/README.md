# AudioCore

**Purpose:** real-time building blocks shared by the iOS AudioEngine and the fake engine used in tests and the simulator. Pure Swift plus a tiny C11 target (`CAtomics`) for lock-free atomics; builds and tests on Linux and Windows.

**Public interface:**
- `TimedSampleRing` — lock-free SPSC ring of clean input samples with capture timestamps. The real-time thread `write`s (never blocks, never allocates; overwrites when the reader lags); the analysis thread `read`s chunks with the stream time of the first sample and the frames dropped.
- `PlaybackMixer` + `ScheduledAudio` — pre-rendered tracks (count-in, metronome, guide, backing lead + backing) published with an atomic pointer swap and mixed sample-accurately in the render callback without retaining them; repeating tracks follow loop passes; per-track gain; `set` callable from any thread; replaced tracks are released after two completed render blocks (epoch counter).
- `PlaybackPlanner` — `PracticeSchedule` → tracks (click sound, TabSynth guide), `apply(_:to:now:)`.
- `PracticeRunner` — runs a take on an `AudioIO`: analysis on its own actor, count-in/metronome/guide on the mixer, pause on interruptions/unplug/stall, resume with count-in, "Ascolta", tab position, note outcomes, diagnostic recording.
- Backing track: `BackingRenderer` protocol (decode + time-stretch a range of the audio file; iOS implementation in AudioEngine), `SampleBackingRenderer` (pure, linear resampling), `BackingPreparer.prepare` (segment → `PreparedBacking`: lead under the count-in + one pass, faded at the loop point), `BackingPreparer.firstSound` (alignment guess). `PracticeRunner(…, backing:)` plays the lead once per take and the pass every loop; "Ascolta" plays the pass with the guide.
- `LatencyCalibration.run(on:)` — plays the calibration clicks and returns the measured residual latency.
- `LevelMeter` — real-time peak/RMS (atomic reset), thresholds from configuration, "too low" / "clipping" warnings with smoothing.
- `CalibrationRun` — plays clicks, finds the attacks in the clean input, measures the residual latency (`LatencyCalibrator`).
- `DiagnosticRecorder` — keeps the clean signal fed by the analysis thread; produces WAV + JSON (click times, latency).
- `AudioIO` protocol (`@MainActor`; `input`, `mixer`, `meter`, `streamTime` usable from any thread; guitar volume; `setVolumes(guitar:metronome:guide:backing:)`; `earliestScheduleTime(lead:)`), `AudioEvent`, `LatencyReport` (contract: stream times are already corrected by the hardware latencies; sessions only compensate the calibrated residual). `FakeAudioIO`: deterministic `pump`, simulated input/output latencies, WAV input, `runInRealTime()` for the simulator.
- `WAVFile` (float writer; PCM 16/24/32-bit and float reader, mixed down to mono), `DiagnosticTake`.
- `AtomicCounter`.

**Real-time rules:** in `write`, `render` and `measure`: no allocation, no locks, no async/await, no logging.

**Tests:** ordering, timestamps, wrap-around, overruns, a two-thread stress test; mixer placement/repeats/gain/swap; meter; planner clicks at scheduled times; a full practice session through the fake device; WAV round trip.

```sh
cd Packages/AudioCore && swift test
```
