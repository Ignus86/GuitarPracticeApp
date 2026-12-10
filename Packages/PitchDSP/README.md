# PitchDSP

**Purpose:** find notes in the clean (pre-ToneX) guitar signal: attack times and pitches, plus a pitch track for bends and slides. Works on blocks of `Float` samples, no iOS dependency.

**Platforms:** iOS, macOS, Linux, Windows (pure Swift + Foundation math).

**Public interface:**
- `NoteTranscriber(sampleRate:config:fftFactory:)` — streaming: `process([Float]) -> Transcription` (notes and pitch frames confirmed so far), `flush()`. `NoteTranscriber.transcribe(_:sampleRate:config:)` for whole buffers.
- `DetectedNote` — `time` (s since start), `midi` (fractional; nil = unpitched attack such as a muted strum or pick noise), `clarity`, `kind`: `.attack` (picked), `.pitchChange` (hammer-on, pull-off, fast legato slide), `.glide` (bend, release, slow slide: evidence a pitch was reached, **never** a new or extra note).
- `PitchFrame` — `time`, `midi?`, `clarity`, `levelDB` every hop (5 ms).
- `MPMPitchDetector` — McLeod Pitch Method (NSDF via FFT autocorrelation, key maxima, parabolic interpolation).
- `SpectralFlux` — band-limited (50 Hz–4 kHz) log-magnitude flux, Hann window.
- `FFTTransform` protocol + `RadixTwoFFT` (pure Swift); the app may inject an Accelerate implementation via `FFTFactory`.
- `PitchDSPConfig` — every threshold (range, windows, hop, MPM k, clarity, onset multiplier/delta/history, energy rise, min inter-onset, silence gate, pitch window after onset, legato pitch-change size and stability).

**Algorithm:**
1. Every hop: flux, level, MPM pitch.
2. Attack = flux peak above `multiplier × recent mean + delta`, not in silence, at least `minInterOnset` after the previous one, **and** an energy rise (`onsetEnergyRise`) — so vibrato, bends, damping and hammer-ons are not attacks. The time is refined to the sharpest rise of high-frequency energy (~0.7 ms blocks), falling back to the flux frame when the rise is weak.
3. Note pitch = median of confident estimates 25–70 ms after the attack (skips the pick transient and the previous note). A vibrato starting right at the attack can bias it; usually vibrato starts later.
4. Without an attack, a new pitch stable for 30 ms and ≥ 0.8 semitones from the current note (or from the pending note, so hammer-ons right after a pick are caught) is a new note: `.pitchChange` after an abrupt jump, `.glide` when preceded by intermediate pitches. Short dips below the silence gate keep the current pitch (`pitchHold`).
5. Times are seconds since the transcriber started (silent history is pre-filled, so a note at 0 s is found); the caller compensates latency.
6. Reporting latency: a picked note ~90 ms after its attack, a legato note ~70 ms after the change (times stay exact).
7. `PitchDSPConfig.validated()` clamps values from the editable configuration file.

**Threading:** allocates; run on the analysis thread, fed from the lock-free ring buffer — never on the real-time audio thread.

**Tests:** FFT vs naive DFT; MPM accuracy D2–E6 (< 3 cents), weak fundamentals, ±20 cents, noise; transcriber at 48 and 44.1 kHz with pick noise: melodies, quiet input, background noise, note at 0 s, streaming = offline, invalid config; fast picked runs, tremolo on a ringing string, attacks over ringing strings, low note after a ringing note, long decay into noise, hammer-on (also 70 ms after the pick), octave legato, legato slide, vibrato, bend and release.

```sh
cd Packages/PitchDSP
swift test
```
