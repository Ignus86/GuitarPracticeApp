# Decisioni tecniche

Formato: data · decisione · motivo (max due righe).

- 2026-12-09 · **Target iOS/iPadOS 17.0**, iPad dell'utente su iOS 18. · È il minimo richiesto dalle specifiche e il dispositivo lo supporta; consente l'Observation framework e Swift Testing.
- 2026-12-09 · **XcodeGen** (non Tuist) per generare il progetto. · Singolo file YAML leggibile, installabile con brew in CI, nessun runtime Swift aggiuntivo; il `.xcodeproj` non è versionato.
- 2026-12-09 · **Un Swift package per modulo** in `Packages/<Nome>`. · Isolamento forte: ogni modulo dichiara esplicitamente le dipendenze e si testa da solo con `swift test`.
- 2026-12-09 · **Swift Testing** per i test di pacchetti e unit test app, XCTest solo per UI test. · Swift Testing gira su Linux, Windows e iOS con toolchain Swift 6; XCUITest richiede XCTest.
- 2026-12-09 · **CI su tre sistemi**: Linux (container `swift:6.4`) e Windows per i moduli puri, macOS `latest-stable` Xcode per l'app. · Il repo è pubblico (minuti gratuiti); Windows garantisce che i moduli puri compilino dove sviluppa l'utente.
- 2026-12-09 · **Simulatore scelto dinamicamente** (iPad con iOS più recente) da `scripts/ci/ios-test.sh`. · I nomi dei simulatori cambiano tra versioni di Xcode; un nome fisso romperebbe la CI.
- 2026-12-09 · **Stringhe UI in String Catalog** (`Localizable.xcstrings`, lingua sorgente `it`) con chiavi semantiche (`home.title`). · Testi separati dal codice, pronti per altre lingue.
- 2026-12-09 · **Bundle ID provvisorio** `io.github.ignus86.guitarpractice`. · Nessun account sviluppatore per ora; si cambia in `project.yml` quando ci sarà.
- 2026-12-09 · **Soglie regolabili (pianificato)**: un unico `Config/PracticeConfig.json` incluso nell'app; ogni modulo puro definisce la sua struct `Config` con valori di default e la App decodifica il file e le passa ai moduli. · Un solo file da tarare, senza far dipendere i moduli puri tra loro o da un modulo di configurazione.
- 2026-12-09 · **CI solo su PR verso main e su main** (non su ogni push di branch). · Evita di far girare due volte gli stessi job (push + PR); ogni branch apre subito la sua PR.
- 2026-12-09 · **Dipendenze di CI**: `actions/checkout`, `actions/cache`, `actions/upload-artifact` (ufficiali GitHub); `maxim-lobanov/setup-xcode` (standard de facto per scegliere Xcode, MIT); `compnerd/gha-setup-swift` (mantenuto da un core contributor di Swift su Windows, BSD-3) fissato allo SHA della v0.5.1; XcodeGen via Homebrew (MIT); `xcbeautify` solo se già presente sul runner. · Nessuna di queste entra nell'app; le azioni di terze parti sono le più usate per il loro scopo.
- 2026-12-09 · **Orientamento iPad**: per ora solo orizzontale con `UIRequiresFullScreen`, deprecato dall'SDK iOS 26. · Il layout di TabUI dovrà comunque tollerare verticale e finestre ridimensionabili, perché iPadOS potrebbe ignorare il vincolo.
