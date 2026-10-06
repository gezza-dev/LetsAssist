# Video adattivo — Fase 0 diagnostica

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Versione 0.6.0, candidata locale. Nessuna modifica alla policy di bitrate/FPS
o alla scelta dell'encoder: restano attive la correzione del pool di cattura
e la diagnostica r2. Questa fase raccoglie dati, non applica ancora i fix
delle fasi successive.

## 1. Benchmark nativo sui due Mac

1. Copiare l'intera cartella del pacchetto sul MacBook Intel.
2. Chiudere tutte le copie di LetsAssist.
3. Aprire `Phase-0.command` e attendere la conclusione dei quattro casi.
4. Ripetere sul Mac mini, separatamente.

Serve Python 3, senza moduli aggiuntivi. Il benchmark non acquisisce lo schermo
e non modifica le impostazioni. Scrive testo e un file di contesto JSON in
`Results/<data-ora>`. Ogni caso ha un limite esterno di 45 secondi: in caso
di blocco viene terminato il processo del benchmark e si passa al caso
successivo. Non viene simulato un annullamento sicuro delle chiamate Apple
sincrone dall'interno del processo.

Esito 0 significa completamento senza scarti; scarti, errori, configurazioni
non supportate o timeout restano documentati anche quando l'esito è diverso
da zero. Conservare tutti i risultati. Una proprietà opzionale rifiutata è
indicata con il suo codice; una lettura hardware non disponibile viene
mostrata come sconosciuta, non come conferma dell'accelerazione. L'encoder
hardware è comunque richiesto alla creazione. Un errore HEVC sotto Rosetta
non dimostra un limite del MacBook Intel fisico.

## 2. Sessione reale con la copia diagnostica

Aprire la `LetsAssist.app` inclusa in questo pacchetto su entrambi i Mac,
chiudendo prima le altre copie.

Con MacBook assistito e Mac mini assistente:

1. Usare H.264, trascinare continuamente una finestra per 20 secondi, poi
   lasciare fermo il desktop per 30 secondi.
2. Passare a H.265/HEVC nella stessa sessione e ripetere movimento e pausa.
3. Disconnettere normalmente.

Mantenere invariati risoluzione e Video quality. I log applicazione/sessione
restano nel percorso consueto: `~/Library/Application Support/LetsAssist/Logs`.
Per l'analisi servono i risultati del benchmark e i log di entrambi i peer.

## Contenuto e limiti delle misure

L'encoder macOS registra contatori e tempi cumulativi ogni cinque secondi,
anche durante le pause e prima del reset. La scrittura dei log avviene sul
worker proprietario dell'encoder, non nel callback VideoToolbox. Non vengono
registrati immagini, credenziali o testo digitato.

`pending` conta gli input senza output estratto o ritirato, inclusi quelli
già completati nella coda FFmpeg: **non misura le superfici occupate nel pool
di ScreenCaptureKit**. La latenza del callback comprende anche la coda nativa,
non soltanto il lavoro hardware. Questi dati vanno confrontati con l'attività
di cattura, gli scarti nativi e i tempi dei pacchetti. Il nuovo simbolo dei
tempi è opzionale; ABI dei contatori e comportamento Windows sono invariati.

Il benchmark usa direttamente le API pubbliche VideoToolbox e immagini NV12
IOSurface sintetiche: 2304×1440, 2 Mbps, 60 FPS nominali, niente B frame,
RealTime, richiesta di priorità alla velocità e selezione a bassa latenza
soltanto per H.264, come nella candidata corrente. Registra l'esito di ogni
impostazione. Esclude FFmpeg, cattura, Metal, trasporto e controllo adattivo
per isolare invio e produzione dell'output nativo.

Il caso sequenziale completa ogni immagine prima dell'invio successivo.
Il caso asincrono non forza completamenti durante l'invio, mantiene al massimo
16 immagini in attesa e osserva l'output per due secondi dopo l'ultimo input.
Il completamento finale serve alla pulizia ed è misurato separatamente.
Ogni input ha un buffer distinto, immutabile durante l'uso dell'encoder.

L'input non è temporizzato: misura la capacità, non gli FPS del desktop reale.
La preparazione CPU viene misurata separatamente. Gli FPS durante l'invio
escludono il completamento finale; i percentili dei callback comprendono
anche i completamenti finali. La capacità nativa non equivale alla latenza
da un peer all'altro.

**L'app non forza CompleteFrames durante le sessioni in questa fase.**
Il pacchetto non deve contenere il piano privato, gli handoff, credenziali
o log delle prove precedenti.
