# Stato del progetto

_Unica fonte su dove siamo arrivati. Aggiornato alla fine di ogni passo._

## Passi verso l'Alpha 1

| # | Passo | Stato |
|---|-------|-------|
| 1 | Scheletro repo, CLAUDE.md, XcodeGen, CI (Linux/Windows/macOS), Swift + gh su Windows | ✅ fatto |
| 2 | TabModel e TabImport (.gp, poi .gp5) | ✅ fatto |
| 3 | Timeline | 🟡 in corso |
| 4 | TabSynth, poi PitchDSP | ⚪ da fare |
| 5 | Scoring + test end-to-end su audio sintetico | ⚪ da fare |
| 6 | PracticeCore | ⚪ da fare |
| 7 | AudioEngine (sessione, ToneX AUv3, metronomo, guida, latenza, diagnostica) | ⚪ da fare |
| 8 | Persistence | ⚪ da fare |
| 9 | TabUI e App | ⚪ da fare |
| 10 | Workflow TestFlight, SETUP_TESTFLIGHT.md, ALPHA1_CHECKLIST.md | ⚪ da fare |

## Ultimo passo completato
Passo 2 (PR #2): TabModel completo e TabImport (.gp GP7/8, .gp5 5.00/5.10), zip/inflate in Swift puro, validazione di ogni valore, test di fuzzing; 85 test verdi su Linux, Windows e iOS. Revisione fatta, problemi critici e importanti corretti.

## Prossimo passo
Passo 3: branch `step/03-timeline`. Modulo Timeline: da Song + traccia scelta + intervallo di battute + fattore di velocità a una sequenza di note attese con tempo assoluto in secondi (ritornelli, finali alternativi, cambi di tempo, legature, triplet feel), con altezza MIDI e flag per le note da saltare (accordi, dead, ghost, armonici).

## Problemi aperti
- Da verificare con file reali dell'utente (checklist Alpha 1): .gp5 (layout byte per byte), significato di `Repeat count` e unità del tempo (secondo numero di `Value`) nei .gp.
- Manca un AppIcon (Assets.xcassets): non serve per il simulatore, ma è obbligatorio per la build firmabile/TestFlight (passo 10).
- CI testa solo su simulatore iPad: aggiungere almeno una build o uno smoke test su iPhone (passo 9).

## Cose che servono dall'utente
- [ ] (Più avanti) Account sviluppatore Apple per TestFlight: per ora rimandato, si usa solo GitHub Actions.

## Ambiente locale (Windows)
- GitHub CLI: installato (2.86.0) e autenticato come Ignus86.
- Swift: 6.4.3 installato e funzionante (test TabModel verdi in locale). Vedi CLAUDE.md per il PATH.
