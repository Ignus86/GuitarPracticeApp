# Persistence

**Purpose:** keeps the library and the history between launches: imported songs (and their original files), phrases, every attempt, and the last session (phrase, settings, latency, plugin and its preset state, volumes). Implements `PracticeCore.PracticeStore`.

**Platforms:** iOS, macOS, Linux, Windows (Foundation only). The app passes its Documents folder, which iOS includes in the iPad backup.

**Public interface:**
- `FilePracticeStore(root:)` (actor) — all `PracticeStore` methods, plus `saveOriginal(_:songID:fileExtension:)` and `warnings`.
- `StoreSchema.current`, `StoreError`.

**Layout:** `manifest.json` (songs, phrases, last session), `songs/<id>.json`, `originals/<id>.<ext>`, `attempts/<phraseID>.jsonl` (one attempt per line, appended).

**Safety:** atomic writes; every file carries `schemaVersion` and is migrated on read (`StoreSchema.migration(from:)`); a damaged manifest is set aside and the store starts empty with a warning; a damaged attempt line is skipped; files from a newer app are not overwritten silently; identifiers are sanitized before becoming file names.

**Changing the format:** bump `StoreSchema.current`, add the migration from the previous version, add a test with a file in the old format.

```sh
cd Packages/Persistence && swift test
```
