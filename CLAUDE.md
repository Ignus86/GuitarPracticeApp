# GuitarPracticeApp — context for Claude Code

iPad/iPhone app to practice electric guitar solos on user-imported Guitar Pro tabs (Yousician-style scoring).
Hosts ToneX as AUv3 for monitoring; note detection runs on the **clean pre-plugin signal**.
Full spec: `docs/PROMPT.md`. Progress: `docs/STATUS.md` (single source of truth). Decisions: `docs/DECISIONS.md`.

## Session start
1. Read this file and `docs/STATUS.md`; resume from "Prossimo passo". Do not redo completed work.
2. Talk to the user in **Italian**; code, comments, commits in **English**.

## Environment constraints
- Developer has **no Mac**. Development on Windows; everything macOS runs on GitHub Actions.
- `.xcodeproj` is **generated** by XcodeGen from `project.yml`; never commit or hand-edit it.
- Local Swift on Windows = quick feedback on pure modules only. CI is the source of truth.
- Repo is public: `https://github.com/Ignus86/GuitarPracticeApp`.

## Layout
```
project.yml              XcodeGen spec (app + test targets, local package refs)
App/Sources              App target: composition root only, no logic
App/Resources            Localizable.xcstrings (Italian, source language "it")
App/Tests, App/UITests   App unit tests (Swift Testing) and UI tests (XCTest)
Packages/<Module>/       One Swift package per module, each with README + tests
Config/                  PracticeConfig.json: all tunable thresholds (bundled in the app; regenerate when config fields change)
scripts/ci/              CI helpers (ios-test.sh, asc_build_age.py, ExportOptions.plist); scripts/assets/ icon generator
.github/workflows/       ci.yml (pure modules on Linux + Windows, app on iPad/iPhone simulators + unsigned device build; PRs to main and main); ipa.yml (unsigned .ipa for free sideloading: artifact on main, release asset on v* tags); testflight.yml (manual, v* tags, re-upload on 1st/15th if build > 70 days)
.claude/agents/          reviewer.md (read-only reviewer subagent)
docs/                    PROMPT, STATUS, DECISIONS, SETUP_SIDELOAD, SETUP_TESTFLIGHT, ALPHA1_CHECKLIST
```

## Modules and dependency direction
Arrow `A → B` means "A depends on B". Dependencies point only toward base modules, never the reverse.
Pure (must build/test on Linux + Windows; **no** AVFoundation/Accelerate/UIKit/SwiftUI):
- TabModel (no deps) ← TabImport, Timeline ← TabSynth; PitchDSP, Scoring standalone where possible
- PracticeCore → TabModel, Timeline, TabSynth, PitchDSP, Scoring (adapters + protocols; defines PracticeStore for Persistence)
- AudioCore (pure + C11 atomics) → PracticeCore, TabSynth, Timeline, PitchDSP, Scoring: ring buffer, mixer, planner, meter, fake device, calibration, diagnostics
- Persistence (pure, Foundation only) → TabModel, PracticeCore, TabImport: file store + SongLibrary (import, re-import)
- TabUI → TabModel, Timeline, Scoring: pure layout; SwiftUI view compiled only where SwiftUI exists
iOS-only: AudioEngine (→ AudioCore), App (→ everything).
When adding a pure module: add it to the `matrix.package` lists in `.github/workflows/ci.yml`
and to `packages:` in `project.yml` if the app uses it.

## Code rules
- Swift 6 language mode, strict concurrency. iOS/iPadOS 17+. SwiftUI.
- Protocols for interfaces, dependency injection, **no singletons**. Small public API per module.
- Real-time audio thread: no allocation, no locks, no async/await, no logging. Use lock-free ring buffer.
- FFT behind a protocol: pure-Swift impl in pure modules, Accelerate impl only in iOS modules.
- UI text only in string catalogs (`.xcstrings`), never hard-coded.
- All tunable thresholds in one config file (see DECISIONS).
- External deps minimal, justified in DECISIONS. Do not copy code from incompatible licenses.
- Tests: Swift Testing (`import Testing`) for packages and app unit tests; XCTest for UI tests.

## Commands
Local Swift on Windows: 6.4.3 (winget `Swift.Toolchain` + VS 2022 Build Tools). If `swift` is not on PATH
in Git Bash (new install, old shell), set it up for that command:
```sh
S="$LOCALAPPDATA/Programs/Swift"
export PATH="$S/Toolchains/6.4.3+Asserts/usr/bin:$S/Runtimes/6.4.3/usr/bin:$PATH"
export SDKROOT=$(cygpath -w "$S/Platforms/6.4.3/Windows.platform/Developer/SDKs/Windows.sdk")
```
Symlink warning on `.build/debug` is harmless (enable Windows Developer Mode to silence it).

```sh
# Pure module tests (Windows/Linux/macOS)
cd Packages/TabModel && swift test

# CI (needs gh auth)
gh run list --limit 5
gh run watch <id> --exit-status
gh run view <id> --log-failed

# macOS only (CI does this): generate project + test on simulator
xcodegen generate && scripts/ci/ios-test.sh
```

## Workflow per step
1. Branch `step/NN-name` from main. Small, descriptive commits.
2. Push and open a PR to main right away (CI runs only on PRs/main) → `gh pr checks --watch` → fix until green.
   If the macOS job is "not acquired by Runner" (GitHub capacity), re-run it: `gh run rerun <id> --failed`.
3. Run reviewer subagent (`.claude/agents/reviewer.md`); fix important issues, log the rest in STATUS.
4. Update `docs/STATUS.md` (+ DECISIONS if needed), commit, merge to main via PR (`gh pr create` / `gh pr merge --squash`) only when green.
5. If out of budget mid-step: leave code compiling, commit, write the exact stop point in STATUS.
