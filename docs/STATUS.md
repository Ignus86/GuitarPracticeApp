# Stato del progetto

_Unica fonte su dove siamo arrivati. Aggiornato alla fine di ogni passo._

## Passi verso l'Alpha 1

| # | Passo | Stato |
|---|-------|-------|
| 1 | Scheletro repo, CLAUDE.md, XcodeGen, CI (Linux/Windows/macOS), Swift + gh su Windows | 🟡 in corso |
| 2 | TabModel e TabImport (.gp, poi .gp5) | ⚪ da fare |
| 3 | Timeline | ⚪ da fare |
| 4 | TabSynth, poi PitchDSP | ⚪ da fare |
| 5 | Scoring + test end-to-end su audio sintetico | ⚪ da fare |
| 6 | PracticeCore | ⚪ da fare |
| 7 | AudioEngine (sessione, ToneX AUv3, metronomo, guida, latenza, diagnostica) | ⚪ da fare |
| 8 | Persistence | ⚪ da fare |
| 9 | TabUI e App | ⚪ da fare |
| 10 | Workflow TestFlight, SETUP_TESTFLIGHT.md, ALPHA1_CHECKLIST.md | ⚪ da fare |

## Ultimo passo completato
Nessuno.

## Prossimo passo
Passo 1: verificare la CI del branch `step/01-skeleton` su GitHub Actions (serve `gh auth login`), correggere errori, revisione del reviewer, merge su main.

## Problemi aperti
- Nessuno per ora.

## Cose che servono dall'utente
- [ ] Rifare login di GitHub CLI: `gh auth login -h github.com` (il token salvato non è più valido).
- [ ] Approvare eventuali richieste UAC durante l'installazione di Visual Studio Build Tools e Swift.
- [ ] (Più avanti) Account sviluppatore Apple per TestFlight: per ora rimandato, si usa solo GitHub Actions.

## Ambiente locale (Windows)
- GitHub CLI: installato (2.86.0).
- Swift: installazione in corso (Visual Studio Build Tools + Swift.Toolchain via winget).
