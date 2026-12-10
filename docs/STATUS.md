# Stato del progetto

_Unica fonte su dove siamo arrivati. Aggiornato alla fine di ogni passo._

## Passi verso l'Alpha 1

| # | Passo | Stato |
|---|-------|-------|
| 1 | Scheletro repo, CLAUDE.md, XcodeGen, CI (Linux/Windows/macOS), Swift + gh su Windows | ✅ fatto |
| 2 | TabModel e TabImport (.gp, poi .gp5) | ✅ fatto |
| 3 | Timeline | ✅ fatto |
| 4 | TabSynth, poi PitchDSP | ✅ fatto |
| 5 | Scoring + test end-to-end su audio sintetico | 🟡 in corso |
| 6 | PracticeCore | ⚪ da fare |
| 7 | AudioEngine (sessione, ToneX AUv3, metronomo, guida, latenza, diagnostica) | ⚪ da fare |
| 8 | Persistence | ⚪ da fare |
| 9 | TabUI e App | ⚪ da fare |
| 10 | Workflow TestFlight, SETUP_TESTFLIGHT.md, ALPHA1_CHECKLIST.md | ⚪ da fare |

## Ultimo passo completato
Passo 4 (PR #4): TabSynth (Karplus-Strong da Timeline con errori iniettabili, 29 test) e PitchDSP (MPM, spectral flux con conferma di energia, trascrittore in streaming con attack/pitchChange/glide, 25 test). Revisione fatta, problemi importanti corretti. (Passi 1-3: scheletro, TabModel/TabImport, Timeline.)

## Prossimo passo
Passo 5: branch `step/05-scoring`. Modulo Scoring (solo note attese + eventi rilevati, nessun audio): abbinamento ottimale con programmazione dinamica su tutta la frase, finestre facile/normale/difficile ±150/100/60 ms, zona "perfetta" 40%, nota giusta = stesso semitono, sbagliata/mancata/in più, bending e slide via `glide`/pitch frames, riepilogo (percentuale, conteggi, scarto medio, battute con più errori), regole in una Config. Poi test end-to-end Timeline → TabSynth → PitchDSP → Scoring con errori iniettati (≥ 98% su audio pulito, ±20 cent senza note sbagliate), con lead-in.

## Problemi aperti
- Passo 5 in corso (branch `step/05-scoring`, PR aperta): Scoring + test end-to-end verdi in locale; resta: CI, revisione del reviewer, merge. Noto: con note sovrapposte di 150 ms a distanza di quinta può comparire 1 nota in più (errore d'ottava di MPM).
- PitchDSP: misurare su iPad il costo reale in release (MPM con due FFT da 4096 ogni 5 ms); se serve, FFT reale o Accelerate tramite `FFTTransform`. Un vibrato che parte proprio sull'attacco può spostare l'altezza misurata della nota: verificare con registrazioni vere (modalità diagnostica).
- Da verificare con file reali dell'utente (checklist Alpha 1): .gp5 (layout byte per byte), significato di `Repeat count` e unità del tempo (secondo numero di `Value`) nei .gp.
- Manca un AppIcon (Assets.xcassets): non serve per il simulatore, ma è obbligatorio per la build firmabile/TestFlight (passo 10).
- CI testa solo su simulatore iPad: aggiungere almeno una build o uno smoke test su iPhone (passo 9).

## Cose che servono dall'utente
- [ ] (Più avanti) Account sviluppatore Apple per TestFlight: per ora rimandato, si usa solo GitHub Actions.

## Ambiente locale (Windows)
- GitHub CLI: installato (2.86.0) e autenticato come Ignus86.
- Swift: 6.4.3 installato e funzionante (test TabModel verdi in locale). Vedi CLAUDE.md per il PATH.
