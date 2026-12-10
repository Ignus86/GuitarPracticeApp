# Pubblicare su TestFlight senza Mac

Il workflow `.github/workflows/testflight.yml` firma l'app e la carica su TestFlight usando una **chiave API di
App Store Connect**. Nessun Mac: la firma è automatica ("cloud signing") con quella chiave.

Finché i secret non ci sono il workflow non fallisce: scrive solo un avviso "TestFlight skipped" con l'elenco di
quelli mancanti. La build firmabile per dispositivo viene comunque compilata a ogni PR dal workflow CI.

## Quando parte

- **A mano**: GitHub → Actions → TestFlight → Run workflow.
- **Su tag di versione**: `git tag v0.1.0-alpha1 && git push origin v0.1.0-alpha1`. La versione mostrata
  (`0.1.0`) viene dal tag; il numero di build è data e ora UTC, quindi cresce sempre.
- **Ogni mese** (il giorno 1 alle 06:17 UTC): legge da App Store Connect l'età dell'ultima build e ricarica solo
  se ha più di **70 giorni** (le build TestFlight scadono dopo 90).

## Passi che solo il titolare dell'account Apple può fare

Servono un Apple Developer Program attivo (99 €/anno) e l'accesso ad App Store Connect come Account Holder o Admin.

1. **Bundle ID** — developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → "+" → App IDs → App.
   - Description: `Guitar Practice`
   - Bundle ID (Explicit): `io.github.ignus86.guitarpractice`
   - Nessuna capability da attivare.
2. **App** — appstoreconnect.apple.com → App → "+" → Nuova app.
   - Piattaforma iOS, nome `Guitar Practice` (se è già preso, aggiungi un suffisso: il nome sull'iPad resta
     "Guitar Practice"), lingua principale Italiano, bundle ID quello del punto 1, SKU `guitarpractice`.
3. **Chiave API** — App Store Connect → Utenti e accessi → Integrazioni → App Store Connect API → Chiavi del team → "+".
   - Nome: `GitHub Actions TestFlight`.
   - Accesso: **App Manager** (permessi minimi per caricare build e gestire TestFlight). La firma automatica deve
     creare un certificato di distribuzione gestito nel cloud: se l'archiviazione fallisce con un errore sui
     certificati ("not allowed to create … certificates"), crea una nuova chiave con ruolo **Admin** e revoca
     quella vecchia.
   - Scarica il file `AuthKey_XXXXXXXXXX.p8` (si può scaricare **una sola volta**). Annota **Key ID** e
     **Issuer ID** (in alto nella pagina).
4. **Team ID** — developer.apple.com → Account → Membership details → Team ID (10 caratteri).
5. **Tester** — App Store Connect → l'app → TestFlight → Test interno → "+" e aggiungi chi deve installarla
   (deve essere utente del team). Sull'iPad: installa l'app **TestFlight** dall'App Store e accetta l'invito.

Se la chiave è di un account altrui: il titolare fa i punti 1–4 e ti passa Key ID, Issuer ID, Team ID e il file .p8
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

## Il controllo mensile si è fermato?

GitHub **disattiva i workflow programmati** dei repository senza attività (commit) da **60 giorni**, e manda
un'email al proprietario.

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
| `Cloud signing permission error` / non può creare certificati | Chiave con ruolo insufficiente: vedi punto 3. |
| `The bundle version must be higher than the previously uploaded version` | Non dovrebbe succedere (numero = data/ora); rilancia il workflow. |
| `Missing required icon file` | L'icona è in `App/Resources/Assets.xcassets`; rigenerala con `node scripts/assets/make-app-icon.js`. |
| `Invalid Pre-Release Train` / versione chiusa | La versione (es. 0.1.0) è già stata inviata in revisione per l'App Store: crea un tag con versione più alta. |
