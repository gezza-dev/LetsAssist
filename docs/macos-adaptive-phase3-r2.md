# LetsAssist 0.6.0 — prova Fase 3-r2

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Universal ARM64/x86_64, macOS 12.3 o successivo. Chiudere le altre copie e
usare questo pacchetto su entrambi i Mac.

## Riscontro della Fase 3-r1

L'utente valida i cursori resize del MacBook assistito, ma non osserva alcun
miglioramento del desktop iniziale. Nei due log del 6 ottobre la richiesta di
raffinamento viene eseguita. Dopo il primo input aggiuntivo VideoToolbox segnala
un callback con frame scartato, nessun errore e nessun lavoro pendente. Il guard
attende comunque un pacchetto con il timestamp dell'input scartato: i due input
restanti scadono senza essere inviati.

## Correzione del completamento

La capability opzionale `IVideoEncoderInputCompletion` separa il completamento
dell'input dalla produzione di un pacchetto. Su Darwin le statistiche native
sono lette esclusivamente dall'owner del codec, dopo il servizio dell'output.
Il worker latest-frame pubblica lo snapshot; i controller condivisi lo usano
per la disponibilità al raffinamento e per riconoscere il desktop fermo.

Uno scarto concluso consente il successivo input del treno, ma non incrementa
le immagini prodotte o decodificate. La comunicazione di idle al ricevente
indica l'ultimo output reale: non gli chiede di attendere l'immagine scartata.
Una codifica ancora pendente e la coda di output non drenata continuano a
bloccare il raffinamento. I backend privi della capability mantengono il guard
precedente. Reset e sostituzione del codec invalidano lo snapshot del worker.

Il treno resta unico, massimo tre input con distanziamento minimo di 250 ms e
scadenza di cinque secondi. I contatori `refresh frames` preesistenti contano
input accettati dal pipeline, non garantiscono un'immagine decodificata per
ogni input. La diagnostica distingue timestamp submitted/completed/packet.

## Qualità: limite ancora da risolvere

La fixture autenticata ora usa 2304×1440 pixel sintetici, non il precedente
campione 320×240. Completa il treno senza movimento né crescita del bitrate.
L'errore medio assoluto sul grigio, prima/dopo, è 1.6985/1.6463 su ARM e
1.6985/1.1752 tramite Rosetta. Questi numeri non certificano la qualità
percettiva sul MacBook fisico; confermano che completare il treno a 2 Mbps
può offrire soltanto un miglioramento limitato.

Il benchmark nativo del primo fotogramma, 2304×1440 a 60 FPS nominali,
mostra quanto segue a 2/6/8 Mbps:

| Codec | Errore luma medio a 2 / 6 / 8 Mbps | Byte prima immagine a 2 / 6 / 8 Mbps |
| --- | --- | --- |
| H.264 | 1.3758 / 0.4739 / 0.4307 | 14046 / 19607 / 20744 |
| HEVC | 1.1514 / 0.4181 / 0.3024 | 21870 / 30825 / 33965 |

Abbassare i soli FPS nominali da 60 a 10 o 1 non cambia il primo output nel
campione. Il test non legge né salva il desktop dell'utente e gira sul Mac
mini: non sostituisce la prova dell'encoder Intel del MacBook.

## Nuovo target iniziale approvato

Su richiesta dell'utente il target iniziale di sessione passa a **6 Mbps**,
uguale per LAN e Internet. La policy e il relativo valore sono condivisi con
Windows. Il target viene limitato dal profilo: Quality parte a 6 Mbps con
massimo 8 Mbps, Balanced al massimo 5 Mbps, Data saver al massimo 2 Mbps.
Non viene alzato il minimo: Quality può ancora scendere fino a 2 Mbps con le
regole di pressione e convergenza già presenti. L'esplorazione successiva,
il rollback dei probe, i limiti FPS, la backpressure e la coda latest-frame
restano attivi. Non è un bitrate fisso né una stima di capacità della rete.

La fixture autenticata verifica la conferma nativa del target 6 Mbps già sulla
prima immagine statica Retina, prima del treno di raffinamento. I test comuni
verificano i massimi dei profili e il ritorno al minimo su un collegamento
congestionato. I cursori e tutte le tredici librerie sono conservati dal
pacchetto 3-r1, senza ricompilazione o sostituzione nel pacchetto di prova.
Nessuna GUI, stringa utente, protocollo o impostazione persistente modificata.

## Prova sui Mac fisici

1. MacBook assistito, Mac mini assistente: collegarsi e osservare il desktop
   iniziale senza clic né trascinamenti per 8–10 secondi. Ripetere con H.264
   e HEVC, usando una nuova sessione per confrontare il primo fotogramma.
2. Trascinare una finestra subito dopo l'apertura, fermarsi per 15 secondi e
   riprendere. Verificare qualità, recupero e fluidità; ripetere a schermo intero.
3. Invertire i ruoli e ripetere le prove. Verificare che i cursori resize
   validati restino corretti.
4. Eseguire cinque disconnessioni/riconnessioni e conservare i log di entrambi
   i peer da `~/Library/Application Support/LetsAssist/Logs`. Controllare
   l'initial target 6000000 e i contatori submitted/completed/packet.

Il confronto sintetico non sostituisce la validazione visiva sul MacBook
fisico. La compilazione e la regressione Windows restano da eseguire.
Versione 0.6.0 invariata. Fase 4 non inclusa. Nessun commit, push o promozione
della versione ufficiale; i pacchetti delle fasi precedenti sono conservati.
