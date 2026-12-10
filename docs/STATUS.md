# Stato del progetto

_Unica fonte su dove siamo arrivati. Aggiornato alla fine di ogni passo._

## Passi verso l'Alpha 1

| # | Passo | Stato |
|---|-------|-------|
| 1 | Scheletro repo, CLAUDE.md, XcodeGen, CI (Linux/Windows/macOS), Swift + gh su Windows | ✅ fatto |
| 2 | TabModel e TabImport (.gp, poi .gp5) | ✅ fatto |
| 3 | Timeline | ✅ fatto |
| 4 | TabSynth, poi PitchDSP | 🟡 in corso |
| 5 | Scoring + test end-to-end su audio sintetico | ⚪ da fare |
| 6 | PracticeCore | ⚪ da fare |
| 7 | AudioEngine (sessione, ToneX AUv3, metronomo, guida, latenza, diagnostica) | ⚪ da fare |
| 8 | Persistence | ⚪ da fare |
| 9 | TabUI e App | ⚪ da fare |
| 10 | Workflow TestFlight, SETUP_TESTFLIGHT.md, ALPHA1_CHECKLIST.md | ⚪ da fare |

## Ultimo passo completato
Passo 3 (PR #3): Timeline — note attese in secondi con ritornelli e finali alternativi, mappa dei tempi, velocità, triplet feel, legature, attacchi legato, bending, click del metronomo. 55 test; revisione fatta, problemi importanti corretti. (Passo 2, PR #2: TabModel e TabImport .gp/.gp5.)

## Prossimo passo
Passo 4: branch `step/04-synth-dsp`. TabSynth (Karplus-Strong da una Timeline: bending, slide, vibrato, palm mute; errori iniettabili per i test: anticipo/ritardo, note sbagliate, saltate o in più, scordatura ±20 cent, rumore), poi PitchDSP (YIN o MPM per l'altezza, spectral flux per gli attacchi, FFT in Swift puro dietro un protocollo).

## Problemi aperti
- PitchDSP: misurare su iPad il costo reale in release (MPM con due FFT da 4096 ogni 5 ms); se serve, FFT reale o Accelerate tramite `FFTTransform`. Un vibrato che parte proprio sull'attacco può spostare l'altezza misurata della nota: verificare con registrazioni vere (modalità diagnostica).
- Da verificare con file reali dell'utente (checklist Alpha 1): .gp5 (layout byte per byte), significato di `Repeat count` e unità del tempo (secondo numero di `Value`) nei .gp.
- Manca un AppIcon (Assets.xcassets): non serve per il simulatore, ma è obbligatorio per la build firmabile/TestFlight (passo 10).
- CI testa solo su simulatore iPad: aggiungere almeno una build o uno smoke test su iPhone (passo 9).

## Cose che servono dall'utente
- [ ] (Più avanti) Account sviluppatore Apple per TestFlight: per ora rimandato, si usa solo GitHub Actions.

## Ambiente locale (Windows)
- GitHub CLI: installato (2.86.0) e autenticato come Ignus86.
- Swift: 6.4.3 installato e funzionante (test TabModel verdi in locale). Vedi CLAUDE.md per il PATH.
