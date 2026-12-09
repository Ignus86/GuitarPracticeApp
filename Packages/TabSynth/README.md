# TabSynth

**Purpose:** synthetic plucked-string guitar rendered from a `Timeline`: guide sound and "Ascolta" during practice, and audio with controlled mistakes for automatic tests (later also the reference for similarity scoring).

**Platforms:** iOS, macOS, Linux, Windows (pure Swift; depends on TabModel and Timeline).

**Public interface:**
- `Performance.notes(for: Timeline, errors: ErrorInjection = .none) -> [PerformedNote]` — what a guitarist plays; tie continuations merged, slides glide to the next note on the string.
- `ErrorInjection` — per-note `timing(ms:)`, `wrongPitch(semitones:)`, `skipped`; `extraNotes`; `detuneCents`; `overlapNotes`; `noiseLevel`.
- `TabSynth(sampleRate:config:).render(_ notes:, duration:, noiseLevel:, seed:) -> [Float]` — mono, deterministic per seed.
- `TabSynthConfig` — decay, palm-mute decay, release, legato level, slide glide fraction, master gain.
- `PerformedNote` — time, duration, fractional MIDI pitch, bend curve, vibrato, slide target, legato, palm mute, dead, let ring, string, velocity.

**Model:** Karplus-Strong with fractional (linearly interpolated) delay so the pitch can follow bends, slides and vibrato continuously; loop gain set per sample for a constant T60. One voice per string: a new note on the same string stops the previous one unless it lets ring. Dead notes are short filtered noise; harmonics an octave up. Soft limiter above 0.9.

**Real-time note:** rendering allocates; the app pre-renders the guide track off the audio thread.

**Tests:** pitch accuracy across the guitar range (< 5 cents), detune, bends, slides, vibrato, damping, let ring, palm mute, legato level, dead notes, noise, determinism, error injection.

```sh
cd Packages/TabSynth
swift test
```
