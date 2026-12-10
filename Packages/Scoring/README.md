# Scoring

Compares expected notes (`ScoringNote`) with played events (`PlayedEvent`: attack, pitchChange, glide) and an optional pitch track. Order-preserving dynamic-programming matching over the whole phrase; windows easy/normal/hard ±150/100/60 ms; perfect = central 40%; right note = same semitone; wrong/missed/extra; bends must reach the target; glides never count as extra; events during unscored notes (chords, dead) are absorbed; live mode with `judgedUntil`. All rules in `ScoringConfig`.

```sh
cd Packages/Scoring && swift test
```
