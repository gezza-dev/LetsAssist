# LetsAssist 0.6.0 — prova Fase 1

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Pacchetto Universal per ARM64 e x86_64, macOS 12.3 o successivo.
È una copia di prova separata: la versione e l'identità di firma della Fase 0
restano invariate. Chiudere le altre copie di LetsAssist prima di aprire questa.

## Modifiche

- HEVC su Apple Silicon: richiesta della selezione VideoToolbox a bassa latenza
  alla creazione dell'encoder. Se rifiutata, ripiego sul precedente encoder.
  L'accettazione della selezione è registrata; il suo effetto va misurato.
- HEVC su entrambi i Mac: dopo almeno 68 ms senza un nuovo invio accettato,
  il worker completa l'output nativo ancora in attesa fino all'ultimo PTS.
  Il controllo avviene sul thread proprietario dell'encoder. Non invia EOS
  né chiude la sessione: la cattura può riprendere sullo stesso encoder.
- Diagnostica: selezione richiesta/creata, completamenti durante le pause,
  callback completate, durata media/massima ed errori.

H.264, cattura Surface, visualizzazione Metal, bitrate, FPS e policy adattive
mantengono il comportamento della Fase 0. Il pacchetto non introduce le
correzioni delle successive Fasi 2–4.

## Prova sui due Mac

Usare questa copia su entrambi, mantenendo invariati risoluzione, Video quality
e zoom rispetto alla Fase 0. Non disattivare manualmente l'adattamento.

1. MacBook assistito, Mac mini assistente: prima H.264, poi HEVC. Trascinare
   continuamente una finestra per 20 secondi, fermarsi per 15 secondi e riprendere
   per 20 secondi. L'ultima posizione deve apparire senza un clic aggiuntivo.
2. In HEVC aprire o chiudere una singola finestra e lasciare mouse e tastiera
   fermi. Ripetere con aggiornamenti sparsi. Segnalare eventuali immagini ferme
   fino al successivo movimento: l'obiettivo è consegnare l'ultimo aggiornamento
   entro circa 200 ms, da verificare anche nei log del MacBook fisico.
3. Disconnettere e riconnettere cinque volte senza chiudere le app. Ripetere
   con i ruoli invertiti, controllando anche la fluidità HEVC su Apple Silicon.

I log sono nella cartella `~/Library/Application Support/LetsAssist/Logs` di
ciascun Mac. Conservare i log application e session di entrambi i peer.
I log dell'assistente possono contenere anche l'esportazione `-assisted.log`.
Per il confronto sono utili soprattutto le righe:

- `VideoToolbox live output:`
- `HEVC idle output completed:`
- `VideoToolbox counters cumulative:` e `VideoToolbox timing cumulative:`
- `Capture-to-output trace` e le righe di trasporto/video già presenti.

Zero completamenti durante le pause è normale se VideoToolbox ha già consegnato
tutto l'output. Il contatore `pending` comprende anche output completato non
ancora estratto: non misura da solo l'occupazione del pool di cattura.

La compilazione Intel su Apple Silicon non sostituisce la verifica dell'encoder
HEVC sul MacBook. La validazione su Windows resta da eseguire per le precedenti
modifiche comuni; questa Fase 1 modifica il backend macOS.
