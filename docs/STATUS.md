# Stato del progetto

_Unica fonte su dove siamo arrivati. Aggiornato alla fine di ogni passo._

## Passi verso l'Alpha 1

| # | Passo | Stato |
|---|-------|-------|
| 1 | Scheletro repo, CLAUDE.md, XcodeGen, CI (Linux/Windows/macOS), Swift + gh su Windows | ✅ fatto |
| 2 | TabModel e TabImport (.gp, poi .gp5) | ✅ fatto |
| 3 | Timeline | ✅ fatto |
| 4 | TabSynth, poi PitchDSP | ✅ fatto |
| 5 | Scoring + test end-to-end su audio sintetico | ✅ fatto |
| 6 | PracticeCore | ✅ fatto |
| 7 | AudioEngine (sessione, ToneX AUv3, metronomo, guida, latenza, diagnostica) | ✅ fatto |
| 8 | Persistence | ✅ fatto |
| 9 | TabUI e App | ✅ fatto |
| 10 | Workflow TestFlight, SETUP_TESTFLIGHT.md, ALPHA1_CHECKLIST.md | 🟡 in corso |

## Ultimo passo completato
Passo 9 (PR #9): TabUI (tablatura che scorre, colori, anteprima del giro successivo in loop), PracticeRunner e LatencyCalibration in AudioCore, SongLibrary in Persistence, schermate dell'app (libreria, brano, esercizio, audio/ToneX, impostazioni con calibrazione, storico, diagnostica nascosta), catalogo italiano, test di interfaccia su iPad (importazione, frase, esercizio completo) e iPhone (avvio e importazione), build per dispositivo senza firma in CI. Revisione fatta, problemi importanti corretti.
Passo 8 (PR #8): Persistence — archivio su file JSON (brani + originali, frasi, tentativi in append, ultima sessione, impostazioni dell'app), versione dello schema e migrazioni, sola lettura se l'indice è illeggibile o più nuovo, backup e ricostruzione, nomi file senza collisioni; 13 test. Revisione fatta, problemi critici corretti.
Passo 7 (PR #7): AudioCore (buffer circolare senza lock con atomici C11, mixer in tempo reale di conteggio/metronomo/guida, planner, misuratore di livello, motore finto da WAV con latenze simulate, calibrazione, registrazione diagnostica; 28 test) e AudioEngine iOS (sessione a bassa latenza, iRig, ToneX AUv3 con adattatore di formato e stato salvato, segnale pulito prima del plugin, interruzioni/iRig/reset gestiti; compila e testato sul simulatore in CI). Revisione fatta, problemi importanti corretti.
Passo 6 (PR #6): PracticeCore — sessione (conteggio, loop, pausa/ripresa, stop che salva i giri completi), giudizio limitato all'input analizzato con latenza, `PracticeSchedule` per il motore audio (clic, guida, "Ascolta"), `PracticeStore` per Persistence, `LatencyCalibrator`, file di configurazione unico con avvisi; 34 test. Revisione fatta, problemi importanti corretti.
Passo 5 (PR #5): Scoring (DP a segmenti, finestre, perfetta/anticipo/ritardo/sbagliata/mancata, note in più, bending, live stabile, 34 test) e IntegrationTests (catena Timeline → TabSynth → PitchDSP → Scoring, 15 test: 100% su audio pulito a 48/44,1 kHz, ±20 cent mai sbagliate, ogni errore iniettato classificato correttamente). Revisione fatta, problemi importanti corretti. (Passi 1-4: scheletro, TabModel/TabImport, Timeline, TabSynth/PitchDSP.)

## Prossimo passo
Passo 10: branch `step/10-testflight`. AppIcon; workflow TestFlight (manuale, su tag di versione, controllo mensile che ricarica se la build ha più di 70 giorni; chiave API nei secret, mai stampata); fino all'account sviluppatore basta che la build firmabile compili (già: build dispositivo senza firma). docs/SETUP_TESTFLIGHT.md (passi su App Store Connect, workflow programmati disattivati dopo 60 giorni), docs/ALPHA1_CHECKLIST.md. Poi checkpoint Alpha 1: tag `v0.1.0-alpha1`, README, riepilogo.

## Problemi aperti
- Da verificare sull'iPad (checklist Alpha 1): il nodo di lettura del segnale pulito in parallelo a ToneX riceve davvero l'audio; con un cavo di loopback la latenza residua dopo la calibrazione è di pochi ms sia a 128 sia a 256 campioni; formato accettato da ToneX (mono/stereo); comportamento con l'app ToneX aperta in background.
- Scoring + PitchDSP: verificare con registrazioni vere note sovrapposte e bending; il punteggio a sola altezza non distingue un bending dalla nota d'arrivo suonata dritta.
- PitchDSP: misurare su iPad il costo reale in release (MPM con due FFT da 4096 ogni 5 ms); se serve, FFT reale o Accelerate tramite `FFTTransform`. Un vibrato che parte proprio sull'attacco può spostare l'altezza misurata della nota: verificare con registrazioni vere (modalità diagnostica).
- Da verificare con file reali dell'utente (checklist Alpha 1): .gp5 (layout byte per byte), significato di `Repeat count` e unità del tempo (secondo numero di `Value`) nei .gp.
- Manca un AppIcon (Assets.xcassets): non serve per il simulatore, ma è obbligatorio per la build firmabile/TestFlight (passo 10).
- Calibrazione e runner di esercizio leggono lo stesso buffer d'ingresso: oggi si escludono per navigazione (la calibrazione si apre solo dalla libreria, dopo che la schermata di esercizio si è chiusa); renderlo garantito dal codice (un solo lettore registrato in AppModel).
- App: un solo avviso alla volta (uno nuovo sostituisce il precedente); l'audio non si ferma quando l'app va in background (valutare con ToneX sull'iPad).
- Il test di interfaccia dell'esercizio completo gira solo su iPad; su iPhone solo avvio e importazione.

## Cose che servono dall'utente
- [ ] (Più avanti) Account sviluppatore Apple per TestFlight: per ora rimandato, si usa solo GitHub Actions.

## Ambiente locale (Windows)
- GitHub CLI: installato (2.86.0) e autenticato come Ignus86.
- Swift: 6.4.3 installato e funzionante (test TabModel verdi in locale). Vedi CLAUDE.md per il PATH.
