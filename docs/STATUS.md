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
| 10 | Workflow TestFlight, SETUP_TESTFLIGHT.md, ALPHA1_CHECKLIST.md | ✅ fatto |
| 11 | Installazione gratuita: workflow IPA senza firma + SETUP_SIDELOAD.md (Sideloadly) | ✅ fatto |
| 12 | Base MP3 con allineamento manuale (anticipata dall'Alpha 5 su richiesta dell'utente) | ✅ fatto |
| 13 | Fix .gp5 reali: traccia batteria (suoni MIDI nel campo tasto) solo ritmo | ✅ fatto |

## Alpha 1: criteri di "fatto"

| Criterio | Stato |
|---|---|
| Tutti i test verdi in CI (moduli e app) | ✅ |
| ≥98% di note classificate bene su audio sintetico, ±20 cent mai sbagliate | ✅ (IntegrationTests: 100%) |
| Build su TestFlight dal workflow, o almeno build firmabile che compila in CI | 🟡 build Release per dispositivo senza firma compila in CI e viene pubblicata come `.ipa` per l'installazione gratuita (Sideloadly); TestFlight in attesa dell'account sviluppatore (workflow pronto, mai eseguito con i secret) |
| Latenza misurata sotto 20 ms sull'iPad con iRig e ToneX | ⚪ da verificare (checklist punto 4) |
| Checklist manuale superata (file propri, frase bene/male, punteggio credibile) | ⚪ da fare (`docs/ALPHA1_CHECKLIST.md`) |
| Revisione indipendente di architettura, thread audio e test, problemi risolti | ✅ a ogni passo |
| README per ogni modulo, CLAUDE.md e DECISIONS aggiornati | ✅ |

Il tag `v0.1.0-alpha1` è un **candidato**: l'Alpha 1 è chiusa quando i tre punti aperti sopra sono verificati.

## Ultimo passo completato
Passo 12 (PR #12): base audio per brano (MP3/M4A/WAV/AIFF) suonata con la tablatura. Allineamento manuale: inizio della battuta 1 (proposto dall'inizio della musica, segnato a orecchio, ritocchi ±0,01 s) e rapporto di tempo da una seconda battuta; la base è preparata per frase e velocità (taglio + time-stretch senza cambiare intonazione), suona sotto il conteggio e riparte a ogni giro; volume proprio; Ascolta con metronomo per verificare. Test su modello, archivio, mixer/runner, lettura e stretch reali sul simulatore, test di interfaccia.
Passo 11 (PR #11): workflow `ipa.yml` (IPA senza firma ridotta come in archiviazione, a ogni push su main come artifact; per i tag `v*` allegata alla release da un job separato con permessi di scrittura e nome file stabile), guida `docs/SETUP_SIDELOAD.md` per installarla gratis con Sideloadly e un Apple ID normale (scade ogni 7 giorni), checklist aggiornata.
Passo 10 (PR #10): icona generata da script, workflow TestFlight (manuale, tag, controllo il 1 e 15 del mese con ricarica oltre i 70 giorni, firma solo in esportazione con chiave API, chiave mai stampata), build Release per dispositivo in CI, docs/SETUP_TESTFLIGHT.md e docs/ALPHA1_CHECKLIST.md, README. Revisione fatta, problemi importanti corretti.
Passo 9 (PR #9): TabUI (tablatura che scorre, colori, anteprima del giro successivo in loop), PracticeRunner e LatencyCalibration in AudioCore, SongLibrary in Persistence, schermate dell'app (libreria, brano, esercizio, audio/ToneX, impostazioni con calibrazione, storico, diagnostica nascosta), catalogo italiano, test di interfaccia su iPad (importazione, frase, esercizio completo) e iPhone (avvio e importazione), build per dispositivo senza firma in CI. Revisione fatta, problemi importanti corretti.
Passo 8 (PR #8): Persistence — archivio su file JSON (brani + originali, frasi, tentativi in append, ultima sessione, impostazioni dell'app), versione dello schema e migrazioni, sola lettura se l'indice è illeggibile o più nuovo, backup e ricostruzione, nomi file senza collisioni; 13 test. Revisione fatta, problemi critici corretti.
Passo 7 (PR #7): AudioCore (buffer circolare senza lock con atomici C11, mixer in tempo reale di conteggio/metronomo/guida, planner, misuratore di livello, motore finto da WAV con latenze simulate, calibrazione, registrazione diagnostica; 28 test) e AudioEngine iOS (sessione a bassa latenza, iRig, ToneX AUv3 con adattatore di formato e stato salvato, segnale pulito prima del plugin, interruzioni/iRig/reset gestiti; compila e testato sul simulatore in CI). Revisione fatta, problemi importanti corretti.
Passo 6 (PR #6): PracticeCore — sessione (conteggio, loop, pausa/ripresa, stop che salva i giri completi), giudizio limitato all'input analizzato con latenza, `PracticeSchedule` per il motore audio (clic, guida, "Ascolta"), `PracticeStore` per Persistence, `LatencyCalibrator`, file di configurazione unico con avvisi; 34 test. Revisione fatta, problemi importanti corretti.
Passo 5 (PR #5): Scoring (DP a segmenti, finestre, perfetta/anticipo/ritardo/sbagliata/mancata, note in più, bending, live stabile, 34 test) e IntegrationTests (catena Timeline → TabSynth → PitchDSP → Scoring, 15 test: 100% su audio pulito a 48/44,1 kHz, ±20 cent mai sbagliate, ogni errore iniettato classificato correttamente). Revisione fatta, problemi importanti corretti. (Passi 1-4: scheletro, TabModel/TabImport, Timeline, TabSynth/PitchDSP.)

## Prossimo passo
Checkpoint Alpha 1: nuovo tag candidato `v0.1.0-alpha1.3` (Alpha 1 + base MP3, `.ipa` nella release) da provare con la checklist, inclusa la sezione 5b. In attesa dell'utente: installazione gratuita (`docs/SETUP_SIDELOAD.md`) e prova sull'iPad con la checklist (vedi sotto). Nel frattempo, senza bisogno dell'utente: rendere garantito dal codice il lettore unico del buffer (calibrazione/esercizio), mostrare la latenza del plugin accanto a quella reale. Dopo la prova: correggere i problemi trovati, con nuovi test dalle registrazioni diagnostiche. Le Alpha 2–5 (roadmap in docs/PROMPT.md) vanno su branch separati e si uniscono solo dopo la prova dell'Alpha 1.

## Problemi aperti
- Da verificare sull'iPad (checklist Alpha 1): il nodo di lettura del segnale pulito in parallelo a ToneX riceve davvero l'audio; con un cavo di loopback la latenza residua dopo la calibrazione è di pochi ms sia a 128 sia a 256 campioni; formato accettato da ToneX (mono/stereo); comportamento con l'app ToneX aperta in background.
- Scoring + PitchDSP: verificare con registrazioni vere note sovrapposte e bending; il punteggio a sola altezza non distingue un bending dalla nota d'arrivo suonata dritta.
- PitchDSP: misurare su iPad il costo reale in release (MPM con due FFT da 4096 ogni 5 ms); se serve, FFT reale o Accelerate tramite `FFTTransform`. Un vibrato che parte proprio sull'attacco può spostare l'altezza misurata della nota: verificare con registrazioni vere (modalità diagnostica).
- .gp5 reale dell'utente (v5.00, 6 tracce con batteria) letto fino all'ultimo byte dopo il fix della batteria (step 13). .gp3/.gp4 non supportati: l'utente ne ha (richiesta probabile).
- Da verificare con file reali dell'utente (checklist Alpha 1): significato di `Repeat count` e unità del tempo (secondo numero di `Value`) nei .gp.
- La latenza reale mostrata non include il ritardo interno del plugin (`AUAudioUnit.latency` di ToneX): aggiungerlo o mostrarlo accanto.
- TestFlight: il workflow non è mai stato eseguito con i secret. L'archivio è creato senza firma e firmato solo all'esportazione; se la versione di Xcode del runner non lo permette, piano B in docs/SETUP_TESTFLIGHT.md (registrare l'iPad e firmare in archiviazione).
- Base: mono (il mixer è mono); tempo costante (una registrazione che accelera o rallenta non si segue); la registrazione deve seguire le ripetizioni come scritte nel file (le frasi dentro una ripetizione prendono le battute giuste dalla registrazione). Time-stretch: attacchi spostati fino a ~20 ms a metà velocità (misurato in CI): verificare a orecchio sull'iPad con un MP3 vero a 100% e 50% (anche il ritardo iniziale degli MP3 tra anteprima e preparazione). Base limitata a 8 minuti per presa (memoria: picco reale 2-3 volte i ~92 MB durante la preparazione; da misurare su iPhone). File audio senza estensione: potrebbero risultare illeggibili. "Segna qui" compensa latenza d'uscita + 50 ms di riflesso. Nessuna velocità o traccia indipendente della base (resto dell'Alpha 5).
- Installazione gratuita: la build senza firma non è mai stata firmata con Sideloadly e installata su un dispositivo vero; da verificare alla prima installazione.
- La modalità diagnostica non resta attiva dopo il riavvio dell'app (va riattivata).
- Calibrazione e runner di esercizio leggono lo stesso buffer d'ingresso: oggi si escludono per navigazione (la calibrazione si apre solo dalla libreria, dopo che la schermata di esercizio si è chiusa); renderlo garantito dal codice (un solo lettore registrato in AppModel).
- App: un solo avviso alla volta (uno nuovo sostituisce il precedente); l'audio non si ferma quando l'app va in background (valutare con ToneX sull'iPad).
- Il test di interfaccia dell'esercizio completo gira solo su iPad; su iPhone solo avvio e importazione.

## Cose che servono dall'utente
- [ ] Installare l'app gratis con `docs/SETUP_SIDELOAD.md` (Sideloadly + Apple ID normale).
- [ ] (Facoltativo, quando vorrai TestFlight) Account sviluppatore Apple e i passi 1–6 di `docs/SETUP_TESTFLIGHT.md` (bundle ID, app, attivazione API, chiave **Admin**, Team ID, tester), poi i 4 secret su GitHub.
- [ ] Prova sull'iPad con `docs/ALPHA1_CHECKLIST.md` (latenza, frase bene/male, file propri .gp/.gp5) e, se possibile, registrazioni diagnostiche dei casi in cui il punteggio sbaglia.

## Ambiente locale (Windows)
- GitHub CLI: installato (2.86.0) e autenticato come Ignus86.
- Swift: 6.4.3 installato e funzionante (test TabModel verdi in locale). Vedi CLAUDE.md per il PATH.
