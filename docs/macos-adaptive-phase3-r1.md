# LetsAssist 0.6.0 — prova Fase 3-r1

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Universal ARM64/x86_64 per macOS 12.3 o successivo. Usare questa copia su
entrambi i Mac, chiudendo le altre copie. Fase 3 e Fase 2-r1 conservate.

## Primo desktop statico

I log della Fase 3 mostrano il target iniziale di 2 Mbps immutato durante
la lunga pausa iniziale, senza raffinamento. La crescita richiedeva movimento
e il recupero statico della Fase 3 richiedeva attività precedente.

Ora il primo desktop fermo può ricevere un unico treno di massimo tre immagini
di raffinamento, usando il meccanismo già esistente, senza richiedere un
trascinamento. La richiesta parte dopo due report sani e distinti del
ricevente, con encoder libero, prima immagine completata e coda vuota,
generalmente nei primi secondi. Il treno scade entro cinque secondi e la
possibilità iniziale scade entro dieci secondi dal primo fotogramma osservato.
Durante movimento o pressione non vengono inserite immagini duplicate.

La disponibilità dell'encoder accetta anche il timestamp del duplicato
iniziale avanzato di 1 ms. L'uguaglianza esatta precedente poteva bloccare il
raffinamento dopo la prima immagine sul percorso Intel. Un pacchetto più
vecchio del nuovo input continua a bloccarlo: una codifica ancora pendente
non viene considerata completata.

Il target iniziale e l'esplorazione del bitrate restano invariati: il desktop
fermo non dimostra capacità di rete. Il raffinamento iniziale non pretende
quindi di eliminare ogni riduzione di qualità durante il primo trascinamento
al bitrate ancora basso. Non crea una crescita continua del target né
riarma il recupero statico dopo movimento. Il recupero della Fase 3 resta.

Riga nuova: `Initial video quality refinement`. `refresh frames` conta le
immagini effettivamente prodotte. Una richiesta non prova da sola un
miglioramento visivo: questo va verificato sul desktop reale del MacBook.

## Cursori del MacBook assistito

Il confronto avviene ora sulla parte opaca del simbolo, prima della
normalizzazione. Non comprende l'ombra semitrasparente del cursore, e non
ridimensiona prima l'intera immagine comprensiva del padding. I riferimenti
legacy includono le rasterizzazioni 1x/2x. È mantenuta la soglia stretta di
riconoscimento, senza dedurre la forma dalla posizione della finestra.

I test locali coprono simboli orizzontali, verticali e diagonali rasterizzati
con ombra e padding. Il comportamento sul MacBook Monterey deve essere
verificato nuovamente. Le righe `Native cursor sample` permettono di capire
se il sistema restituisce il cursore e se la forma viene riconosciuta.
Per forme sconosciute la diagnostica contiene soltanto la sagoma del
cursore, mai immagini del desktop o coordinate del puntatore. È limitata
a sedici sagome per avvio. Il protocollo e la mappatura del viewer restano
quelli già validati.

## Prova

1. MacBook assistito: collegarsi e lasciare fermo il desktop per 8–10 secondi,
   senza clic o trascinamenti. Verificare il recupero della qualità iniziale
   con H.264 e H.265. Ripetere la stessa prova col Mac mini assistito.
2. Trascinare subito dopo una nuova connessione, poi fermarsi per 15 secondi
   e riprendere. Confrontare con Fase 3, annotando il codec e gli orari.
3. MacBook assistito e Mac mini assistente: provare i quattro bordi e i quattro
   angoli di Finder/TextEdit, quindi il ritorno alla freccia. Ripetere con
   ruoli invertiti, in finestra e schermo intero, controllando la barra a
   scomparsa e l'assenza di doppio cursore.
4. Disconnettere e riconnettere cinque volte. Conservare i log dei due peer
   da `~/Library/Application Support/LetsAssist/Logs`.

Versione 0.6.0 invariata. Fase 4 non inclusa; Windows ancora da compilare.
Le prove Intel tramite Rosetta non sostituiscono il MacBook fisico.
