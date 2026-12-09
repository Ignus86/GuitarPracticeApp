# PitchDSP

**Purpose:** find notes in the clean (pre-ToneX) guitar signal: attack times and pitches, plus a pitch track for bends and slides. Works on blocks of `Float` samples, no iOS dependency.

**Platforms:** iOS, macOS, Linux, Windows (pure Swift + Foundation math).

**Public interface:**
- `NoteTranscriber(sampleRate:config:fftFactory:)` — streaming: `process([Float]) -> Transcription` (notes and pitch frames confirmed so far), `flush()`. `NoteTranscriber.transcribe(_:sampleRate:config:)` for whole buffers.
- `DetectedNote` — `time` (s since start), `midi` (fractional, nil if unpitched), `clarity`, `kind` (`.attack` / `.pitchChange`).
- `PitchFrame` — `time`, `midi?`, `clarity`, `levelDB` every hop (5 ms).
- `MPMPitchDetector` — McLeod Pitch Method (NSDF via FFT autocorrelation, key maxima, parabolic interpolation).
- `SpectralFlux` — band-limited (50 Hz–4 kHz) log-magnitude flux, Hann window.
- `FFTTransform` protocol + `RadixTwoFFT` (pure Swift); the app may inject an Accelerate implementation via `FFTFactory`.
- `PitchDSPConfig` — every threshold (range, windows, hop, MPM k, clarity, onset multiplier/delta/history, energy rise, min inter-onset, silence gate, pitch window after onset, legato pitch-change size and stability).

**Algorithm:**
1. Every hop: flux, level, MPM pitch.
2. Attack = flux peak above `multiplier × recent mean + delta`, not in silence, at least `minInterOnset` after the previous one, **and** an energy rise (`onsetEnergyRise`) — so vibrato, bends, damping and hammer-ons are not attacks. The time is refined to the sharpest energy rise (32-sample blocks).
3. Note pitch = median of confident estimates 15–70 ms after the attack (skips the noisy pick transient).
4. Without an attack, a new pitch stable for 40 ms and ≥ 0.8 semitones from the current note is a `.pitchChange` note (hammer-on, pull-off, legato slide). Vibrato stays below the threshold.
5. Times are seconds since the transcriber started; the caller compensates latency.

**Threading:** allocates; run on the analysis thread, fed from the lock-free ring buffer — never on the real-time audio thread.

**Tests:** FFT vs naive DFT, MPM accuracy D2–E6 (< 3 cents), weak fundamentals (no octave errors), ±20 cents, noise/silence; transcriber on plucked melodies (onsets < 6 ms), quiet input, background noise, streaming = offline, hammer-on, legato slide, vibrato, bend pitch track.

```sh
cd Packages/PitchDSP
swift test
```
