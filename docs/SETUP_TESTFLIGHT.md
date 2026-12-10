# Pubblicare su TestFlight senza Mac

Il workflow `.github/workflows/testflight.yml` firma l'app e la carica su TestFlight usando una **chiave API di
App Store Connect**. Nessun Mac: la firma è automatica ("cloud signing") con quella chiave.

Finché i secret non ci sono il workflow non fallisce: scrive solo un avviso "TestFlight skipped" con l'elenco di
quelli mancanti. La build firmabile per dispositivo viene comunque compilata a ogni PR dal workflow CI.

## Quando parte

- **A mano**: GitHub → Actions → TestFlight → Run workflow.
- **Su tag di versione**: `git tag v0.1.0-alpha1 && git push origin v0.1.0-alpha1`. La versione mostrata
  (`0.1.0`) viene dal tag; il numero di build è data e ora UTC, quindi cresce sempre.
- **Il giorno 1 e il 15 di ogni mese** (06:17 UTC): legge da App Store Connect l'età dell'ultima build valida e
  ricarica solo se ha più di **70 giorni**. Le build TestFlight scadono dopo 90 giorni: con un controllo ogni 15
  giorni la build più vecchia arriva al massimo a circa 86 giorni. Un controllo solo mensile non bastava: una build
  di 60 giorni non verrebbe ricaricata e al controllo dopo ne avrebbe già 90.

## Passi che solo il titolare dell'account Apple può fare

Servono un Apple Developer Program attivo (99 €/anno) e l'accesso ad App Store Connect come Account Holder o Admin.

1. **Bundle ID** — developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → "+" → App IDs → App.
   - Description: `Guitar Practice`
   - Bundle ID (Explicit): `io.github.ignus86.guitarpractice`
   - Nessuna capability da attivare.
2. **App** — appstoreconnect.apple.com → App → "+" → Nuova app.
   - Piattaforma iOS, nome `Guitar Practice` (se è già preso, aggiungi un suffisso: il nome sull'iPad resta
     "Guitar Practice"), lingua principale Italiano, bundle ID quello del punto 1, SKU `guitarpractice`.
3. **Attivare l'API (solo la prima volta, solo l'Account Holder)** — App Store Connect → Utenti e accessi →
   Integrazioni → App Store Connect API → "Richiedi accesso" e accetta i termini. Finché non è fatto nessuno,
   nemmeno un Admin, può creare chiavi del team.
4. **Chiave API** — stessa pagina → Chiavi del team → "+".
   - Nome: `GitHub Actions TestFlight`.
   - Accesso: **Admin**. È il ruolo minimo che funziona senza Mac: la firma automatica deve creare e usare un
     certificato di distribuzione gestito nel cloud, e alle chiavi del team (a differenza degli utenti) non si
     possono dare i permessi aggiuntivi sui certificati con un ruolo più basso come App Manager.
   - Cosa può fare una chiave Admin: gestire app, build, TestFlight, utenti e certificati; **non** può firmare
     accordi né toccare pagamenti e banche. Per limitare il rischio: una chiave dedicata solo a questo workflow,
     salvata solo nei secret di GitHub, revocabile in ogni momento (la revoca non tocca app né build).
   - Se il titolare non vuole dare una chiave Admin, l'alternativa è fastlane match (certificato e profilo
     creati una volta e salvati cifrati in un repository privato): serve comunque un Admin una volta sola per
     crearli, e il workflow va adattato.
   - Scarica il file `AuthKey_XXXXXXXXXX.p8` (si può scaricare **una sola volta**). Annota **Key ID** e
     **Issuer ID** (in alto nella pagina).
5. **Team ID** — developer.apple.com → Account → Membership details → Team ID (10 caratteri).
6. **Tester** (chi installerà l'app sull'iPad):
   1. App Store Connect → Utenti e accessi → "+" → nome, cognome ed email dell'Apple ID del tester; ruolo minimo
      (es. **Sviluppatore** o **Marketing**); in "App" scegli solo Guitar Practice → Invita.
   2. Il tester accetta l'invito ricevuto per email.
   3. App Store Connect → l'app → TestFlight → Test interno → "+" crea un gruppo (es. `Tester`) → aggiungi il
      tester → attiva la **distribuzione automatica** delle nuove build al gruppo.
   4. Sull'iPad: installa l'app **TestFlight** dall'App Store, accedi con lo stesso Apple ID e accetta l'invito.

Se la chiave è di un account altrui: il titolare fa i punti 1–5 e ti passa Key ID, Issuer ID, Team ID e il file .p8
attraverso un canale privato; tu li metti nei secret (punto sotto) e poi cancelli il file locale.

## Secret su GitHub

Repository → Settings → Secrets and variables → Actions → New repository secret:

| Nome | Valore |
|---|---|
| `ASC_KEY_ID` | Key ID della chiave (10 caratteri) |
| `ASC_ISSUER_ID` | Issuer ID (UUID) |
| `ASC_KEY_P8` | il **contenuto** del file .p8, incluse le righe `-----BEGIN PRIVATE KEY-----` e `-----END PRIVATE KEY-----` |
| `APPLE_TEAM_ID` | Team ID |

Il workflow scrive la chiave in un file temporaneo con permessi solo per il proprietario, non la stampa mai e la
cancella alla fine (anche se qualcosa fallisce). GitHub oscura comunque i secret nei log. I workflow lanciati da
fork non ricevono i secret.

Per revocare: App Store Connect → Chiavi del team → Revoca, poi cancella i secret su GitHub.

## Prima pubblicazione

1. Actions → TestFlight → Run workflow (su `main`).
2. Dopo 10–30 minuti la build compare in App Store Connect → TestFlight. Al primo caricamento Apple può chiedere
   di completare le informazioni di test (email di contatto, descrizione): compilale una volta.
3. Sull'iPad apri TestFlight e installa.

## Il controllo periodico si è fermato?

GitHub **disattiva i workflow programmati** dei repository pubblici senza attività (commit) da **60 giorni**, e
manda un'email al proprietario. Le esecuzioni programmate non contano come attività: senza nuovi commit il
controllo si ferma circa 60 giorni dopo l'ultimo. Il controllo parte solo dalla versione del workflow su `main`.
Consiglio: un promemoria in calendario ogni 50 giorni per controllare.

Come accorgersene:
- GitHub → Actions → TestFlight: compare il banner "This scheduled workflow is disabled because there hasn't been
  activity in this repository for at least 60 days".
- Da terminale: `gh workflow list --all` mostra `disabled_inactivity` accanto a TestFlight.
- In TestFlight sull'iPad la build mostra "Scade tra N giorni" con N sotto 20.

Come riattivarlo:
- GitHub → Actions → TestFlight → "Enable workflow", oppure `gh workflow enable testflight.yml`.
- Poi lancialo subito a mano (Run workflow) se la build ha più di 70 giorni.

## Problemi comuni

| Errore | Causa e rimedio |
|---|---|
| `No profiles for 'io.github.ignus86.guitarpractice' were found` | Bundle ID non registrato (punto 1) o Team ID sbagliato. |
| `Cloud signing permission error` / non può creare certificati | Chiave senza ruolo Admin: vedi punto 4. |
| `Your team has no devices from which to generate a provisioning profile` | Non dovrebbe succedere: l'archivio è creato senza firma e la firma avviene solo all'esportazione per l'App Store. Se compare (es. una versione di Xcode che firma comunque in sviluppo), registra l'iPad: developer.apple.com → Devices → "+" → nome e UDID. Senza Mac l'UDID si legge da Windows con l'app **Dispositivi Apple** (o iTunes): collega l'iPad, nella scheda del dispositivo clicca sul numero di serie finché compare l'UDID, poi copialo. |
| Esportazione fallisce con "archive is not signed" | Questa versione di Xcode non firma un archivio non firmato all'esportazione: registra l'iPad come sopra e nel workflow sostituisci `CODE_SIGNING_ALLOWED=NO` con `CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates` e i tre parametri `-authenticationKey…` (come nel passo di esportazione). |
| Certificati "Created via API" che si accumulano in developer.apple.com | Possono comparire se Xcode firma in sviluppo; si possono revocare senza conseguenze per le build già caricate. |
| `The bundle version must be higher than the previously uploaded version` | Non dovrebbe succedere (numero = data/ora); rilancia il workflow. |
| `Missing required icon file` | L'icona è in `App/Resources/Assets.xcassets`; rigenerala con `node scripts/assets/make-app-icon.js`. |
| `Invalid Pre-Release Train` / versione chiusa | La versione (es. 0.1.0) è già stata inviata in revisione per l'App Store: crea un tag con versione più alta. |
