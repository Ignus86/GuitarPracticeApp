# TabUI

**Purpose:** draws the practice tablature: six string lines scrolling right to left under a fixed "now" line, bar numbers, beat lines, fret numbers with technique marks, colours from the scoring (green = in time, yellow = early/late, red = wrong or missed, grey = shown but not scored).

**Platforms:** layout logic (`TabLayout`, `NoteState`) is pure and tested on Linux/Windows; `ScrollingTabView` (SwiftUI `Canvas`) compiles only where SwiftUI exists.

**Public interface:**
- `TabLayout(timeline:stringCount:outcomes:)` — notes (time, row, label, state), bars, beats; `notes(from:to:)` returns only the visible notes.
- `NoteState(_ outcome:)` — colour state from a `NoteOutcome`; tie continuations follow the note they continue.
- `ScrollingTabView(layout:position:pixelsPerSecond:)`.

```sh
cd Packages/TabUI && swift test
```
