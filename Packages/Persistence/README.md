# Persistence

**Purpose:** keeps the library and the history between launches: imported songs (and their original files), phrases, every attempt, the last session (phrase + settings) and the app settings (calibrated latency, plugin and its preset state, volumes). Implements `PracticeCore.PracticeStore`.

**Platforms:** iOS, macOS, Linux, Windows (Foundation only). The app passes a folder: **Application Support** is recommended (included in the iPad backup, not exposed in the Files app).

**Public interface:** `FilePracticeStore(root:)` (actor) — all `PracticeStore` methods, plus `warnings` and `isReadOnly`; `FilePracticeStore.key(_:)`; `StoreSchema.current`; `StoreError` (`notFound`, `newerSchema`, `missingMigration`, `corrupt`, `readOnly`, `invalidID`, `outdatedModel`).

**Layout:** `manifest.json` (+ `.bak`), `songs/<key>.json` (song + library entry), `originals/<key>.<ext>`, `attempts/<phraseID>.jsonl` (one attempt per line), `backing/<key>.json` + `backing/<key>.<ext>` (backing track alignment and audio), `last-session.json`, `settings.json`. `<key>` = safe lowercased prefix + hash of the exact id (no collisions, also on case-insensitive file systems).

**Safety:**
- Atomic writes; the manifest changes in memory only after it is written; the previous manifest is kept as backup.
- Unreadable index or index from a newer app → read-only store: every change throws, nothing is overwritten.
- Damaged index → backup → rebuild of the song list from the song files.
- Attempts: an existing file that cannot be opened is an error (never replaced); a last line cut by a crash is terminated before appending; damaged lines are skipped and reported once.
- Every file carries `schemaVersion` and is migrated on read; songs saved with an older tablature model raise `outdatedModel` so the app re-imports them from the original file.

**Changing the format:** bump `StoreSchema.current`, add the migration from the previous version, add a test with a file in the old format.

```sh
cd Packages/Persistence && swift test
```
