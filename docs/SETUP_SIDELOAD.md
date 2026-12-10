# Installare l'app sull'iPad gratis (senza account sviluppatore)

Senza i 99 €/anno dell'Apple Developer Program non si può usare TestFlight, ma si può installare l'app dal PC
Windows con il proprio **Apple ID normale** e il programma **Sideloadly**, che firma l'app al momento
dell'installazione.

**Limiti** (imposti da Apple agli Apple ID gratuiti):
- L'app **smette di aprirsi dopo 7 giorni**: va reinstallata dal PC (stesso procedimento). I dati dell'app
  (libreria, frasi, storico, impostazioni) restano, purché non la elimini dall'iPad.
- Al massimo 3 app installate così contemporaneamente, e al massimo 10 nuovi identificativi di app (App ID) ogni
  7 giorni per Apple ID. Reinstallare la stessa app non ne consuma di nuovi.
- Ogni aggiornamento passa dal PC.

## 1. Scaricare l'app (`.ipa`)

Il workflow **IPA** di GitHub Actions la prepara da solo, senza firma:
- **Versioni con tag** (es. `v0.1.0-alpha1.1`): pagina
  [Releases](https://github.com/Ignus86/GuitarPracticeApp/releases) → la versione più recente → scarica il file
  `GuitarPractice-….ipa`. Non serve essere collegati a GitHub.
- **Ultima versione di main**: GitHub → Actions → IPA → l'esecuzione più recente verde → in fondo, "Artifacts" →
  scarica (serve essere collegati a GitHub; arriva come `.zip`: estrai il `.ipa` che contiene). Restano 30 giorni.

## 2. Preparare il PC (una volta sola)

1. **iTunes, versione dal sito Apple (obbligatorio)**: porta i driver per parlare con l'iPad. Sideloadly **non**
   funziona con le versioni del Microsoft Store: se le hai, prima disinstalla (Impostazioni di Windows → App) iTunes,
   iCloud e "Dispositivi Apple" presi dallo Store.
   - iTunes 64 bit: https://www.apple.com/itunes/download/win64
   - Non serve aprirlo né accedere: basta che sia installato.
2. **iCloud, versione dal sito Apple (solo se serve)**: Sideloadly la indica come richiesta (la usa per l'accesso con
   l'Apple ID). Prova prima senza: se al momento di installare l'app Sideloadly dà errore di accesso/login,
   installala da qui (link indicato da sideloadly.io; i link normali di Apple su Windows 11 aprono lo Store):
   https://updates.cdn-apple.com/2020/windows/001-39935-20200911-1A70AA56-F448-11EA-8CC0-99D41950005E/iCloudSetup.exe
   - Non serve accedere a iCloud: basta che sia installato.
3. **Sideloadly** (gratuito), solo dal sito ufficiale: https://sideloadly.io/SideloadlySetup64.exe
4. Riavvia il PC.
5. Collega l'iPad col cavo, sbloccalo e tocca **Autorizza** quando chiede di fidarsi del computer.

## 3. Installare

1. Apri Sideloadly: in alto deve comparire il tuo iPad.
2. Trascina il file `.ipa` nella finestra (o clicca sull'icona dell'IPA e sceglilo).
3. In "Apple account" scrivi il tuo Apple ID, poi **Start**. Inserisci la password quando la chiede (e il codice
   a due fattori). Sideloadly usa le credenziali solo per farsi dare da Apple il certificato gratuito.
   Consiglio: se ti preoccupa, usa un Apple ID secondario creato apposta.
   **Non** attivare nelle opzioni avanzate il cambio di bundle ID: verrebbe installata un'app separata, senza i
   tuoi dati, che occupa un altro dei 3 posti.
4. Attendi "Done".

## 4. Sull'iPad (solo la prima volta)

Se apri l'app prima di questi passi vedrai "Modalità sviluppatore richiesta" o "Sviluppatore non autorizzato": è
normale.

1. **Modalità sviluppatore**: Impostazioni → Privacy e sicurezza → Modalità sviluppatore → attiva → l'iPad si
   riavvia → dopo il riavvio conferma "Attiva" e inserisci il codice dell'iPad. (L'opzione compare solo dopo aver
   installato la prima app così.)
2. **Fidati dello sviluppatore** (serve la connessione a internet): Impostazioni → Generali → VPN e gestione
   dispositivi → sotto "App sviluppatore" tocca il tuo Apple ID → **Autorizza**.
3. Apri **Guitar Practice**.

## Ogni 7 giorni (o per aggiornare)

Ripeti il punto 3 con il file `.ipa` più recente. Non eliminare l'app dall'iPad prima: così i dati restano.

Per non dimenticarlo, Sideloadly può rinnovare da solo la firma via Wi-Fi quando il PC è acceso e l'iPad è sulla
stessa rete (opzione di aggiornamento automatico nella sua finestra): utile per non far scadere l'app a metà
della checklist.

## Problemi comuni

- **"Impossibile verificare l'app" / l'app non si apre**: sono passati 7 giorni, oppure manca il punto 4.2.
- **Sideloadly non vede l'iPad**: cavo, iPad sbloccato, "Autorizza" sul computer; iTunes dal sito Apple.
- **Errore sul numero massimo di app / App ID**: limite degli Apple ID gratuiti; elimina un'altra app installata
  così o aspetta qualche giorno.
- **Errore di login**: controlla l'Apple ID su appleid.apple.com e riprova; tieni l'iPhone vicino per il codice a
  due fattori.
- **L'app si chiude subito all'apertura**: mandami il messaggio di errore di Sideloadly (finestra di log) e il
  modello di iPad: può mancare qualcosa nella build senza firma che va corretto.

Quando avrai l'account a pagamento, `docs/SETUP_TESTFLIGHT.md` spiega come passare a TestFlight (installazione
da link, aggiornamenti senza cavo, nessuna scadenza a 7 giorni).
