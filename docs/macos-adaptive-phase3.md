# LetsAssist 0.6.0 — prova Fase 3

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Pacchetto Universal ARM64 e x86_64 per macOS 12.3 o successivo.
Usare questa copia su entrambi i Mac, chiudendo le altre copie dell'app.
La Fase 2-r1 validata e i suoi pacchetti sono conservati.

## Recupero statico condiviso

Dopo movimento reale, due osservazioni sane a desktop fermo (~10 secondi,
con il polling a 5 secondi) consentono un singolo passo di recupero del bitrate.
Non sono richiesti altri sei campioni né il cooldown di 20 secondi della
crescita in movimento. Il passo resta quello del profilo: 0,8 Mbps in Quality,
sempre entro il limite del profilo. I sei campioni e il cooldown restano per
la crescita in movimento; le protezioni di riduzione restano attive.

Ogni pausa offre una sola opportunità. Il recupero richiede rete/ricevente/CPU
sani, feedback recente e nessun backlog o scarto nella finestra. Le immagini
di refresh non riarmano la pausa. Dopo un aumento sono richiesti al massimo
3 fotogrammi di raffinamento entro 5 secondi, senza svuotare le code o
ricreare il decoder. Se un aumento statico precedente è stato respinto da
pressione reale, resta il raffinamento allo stesso bitrate entro il limite
appreso, senza ripetere l'aumento già respinto.

Su LAN già al limite di qualità non viene aumentato ulteriormente il target.
L'assenza di un refresh in questo caso non indica un errore. Il controller
statico va distinto dalla crescita iniziale dei primi 30 secondi.
Il limite DataRateLimits HEVC della Fase 4 non è incluso.

## Cursori di ridimensionamento macOS

Il campionamento distingue i cursori dei bordi/angoli delle finestre da quelli
dei divisori di righe e colonne. Usa le API pubbliche NSCursor su macOS 15+
e riferimenti di sistema opzionali per le versioni precedenti, senza copiare
icone Apple nel pacchetto. Forme non riconosciute mantengono il fallback
alla freccia. Le risorse legacy devono essere verificate sul MacBook Monterey.

L'overlay e il puntatore locale usano la stessa mappatura LCL condivisa,
incluse le diagonali. Il protocollo dei cursori e la GUI restano invariati.

## Prove

1. In entrambi i ruoli e con H.264/H.265, mantenere risoluzione, profilo e zoom
   della Fase 2-r1. Trascinare una finestra per 20 secondi, fermarsi per 15
   secondi e riprendere per 20 secondi. Confrontare qualità, fluidità e clic,
   in finestra e a tutto schermo, soprattutto con MacBook assistito e H.264.
2. Dopo i primi 30 secondi, quando il target risulta inferiore al limite del
   profilo, interrompere il movimento per 15 secondi. Verificare il recupero
   statico entro circa 10–15 secondi e la ripresa senza una riduzione dovuta
   al solo movimento. Se il target resta già a 8 Mbps, questa prova non
   dimostra il recupero da un bitrate ridotto: annotarlo senza forzare giudizi.
3. Avvicinare il puntatore ai quattro bordi e ai quattro angoli di Finder o
   TextEdit. Verificare i simboli orizzontali, verticali e diagonali, il
   ridimensionamento effettivo e il ritorno alla freccia fuori dai bordi.
   Controllare entrambi i ruoli, finestra/schermo intero, barra a scomparsa e
   assenza di doppio puntatore. Provare anche I-beam e mano come regressione.
4. Disconnettere e riconnettere cinque volte senza chiudere l'app.
5. Conservare log application e session di entrambi i peer, annotando ruoli,
   codec e orari dei trascinamenti e delle pause.

Log: `~/Library/Application Support/LetsAssist/Logs`.
Righe utili: `Video static refinement`, `Static video quality recovery`,
`Video motion quality memory`, `Video bitrate adapted`, `Video output capacity`.
Il raffinamento è una richiesta limitata: i contatori `refresh frames` mostrano
quante immagini sono effettivamente uscite, non solo la richiesta.

Restano da verificare compilazione/regressione Windows del codice condiviso
e comportamento dei cursori sul MacBook fisico. Le prove Intel tramite
Rosetta su questo Mac mini non sostituiscono il test su Monterey.
