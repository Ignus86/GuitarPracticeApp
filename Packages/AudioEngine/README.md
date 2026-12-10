# AudioEngine

**Purpose:** the iOS audio system behind AudioCore's `AudioIO`: AVAudioSession at low latency, the iRig input,
ToneX (or any AUv3 effect) hosted for monitoring, the clean pre-plugin signal for note detection, and the
backing-track reader. iOS only (AVFoundation, CoreAudioKit, UIKit); built and tested by the macOS CI job
(the app's unit tests on the simulator exercise it).

**Dependencies:** AudioCore.

**Public interface:**
- `RealAudioIO` — `AudioIO` on AVAudioEngine: clean input tapped before the plugin into AudioCore's
  `TimedSampleRing`, mixer output (count-in, metronome, guide, backing track), level meter, stream clock with
  hardware latencies compensated, plugin loading with format adapter and saved state, events (interruptions,
  iRig unplugged/back, configuration and sample-rate changes, stalled audio), `requestPermission()`.
- `PluginCatalog.effects()` / `PluginInfo` (`isToneX`) — installed AUv3 effects.
- `FileBackingRenderer` — `BackingRenderer` for an audio file (MP3, M4A/AAC, WAV, AIFF): decodes the needed
  range with `AVAudioFile` (mixed to mono), slows down/speeds up with `AVAudioUnitTimePitch` (pitch kept) in a
  private offline engine, removes the unit's latency so timing stays aligned; `duration(of:)`, `firstSound(in:)`.
  Runs on a background task, never on the live engine.

**Real-time rules:** the render and tap callbacks only use AudioCore's lock-free types: no allocation, no
locks, no async/await, no logging.
