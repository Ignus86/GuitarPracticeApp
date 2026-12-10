# Guitar Practice

App per iPad (e iPhone) per esercitarsi alla chitarra elettrica sulle proprie tablature Guitar Pro:
la tablatura scorre a tempo, in cuffia si sente la chitarra con ToneX (ospitato come plugin AUv3), l'app ascolta
il segnale pulito (prima di ToneX) e dà un punteggio nota per nota.

## Cosa fa (Alpha 1)

- Importa `.gp` (Guitar Pro 7/8) e `.gp5` dall'app File o dal "Condividi" di Safari; mostra titolo, accordatura e tempo.
- Libreria, scelta della traccia, frasi salvate per intervallo di battute.
- Esercizio: tablatura che scorre sotto la linea "adesso", conteggio, metronomo, velocità 40–120% con BPM,
  suono guida e "Ascolta" (chitarra sintetica), loop con punteggio per giro.
- Note verdi (a tempo), gialle (in anticipo/ritardo), rosse (sbagliate/mancate); riepilogo con percentuale,
  scarto medio e battute con più errori; storico dei tentativi.
- Base MP3 (o M4A/WAV) per brano, allineata a mano alla tablatura (inizio della battuta 1 e tempo), che segue
  frase, velocità (senza cambiare intonazione) e loop.
- ToneX: scelta del plugin, sua interfaccia per il preset, stato ricordato; quattro volumi (chitarra, metronomo, guida, base); indicatore di livello;
  calibrazione della latenza; pausa e ripresa su chiamate e iRig scollegato.
- Modalità diagnostica nascosta che esporta il segnale pulito per creare nuovi test.

## Documenti

- Specifiche: [docs/PROMPT.md](docs/PROMPT.md)
- Stato e prossimi passi: [docs/STATUS.md](docs/STATUS.md)
- Decisioni tecniche: [docs/DECISIONS.md](docs/DECISIONS.md)
- Installare gratis sull'iPad (Sideloadly): [docs/SETUP_SIDELOAD.md](docs/SETUP_SIDELOAD.md)
- Pubblicare su TestFlight: [docs/SETUP_TESTFLIGHT.md](docs/SETUP_TESTFLIGHT.md)
- Prova manuale sull'iPad: [docs/ALPHA1_CHECKLIST.md](docs/ALPHA1_CHECKLIST.md)
- Contesto per lo sviluppo: [CLAUDE.md](CLAUDE.md)

## Struttura

Un pacchetto Swift per modulo in `Packages/`, ognuno con il suo README e i suoi test:

| Modulo | Ruolo |
|---|---|
| TabModel | modello della tablatura |
| TabImport | lettura di `.gp` e `.gp5` |
| Timeline | note attese con tempi assoluti (ripetizioni, finali, swing, velocità) |
| TabSynth | chitarra sintetica (guida, "Ascolta", audio per i test) |
| PitchDSP | rilevamento di attacchi e altezze |
| Scoring | punteggio nota per nota (abbinamento ottimo con programmazione dinamica) |
| PracticeCore | sessione di esercizio, configurazione, salvataggio (protocollo) |
| AudioCore | buffer senza lock, mixer, metronomo, motore di esercizio, calibrazione, dispositivo finto |
| AudioEngine | AVAudioEngine, hosting di ToneX, lettura e time-stretch della base (solo iOS) |
| Persistence | libreria e storico su file JSON con versioni e migrazioni |
| TabUI | disegno della tablatura che scorre |

L'app (`App/`) assembla i moduli. I moduli puri si compilano e si testano anche su Linux e Windows.

## Build

Il progetto Xcode è generato con [XcodeGen](https://github.com/yonaskolb/XcodeGen) da `project.yml` e non è nel
repository. Tutto ciò che richiede macOS gira su GitHub Actions: `ci.yml` (moduli su Linux e Windows, app su
simulatore iPad e iPhone, build per dispositivo), `ipa.yml` (`.ipa` senza firma da installare gratis) e
`testflight.yml` (firma e caricamento su TestFlight).

```sh
cd Packages/Scoring && swift test        # un modulo puro, su qualunque sistema
xcodegen generate && scripts/ci/ios-test.sh   # app, solo su macOS
```
