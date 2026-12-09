
Sei un ingegnere senior iOS e di audio digitale. Costruisci con me, passo dopo passo, un'app per iPad (e iPhone) per esercitarsi alla chitarra elettrica. Io sono un chitarrista, non uno sviluppatore iOS esperto: spiegami le scelte importanti in modo semplice e chiedimi conferma solo per decisioni difficili da annullare.
L'idea dell'app. Suono quasi sempre con suoni molto distorti, usando il plugin ToneX di IK Multimedia e un'interfaccia iRig HD 2. Voglio un'app che funzioni come Yousician, ma con le tablature che carico io: importo un assolo in formato Guitar Pro, la tablatura scorre a tempo, io suono e l'app mi dice nota per nota se l'ho presa giusta e a tempo, con un punteggio finale di accuratezza. Nel tempo voglio vedere i miei progressi su ogni frase e a ogni velocità.
Il principio guida è attrito zero. Apro l'app, scelgo la frase e suono: niente passaggi di file tra app, niente configurazioni ripetute. Ogni scelta che aggiunge un passaggio manuale va evitata o motivata.
Il punto tecnico centrale. In cuffia devo sentire il suono processato da ToneX, ma l'analisi delle note va fatta sul segnale pulito della chitarra, prima di ToneX, perché la distorsione rende inaffidabile il riconoscimento. L'app quindi ospita ToneX come plugin AUv3 e legge il segnale in ingresso prima del plugin.
Lo scopo di questa prima fase è l'Alpha 1: importare una tablatura, suonarci sopra e ricevere un punteggio come in Yousician. Le altre funzioni arrivano dopo, ma l'architettura deve già prevederle.
Come lavorare con me:
• All'inizio leggi tutto questo documento. Poi, in un solo messaggio, fammi solo le domande indispensabili (modello di iPad e versione di iPadOS, account TestFlight mio o di un amico, repository pubblico o privato) e proponi un piano di massimo 10 righe. Dopo le mie risposte procedi senza chiedere altre conferme.
• Crea alla radice un CLAUDE.md con struttura del progetto, convenzioni e comandi di build e test, così ogni sessione futura riparte con lo stesso contesto.
• L'Alpha 1 è pensata per iPad in orizzontale; su iPhone deve almeno funzionare. L'interfaccia è in italiano, con i testi separati dal codice, pronti per altre lingue.
• Tutte le soglie regolabili (finestre di tempo, tolleranze di intonazione, sensibilità del rilevamento) stanno in un unico file di configurazione, così posso tararle dopo le prime prove senza toccare la logica.
Vincoli tecnici
Non ho un Mac e non ne avrò uno. Sviluppo su Windows con te, e tutto ciò che richiede macOS gira nel cloud.
• Progetto Xcode generato, mai scritto a mano. Usa XcodeGen (project.yml) o Tuist: il file .xcodeproj non va versionato né modificato a mano, perché da Windows non posso aprirlo.
• Compilazione e test su GitHub Actions, con runner macOS e la versione stabile più recente di Xcode disponibile.
• La compilazione la fa GitHub, il più possibile. Ogni push compila e testa tutto su GitHub Actions: i moduli puri su runner Linux, l'app iOS e i test su simulatore su runner macOS. Lancia i workflow e leggine i risultati con GitHub CLI (gh), aspetta l'esito e correggi gli errori prima di andare avanti. Usa la cache per dipendenze e build. Se il repository è privato, tieni d'occhio i minuti consumati: quando ti avvicini al limite del piano, fai girare la parte macOS solo sulle pull request verso main e quando cambiano file dell'app, e avvisami.
• Distribuzione con TestFlight. Un workflow separato firma l'app e la carica su TestFlight usando una chiave API di App Store Connect salvata nei secret di GitHub. Parte a mano, su tag di versione e con un controllo programmato mensile che ricarica la build solo se quella su TestFlight ha più di 70 giorni, così non scade mai. Attenzione: GitHub può disattivare i workflow programmati nei repository senza attività da 60 giorni; spiega in docs/SETUP_TESTFLIGHT.md come accorgersene e riattivarlo. La chiave può essere di un account altrui: usa permessi minimi e non stamparla mai nei log.
• Firma senza Mac. Usa la firma automatica tramite la chiave API, oppure fastlane match. Le azioni che solo io o il titolare dell'account possiamo fare su App Store Connect (creare l'app e il bundle ID, creare la chiave, aggiungere i tester) scrivile passo passo in docs/SETUP_TESTFLIGHT.md.
• Swift su Windows lo installi tu. Al primo passo controlla se Swift e GitHub CLI ci sono; se mancano, installali da solo seguendo le istruzioni aggiornate di swift.org (di solito con winget, più i componenti di Visual Studio richiesti) e verifica che un pacchetto di prova compili. Se serve approvare permessi di amministratore, dimmelo. Swift in locale serve solo per un riscontro veloce sui moduli puri: la verifica che conta è su GitHub Actions. Se l'installazione non riesce, non bloccarti: annotalo in docs/STATUS.md e usa solo la CI.
  Moduli compatibili con Windows e Linux. I moduli di logica pura (tablature, sintesi, analisi audio, punteggio) devono compilare e passare i test anche con Swift su Windows e Linux. Quindi niente AVFoundation, Accelerate o UIKit in quei moduli; dove serve una FFT, usa un'implementazione in Swift puro dietro un'interfaccia, sostituibile con Accelerate su iOS.
• Target: iPadOS e iOS 17 o successivi, salvo che il mio iPad richieda un minimo più basso. Swift 6 con concorrenza stretta, SwiftUI per l'interfaccia.
• Dipendenze esterne minime, solo se ben mantenute e con licenza compatibile. Motivale sempre.
• Licenze. Per i formati Guitar Pro puoi studiare progetti open source come riferimento, ma non copiarne codice se la licenza non è compatibile. Annota le fonti in docs/DECISIONS.md.
Prima di scrivere codice audio, verifica sulla documentazione Apple aggiornata le API per ospitare plugin AUv3 e per la sessione audio a bassa latenza: le API cambiano, non affidarti alla memoria.
Architettura modulare
Ogni funzione vive in un modulo Swift Package separato, testabile da solo, con un'interfaccia pubblica piccola. Le dipendenze vanno in una sola direzione: dall'app verso i moduli di base, mai il contrario. Una modifica a un modulo non deve richiedere modifiche agli altri, finché l'interfaccia resta uguale.
Moduli di logica pura (compilano anche su Windows):
1.  TabModel – il modello dati: brano, tracce, battute, ritornelli, note con corda, tasto, durata, tempo, tecniche (bending, legato, slide, palm mute, vibrato, note legate, dead note, armonici). Nessuna dipendenza.
2.  TabImport – importa i file e li converte in TabModel. Un protocollo TabImporter con un'implementazione per formato, così aggiungerne uno nuovo non tocca il resto.
3.  Timeline – trasforma la tablatura in una sequenza di "note attese" con tempo assoluto in secondi, dati un fattore di velocità e un intervallo di battute. Espande ritornelli e finali alternativi e applica i cambi di tempo.
4.  TabSynth – genera audio di chitarra sintetica da una Timeline, con un modello di corda pizzicata (ad esempio Karplus-Strong). Serve al suono guida durante l'esercizio, ai test automatici con errori inseriti e, più avanti, come riferimento per il punteggio di similarità.
5.  PitchDSP – rilevamento dell'altezza (algoritmo YIN o MPM) e degli attacchi delle note (onset, ad esempio con spectral flux). Lavora su blocchi di campioni float, nessuna dipendenza da iOS.
6.  Scoring – confronta note attese e note rilevate e produce il risultato nota per nota e il punteggio. Regole configurabili, nessuna conoscenza dell'audio.
7.  PracticeCore – la logica della sessione: conteggio iniziale, stato (pronto, in corso, in pausa, finito), velocità, loop. Orchestra i moduli precedenti tramite protocolli.
Moduli specifici di iOS:
8.  AudioEngine – sessione audio, ingresso dall'iRig, hosting di ToneX come AUv3, metronomo e suono guida, lettura del segnale pulito prima del plugin, misura della latenza, gestione di interruzioni (chiamate, altre app) e scollegamento dell'iRig. Sta dietro un protocollo, con un'implementazione finta che legge file audio, usata nei test e sul simulatore.
9.  Persistence – salva brani importati, impostazioni e ogni tentativo (data, BPM, punteggio, risultati per nota). Implementa un protocollo definito in PracticeCore. I dati stanno nella cartella dell'app, così finiscono nel backup dell'iPad, e hanno un numero di versione per le migrazioni future.
10.  TabUI – il disegno della tablatura che scorre e il colore delle note colpite o mancate, in SwiftUI.
11.  App – schermate, navigazione e collegamento dei moduli. Solo assemblaggio, nessuna logica.
Regole di codice:
• Interfacce tramite protocolli, dipendenze passate dall'esterno, niente singleton.
• Codice e commenti in inglese; le spiegazioni a me in italiano.
• Sul thread audio in tempo reale: niente allocazioni di memoria, niente lock, niente async/await, niente log. I campioni passano al thread di analisi tramite un buffer circolare senza lock.
• Ogni modulo ha un breve README con scopo, interfaccia pubblica e come lanciarne i test.
• Commit piccoli e descrittivi, uno per passo logico. Ogni modulo nasce sul suo branch e si unisce a main solo con i test verdi in CI.
• Mantieni un file docs/DECISIONS.md dove annoti in due righe ogni scelta tecnica importante e il motivo.
Specifiche dell'Alpha 1
L'Alpha 1 è completa quando posso importare un assolo, suonarci sopra sentendo ToneX in cuffia e ricevere un punteggio nota per nota, come in Yousician.
1. Importazione delle tablature
• Apro un file dall'app File o dal "Condividi" di Safari e finisce nella libreria dell'app. L'app si registra per aprire i file .gp e .gp5, così compare tra le app proposte.
• Formati: .gp (Guitar Pro 7 e 8, un archivio zip con dentro un file XML score.gpif) e .gp5, molto diffuso nei siti di tablature. Valuta .gp3 e .gp4, simili al .gp5, se il costo è basso. Il .gpx di Guitar Pro 6 è più complicato: mettilo in coda.
• Se il file ha più tracce, scelgo quella da studiare; propongo in automatico la prima traccia di chitarra.
• Si leggono almeno: tempo e cambi di tempo, tempo in chiave, ritornelli e finali alternativi, accordatura e capotasto, note con corda e tasto, durate, legature, pause, bending, hammer-on e pull-off, slide, palm mute, vibrato, dead note e armonici.
• Dopo l'importazione vedo titolo, accordatura e tempo, per controllare che il file sia stato letto bene.
• Un file non leggibile mostra un messaggio chiaro, senza far chiudere l'app.
2. Libreria e scelta della frase
• Elenco dei brani importati, con titolo e artista.
• Scelgo un brano e un intervallo di battute da studiare, e posso salvarlo come "frase" con un nome mio, ad esempio "assolo, battute 17-20".
• All'apertura l'app riparte dall'ultima frase studiata, con le stesse impostazioni: un tocco e suono.
3. Schermata di esercizio
• Tablatura a 6 corde che scorre in orizzontale sotto una linea fissa che indica "adesso", leggibile su iPad tenuto in orizzontale.
• Conteggio iniziale di una battuta, metronomo attivabile, velocità regolabile dal 40% al 120% del tempo originale con il BPM mostrato.
• Suono guida: la frase suonata dalla chitarra sintetica di TabSynth, attivabile durante l'esercizio. Un tasto "Ascolta" fa sentire la frase da sola, alla velocità scelta, prima di suonarla.
• Loop sulle battute scelte, con ripartenza automatica e un punteggio per ogni giro.
• Ogni nota cambia colore appena passa: verde se presa a tempo, giallo se è la nota giusta ma leggermente in anticipo o in ritardo, rosso se sbagliata o mancata.
4. Audio e ToneX
• Ingresso dall'iRig HD 2, uscita in cuffia dall'iRig. Il permesso del microfono si chiede una volta sola, con un testo in italiano che spiega il motivo.
• L'app trova i plugin AUv3 installati e mi fa scegliere ToneX, ne apre l'interfaccia per scegliere il preset e ricorda plugin e stato tra un avvio e l'altro.
• In cuffia sento chitarra processata da ToneX, metronomo e suono guida, con tre cursori di volume separati.
• Il rilevamento delle note usa sempre il segnale pulito, prima di ToneX.
• Indicatore del livello d'ingresso, con avviso se il segnale è troppo basso o va in distorsione, perché il rilevamento dipende dal livello giusto.
• Latenza bassa: punta a buffer da 128 campioni e mostra la latenza reale nelle impostazioni.
• Calibrazione della latenza una tantum: suono qualche nota sui click del metronomo e l'app calcola lo scarto da compensare.
• Se scollego l'iRig o arriva una chiamata, l'esercizio va in pausa e riparte senza riavviare l'app.
• Se ToneX non è installato o non si carica, un messaggio lo spiega e posso esercitarmi comunque in pulito.
• Se l'audio si blocca perché l'app ToneX è aperta in background, un avviso chiaro suggerisce di chiuderla.
5. Rilevamento delle note
• Solo note singole, perché l'obiettivo sono gli assoli. Gli accordi nella tablatura si saltano senza penalità.
• Intervallo da Mi basso (circa 82 Hz) al 24° tasto del Mi cantino (circa 1319 Hz), adattato all'accordatura del brano.
• Il tempo di ogni nota lo dà l'attacco (onset), l'altezza viene dai millisecondi successivi. Compensa la latenza misurata.
• Hammer-on, pull-off e legati hanno attacchi deboli: un cambio netto di altezza conta come nuova nota.
• Le note legate (tie) non richiedono un nuovo attacco. Dead note, armonici e note fantasma si saltano senza penalità nell'Alpha 1.
6. Punteggio
• Ogni nota attesa è "presa" se c'è un attacco nella finestra di tempo e l'altezza è la stessa nota, arrotondata al semitono. Così una corda un po' scordata non conta come errore. Ogni attacco vale per una sola nota attesa. Nei passaggi veloci le finestre di note vicine si sovrappongono, quindi l'abbinamento tra attacchi e note va calcolato sull'intera frase in modo ottimale (ad esempio con programmazione dinamica), non nota per nota.
• Tre livelli di difficoltà per la finestra di tempo: facile ±150 ms, normale ±100 ms, difficile ±60 ms.
• Dentro la finestra, la nota è "perfetta" nella parte centrale (circa il 40% della finestra) e "in anticipo" o "in ritardo" nel resto. Tutte e tre contano come prese.
• Una nota è "sbagliata" se l'attacco è nella finestra ma l'altezza è diversa, "mancata" se nella finestra non c'è nessun attacco. Le note suonate in più si contano a parte e non abbassano la percentuale, ma compaiono nel riepilogo.
• Per bending e slide conta raggiungere la nota di arrivo entro la durata della nota.
• Punteggio = note prese / note attese, in percentuale.
• A fine giro: percentuale, conteggio per tipo di esito, scarto medio di tempo in millisecondi e le battute con più errori.
7. Storico minimo
• Ogni tentativo si salva con data, frase, velocità e BPM effettivo, difficoltà, punteggio ed esito di ogni nota.
• Per ogni frase vedo l'elenco dei tentativi. I grafici arrivano in una versione successiva, ma i dati devono già bastare per disegnarli.
Fuori dall'Alpha 1: registrazione e riascolto dei tentativi, grafici dei progressi, voto rapido a orecchio, accordatore, avviso di corda scordata, punteggio di similarità, basi audio. Sono nella roadmap in fondo.
Test e definizione di fatto
Il cuore dell'app (rilevamento e punteggio) deve essere provato senza iPad e senza chitarra, con audio sintetico generato dai test.
Strategia di test:
• Test unitari per ogni modulo, scritti insieme al codice. Per i moduli di logica pura, copertura alta e test eseguibili su Windows e sul runner Linux della CI.
• Errori controllati con TabSynth: nei test genera l'audio di una frase inserendo errori a scelta, cioè note in anticipo o in ritardo di N ms, note sbagliate, saltate o in più, corde scordate di ±20 centesimi, due note sovrapposte e rumore di fondo.
• Test end-to-end della catena Timeline → TabSynth → PitchDSP → Scoring: per ogni errore inserito, il test verifica che il punteggio lo riconosca correttamente.
• File di tablatura di prova creati da te: per il formato .gp scrivi a mano l'XML, per il .gp5 crea un piccolo scrittore usato solo nei test. Niente file scaricati di cui non è chiara la licenza.
• Modalità diagnostica nascosta nell'app: salva in un file il segnale pulito in ingresso, insieme ai tempi del metronomo. Così posso mandarti registrazioni vere da trasformare in nuovi test.
• Test di interfaccia su simulatore in CI per i flussi principali: importazione, scelta della frase, avvio e fine di un esercizio con audio simulato.
L'Alpha 1 è fatta quando:
[ ] Tutti i test sono verdi in CI, su ogni modulo e sull'app.
[ ] Con audio sintetico pulito il punteggio classifica bene almeno il 98% delle note, e una scordatura di ±20 centesimi non genera note sbagliate.
[ ] La build arriva su TestFlight da sola dal workflow. Se l'account sviluppatore non è ancora pronto, basta che la build firmabile compili in CI, e TestFlight resta un'azione aperta in docs/STATUS.md.
[ ] Sul mio iPad, con iRig e ToneX, la latenza misurata resta sotto i 20 ms.
[ ] Supero la checklist di prova manuale che mi prepari in docs/ALPHA1_CHECKLIST.md: importo un mio file, suono una frase bene e una male, e il punteggio corrisponde a quello che sento.
[ ] Un sottoagente indipendente, che non ha scritto il codice, ha rivisto architettura, thread audio e test, e i problemi trovati sono risolti.
[ ] Ogni modulo ha il suo README, e CLAUDE.md e docs/DECISIONS.md sono aggiornati.
Ordine di lavoro, checkpoint e roadmap
Lavora nell'ordine qui sotto, un modulo alla volta, con i test verdi prima di passare al successivo. Non serve fermarti tra un passo e l'altro: fermati solo quando ti serve un'azione mia (ad esempio una chiave nei secret di GitHub o una prova sull'iPad) e intanto porta avanti ciò che non dipende da me.
Alla fine di ogni passo, prima di passare al successivo:
1.  Test verdi su GitHub Actions, e in locale se Swift su Windows funziona.
2.  Revisione del sottoagente reviewer, definito in .claude/agents/reviewer.md e senza permessi di modifica. Controlla che il passo rispetti le specifiche di questo documento, che il modulo resti isolato dagli altri e che i test verifichino davvero il comportamento. Restituisce un elenco di problemi con la gravità; correggi quelli importanti e annota gli altri.
3.  Aggiornamento di docs/STATUS.md e commit.
Verso l'Alpha 1:
1.  Scheletro del repository, CLAUDE.md, XcodeGen, workflow di CI (Linux per i moduli puri, macOS per l'app) che compila un'app vuota e lancia i test. Installazione di Swift su Windows e di GitHub CLI, se mancano.
2.  TabModel e TabImport, prima .gp poi .gp5.
3.  Timeline.
4.  TabSynth, poi PitchDSP.
5.  Scoring, con i test end-to-end su audio sintetico.
6.  PracticeCore.
7.  AudioEngine: sessione audio, hosting di ToneX, metronomo e suono guida, calibrazione della latenza, modalità diagnostica.
8.  Persistence.
9.  TabUI e App.
10.  Workflow TestFlight, docs/SETUP_TESTFLIGHT.md e checklist di prova manuale.
Checkpoint Alpha 1. Quando tutti i criteri della sezione precedente sono soddisfatti, crea il tag v0.1.0-alpha1, aggiorna il README principale e scrivimi un riassunto breve: cosa funziona, cosa non funziona ancora, cosa devo provare sull'iPad. Da qui in poi main deve restare sempre stabile.
Dopo il checkpoint, se hai ancora margine, prosegui con la roadmap: una versione per branch, ciascuna con i suoi test. Non unire niente a main finché non ho provato l'Alpha 1 sull'iPad e ti ho dato l'ok, perché se il punteggio non mi convince le versioni successive potrebbero cambiare.
1.  Alpha 2 – Registrazione e progressi. Registrazione di ogni tentativo (segnale pulito e processato) con riascolto. Grafici del punteggio nel tempo per ogni frase, separati per BPM. Dopo ogni prova un voto rapido a orecchio con un tocco (pulita, qualche sbavatura, da buttare), da confrontare col punteggio automatico per capire se è affidabile. Aumento automatico della velocità, opzionale, quando supero una soglia per qualche giro di fila. Esportazione dei dati in CSV.
2.  Alpha 3 – Accordatore e avviso di scordatura. Accordatore classico e avviso in tempo reale durante l'esercizio: usa solo le note ferme (niente bending e vibrato), fa la media su più note e sfrutta la tablatura per sapere quale corda è calante o crescente.
3.  Alpha 4 – Punteggio di similarità. Confronto della mia prova con un'esecuzione di riferimento, generata da TabSynth o registrata da me, allineata nel tempo. Mostra l'andamento della similarità lungo la frase, così vedo dove scende e riascolto proprio quel punto.
4.  Alpha 5 – Basi. Importazione di una base audio su una traccia separata, con volume e velocità proprie.
Diario dei progressi. docs/STATUS.md è l'unica fonte su dove siamo arrivati. Contiene l'elenco dei passi con lo stato di ciascuno, l'ultimo passo completato, il prossimo passo preciso, i problemi aperti emersi dalle revisioni e le cose che servono da me. Aggiornalo alla fine di ogni passo, non solo quando finisci il margine.
All'inizio di ogni sessione leggi CLAUDE.md e docs/STATUS.md e riparti dal prossimo passo indicato, senza rifare il lavoro già fatto. Se il margine finisce a metà di un passo, lascia il codice compilabile, fai commit e scrivi in docs/STATUS.md il punto esatto in cui ti sei fermato.