# TabImport

**Purpose:** read tablature files and convert them to `TabModel.Song`. One importer per format behind a protocol.

**Platforms:** iOS, macOS, Linux, Windows (pure Swift + Foundation/FoundationXML only).

**Public interface:**
- `protocol TabImporter` — `fileExtensions`, `canImport(_ data:)` (magic bytes), `importSong(from:) throws(TabImportError)`.
- `TabImportService` — picks the importer by extension, then by content. `TabImportService.standard` has every built-in format.
- `TabImportError` — `unsupportedFormat`, `unsupportedVersion` (e.g. `.gpx`), `corruptArchive`, `invalidContent`, `noTracks`. The app maps them to localized messages.
- `GPImporter` — Guitar Pro 7/8 `.gp` (zip with `Content/score.gpif`).
- `GP5Importer` — Guitar Pro 5 `.gp5` (binary, versions 5.00 and 5.10).

**Internals:** `ZipArchive` (read-only zip, CRC-checked) and `Inflate` (RFC 1951 DEFLATE decoder) written from the specs, so no zlib/system dependency on any platform. `XMLNode` builds a small tree with `XMLParser`.

**Adding a format:** write a type conforming to `TabImporter`, add it to `TabImportService.standard`. Nothing else changes.

**Alpha 1 limits:** grace notes are skipped (they take no rhythmic time in GP); `.gpx` (GP6), `.gp3`, `.gp4` not supported yet. Not modelled: musical directions (Segno, Coda, D.S., D.C., Fine), so songs using them play in written order; gradual tempo changes (accelerando) become a jump at their start. Tracks without tablature (keys, vocals, drums) keep rhythm only and never make an import fail.

**Robustness:** every number from a file is range-checked; fuzz tests truncate and corrupt fixtures byte by byte.

**Tests:** hand-written GPIF XML zipped in memory by `TestZipWriter`; DEFLATE fixtures from an independent encoder (.NET `DeflateStream`); `.gp5` files produced by the test-only `GP5TestWriter`.

```sh
cd Packages/TabImport
swift test
```
