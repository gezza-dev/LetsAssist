# LetsAssist 0.6.0 — Fase 4

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Pacchetto Universal per macOS 12.3 o successivo, ARM64 e x86_64.
La Fase 3-r2 validata rimane il riferimento per il percorso video.

## Verifica HEVC

Analizzati i log della prova del 6 ottobre, dalle 12:30 UTC, sui due Mac
fisici. Il payload HEVC registrato su finestre di circa cinque secondi
raggiunge 7,565 Mbps sul MacBook Intel e 5,378 Mbps sul Mac mini, con target
nativo confermato di 8 Mbps. Le finestre di trasporto di circa un secondo
raggiungono rispettivamente 8,33 e 9,26 Mbps: includono il framing, e non
sono misure del solo payload del codec. Nessuno dei campioni validi supera
il 150% del target. Esclusi gli intervalli che attraversano un cambio di
codec o del target; i contatori sono rapportati alla durata effettiva.

Questi dati non giustificano l'aggiunta di DataRateLimits, che nelle prove
precedenti poteva penalizzare HEVC sul MacBook. Non dimostrano l'assenza
di burst più brevi del periodo di campionamento. Tutte le tredici librerie
native, la policy FPS/bitrate, il target iniziale di 6 Mbps e il raffinamento
iniziale restano quelli della 3-r2. Il confronto è riproducibile con
`scripts/analyze-macos-video-rate.py` sui log di sessione dell'assistito.

## Cursore Remote ID

L'adattatore Cocoa assegna alla lista nativa una propria area di tracking
per il cursore, attiva anche quando il popup non è la finestra chiave.
Entrando nella tendina viene impostata la freccia, senza alterare il cursore
dell'editor. Alla chiusura l'area viene rimossa; segue automaticamente la
parte visibile della lista durante scorrimento e ridimensionamento.
Dimensioni, centraggio, margini, selezione nativa e risorse LFM invariati.

## Prova da eseguire

1. Sul MacBook, passare sopra l'editor Remote ID e aprire la tendina dalla
   freccetta. Entrare nella lista da più direzioni: il cursore deve essere
   una freccia. Ripetere aprendo e chiudendo più volte, selezionando un ID,
   scorrendo una lista lunga e tornando a digitare nel campo.
2. Ripetere con tema chiaro e scuro, e sul Mac mini.
3. Verificare una sessione per ciascun codec nei due sensi: 20 secondi di
   trascinamento, 15 secondi di pausa, altri 20 secondi di trascinamento,
   anche a tutto schermo. Conservare i log di entrambi i peer.

I test locali del cursore verificano apertura/chiusura native, larghezza,
inset, scorrimento e callback a 96, 192 e 288 DPI su ARM64 e x86_64 tramite
Rosetta. La fixture completa verifica anche editor, temi, controlli originali,
password e minimizzazione. Il controllo separato delle coordinate del margine
superiore del popup non passa nel processo Rosetta e nella simulazione ARM
a 288 DPI anche con l'adattatore precedente alla Fase 4: questa verifica
rimane da approfondire. L'assert originale resta nel test `--dropdown`;
`--dropdown-cursor` isola i controlli del nuovo tracking. Il layout di
produzione non è stato modificato per aggirare l'assert. Il comportamento degli eventi
AppKit su Monterey va confermato sul MacBook fisico. La compilazione Windows
delle modifiche condivise delle fasi precedenti resta da eseguire.

Versione 0.6.0 invariata. Nessun commit, push o promozione della build ufficiale.
