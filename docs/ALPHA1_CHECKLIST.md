# Checklist di prova manuale — Alpha 1

Da fare sull'iPad (iOS 18) con iRig HD 2, cuffie collegate all'iRig e ToneX installato. Segna ogni punto;
se qualcosa non va, annota cosa hai fatto e cosa è successo, e se possibile manda una registrazione
diagnostica (punto 9).

## 0. Preparazione
- [ ] App installata gratis col PC (vedi `docs/SETUP_SIDELOAD.md`) oppure da TestFlight se hai l'account a
      pagamento (vedi `docs/SETUP_TESTFLIGHT.md`). Gratis l'app dura 7 giorni: fai la checklist entro quel tempo.
- [ ] iRig HD 2 collegato all'iPad, chitarra collegata all'iRig, cuffie nell'uscita dell'iRig.
- [ ] Al primo avvio dell'audio l'app chiede il microfono una sola volta, con un testo in italiano che spiega il
      motivo. Consenti.

## 1. Importazione
- [ ] Da **File**: libreria → Importa → scegli un tuo `.gp` (Guitar Pro 7/8). Si apre la scheda del brano.
- [ ] Da **Safari**: scarica un `.gp5`, Condividi → Guitar Practice. Il brano compare in libreria.
- [ ] Nella scheda: titolo, artista, **accordatura**, capotasto, **tempo** e numero di battute corrispondono al
      file (confronta con Guitar Pro o col sito).
- [ ] Con più tracce: viene proposta la prima traccia di chitarra; puoi cambiarla.
- [ ] Un file non valido (es. un `.txt` rinominato in `.gp`) mostra un messaggio chiaro, l'app non si chiude.

## 2. Frasi
- [ ] Scegli un intervallo di battute (es. 17–20), dai un nome ("assolo, battute 17-20") e salva.
- [ ] La frase compare nell'elenco; tenendo premuto: Storico ed Elimina (con conferma).

## 3. Audio e ToneX
- [ ] Esercizio → Audio → Plugin: compare **ToneX**. Sceglilo, poi "Scegli il preset": si apre l'interfaccia di
      ToneX, scegli un preset, chiudi con Fine.
- [ ] In cuffia senti la chitarra **con il suono di ToneX**.
- [ ] Chiudi e riapri l'app: ToneX e il preset sono ancora quelli scelti.
- [ ] Tre cursori (chitarra, metronomo, guida) cambiano il volume separatamente e restano dopo il riavvio.
- [ ] Indicatore di livello: suonando forte non va in rosso ("distorsione"); se va in rosso abbassa il guadagno
      dell'iRig. Suonando piano compare "segnale troppo basso".
- [ ] Senza ToneX (scegli "Nessuno (pulito)"): senti la chitarra pulita e puoi esercitarti lo stesso.
- [ ] (Facoltativo) Se ToneX non si carica o non è più installato, all'avvio compare un messaggio che lo spiega e
      puoi esercitarti in pulito. Non serve disinstallare ToneX per provarlo (perderesti i preset): se ti capita,
      segnalalo qui.

## 4. Latenza
- [ ] Impostazioni → Latenza: è mostrata la **latenza reale** in ms e il buffer (atteso 128 o 256 campioni).
- [ ] **Calibra la latenza**: suona una corda a vuoto esattamente su ognuno degli 8 click. Compare lo scarto
      calibrato in ms. Ripeti 2–3 volte: il valore resta piccolo (pochi ms, può essere anche negativo) e cambia
      di poco. Serve a compensare il punteggio, non è una latenza da sommare.
- [ ] **Criterio Alpha 1**: con ToneX caricato, la **latenza reale (ingresso + uscita)** mostrata nelle
      impostazioni è **sotto 20 ms**. Annota: ______ ms (buffer ______ campioni). Il valore mostrato non include
      l'eventuale ritardo interno di ToneX: se in cuffia il ritardo si sente, annotalo.
- [ ] Suonando, il ritardo tra plettrata e suono in cuffia non disturba.

## 5. Esercizio
- [ ] Apri una frase: la tablatura a 6 corde è leggibile con l'iPad in orizzontale, la linea "adesso" è fissa.
- [ ] Suona: conteggio di una battuta, poi la tablatura scorre. Il metronomo si può spegnere.
- [ ] Velocità: al 50% il BPM mostrato è la metà di quello del brano e la tablatura scorre più lenta.
- [ ] Ascolta: senti la frase suonata dalla chitarra sintetica alla velocità scelta; il pulsante torna "Suona" da solo.
- [ ] Suono guida attivo: la senti mentre suoni.
- [ ] Loop: la frase riparte da sola, con un punteggio per ogni giro ("Giro 1: …%", "Giro 2: …%").

## 5b. Base (MP3)
- [ ] Nella scheda del brano → Base → **Importa base…**: scegli un MP3 (o M4A/WAV) dall'app File. Si apre
      "Allinea base" con l'inizio della battuta 1 già proposto (dove comincia la musica).
- [ ] Riproduci la base, tocca **Segna qui l'inizio della battuta 1** sul primo tempo della battuta 1, poi
      correggi con ±0,01/±0,1 s.
- [ ] Apri una frase, metronomo attivo, **Ascolta**: i clic cadono a tempo con la base. Se no, menu ⋯ →
      Allinea base, correggi, chiudi: la base si prepara di nuovo da sola.
- [ ] (Solo se la base "scivola" andando avanti) Battuta di controllo lontana → ascoltala → **Segna qui la
      battuta di controllo**: il tempo si corregge (es. 100,8 %). Riprova con Ascolta.
- [ ] Suona una frase a metà del brano: durante il conteggio senti già la base (la battuta prima della frase),
      poi la frase; in loop la base riparte con la frase a ogni giro.
- [ ] Velocità al 50%: la base rallenta **senza cambiare intonazione** e resta a tempo con la tablatura.
- [ ] Cursore "Base" in Audio: cambia il volume della base e resta dopo il riavvio.
- [ ] Il punteggio non cambia con la base accesa o spenta (l'app ascolta solo la chitarra dall'iRig).
- [ ] Rimuovi base (con conferma): frasi e storico restano.

## 6. Punteggio (il punto più importante)
- [ ] Suona la frase **bene**: quasi tutte le note verdi, punteggio alto (es. sopra 85% a difficoltà normale).
- [ ] Suona la frase **male** (salta note, sbagliane alcune, vai fuori tempo): le note sbagliate/mancate sono rosse,
      quelle fuori tempo gialle, il punteggio scende.
- [ ] Il colore delle note corrisponde a quello che senti di aver suonato. Annota i casi strani (quale battuta,
      quale tecnica: bending, hammer-on, slide…).
- [ ] Riepilogo: percentuale, conteggi per tipo, scarto medio in ms, battute con più errori, note in più.
- [ ] Facile / normale / difficile cambiano davvero la tolleranza.

## 7. Interruzioni
- [ ] Durante un esercizio **scollega l'iRig**: l'esercizio va in pausa con un messaggio; ricollega e premi
      Riprendi: riparte con il conteggio, senza riavviare l'app.
- [ ] Ricevi una **chiamata** (o fai partire un allarme): pausa, poi Riprendi.
- [ ] Apri l'app ToneX, torna nell'app senza chiuderla e suona: se l'audio si blocca compare l'avviso che
      suggerisce di chiudere ToneX; chiudila e premi Riprendi.

## 8. Storico e riavvio
- [ ] Storico della frase: ogni tentativo con data, velocità, BPM e punteggio.
- [ ] Chiudi l'app (dal selettore app) e riaprila: riparte **dall'ultima frase studiata**, con le stesse
      impostazioni; un tocco su "Suona" e sei pronto.

## 9. Modalità diagnostica (per mandarmi registrazioni vere)
- [ ] Impostazioni → tocca **5 volte** "Versione": la modalità diagnostica si attiva subito e
      compare la sezione Diagnostica (si spegne con il suo interruttore o chiudendo l'app: va riattivata a ogni avvio).
- [ ] Fai un esercizio (Suona, poi Stop o fino alla fine); alla fine compare "Esporta registrazione": condividi i due file (`take.wav`, `take.json`)
      via AirDrop/Mail. Con questi file creo nuovi test sui casi in cui il punteggio sbaglia.

## Esito
- Data: ________  Versione/build (nome del file .ipa o TestFlight): ________
- Problemi trovati: ________________________________________________
