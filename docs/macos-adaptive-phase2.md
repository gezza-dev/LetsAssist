# LetsAssist 0.6.0 — prova Fase 2

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Pacchetto Universal ARM64 e x86_64, macOS 12.3 o successivo.
Copia di prova separata, con versione e identità di firma invariate.
Chiudere le altre copie di LetsAssist prima di aprirla.

## Modifiche

La gestione è nel codice condiviso con Windows. Le sostituzioni nella coda
ultimo fotogramma e gli scarti nativi dell'encoder influenzano il ritmo di
cattura, senza bloccare da soli la crescita del bitrate. Anche il rapporto
codificati/catturati inferiore all'85% diventa un segnale di ritmo.

Il ritmo locale usa il costo medio delle chiamate completate dell'encoder,
con circa il 15% di margine. Ad esempio, 23 ms portano a un intervallo di
27 ms, circa 37 FPS: è un limite del ritmo, non una promessa degli FPS reali.
Con 80 ms il limite è circa 92 ms. Quando arriva lavoro nuovo più veloce,
il ritmo recupera gradualmente verso il massimo del profilo selezionato.
Una nuova sessione o generazione dell'encoder non eredita il costo precedente.

Restano attive le protezioni per CPU elevata, chiamate bloccate, costo di
codifica persistente, rete congestionata e ricevente in difficoltà. Il limite
"receiver-starved" riguarda soltanto il ricevente. Il bitrate cresce solo
con osservazioni valide, feedback recente e trasporto sano; i passi e i limiti
dell'esplorazione progressiva restano quelli precedenti.

Le librerie native, il percorso Metal/Surface/Callback/Notify e la correzione
HEVC della Fase 1 sono conservati. Il recupero statico più rapido della
Fase 3 e i limiti di payload HEVC della Fase 4 non sono inclusi.

## Prova

Usare questa copia su entrambi i Mac, mantenendo risoluzione, Video quality e
zoom del confronto precedente. Provare entrambi i ruoli e i due codec,
prima in finestra e poi a tutto schermo.

1. Subito dopo la connessione trascinare continuamente una finestra per
   20 secondi, fermarsi per 15 secondi e riprendere per 20 secondi.
2. Verificare fluidità, risposta ai clic e qualità dei testi e dello sfondo.
   Confrontare in particolare H.264 sul MacBook assistito.
3. Disconnettere e riconnettere cinque volte senza chiudere le app.
4. Conservare i log application e session di entrambi i peer, compresi gli
   eventuali file esportati con suffisso `-assisted.log`.

I log sono in `~/Library/Application Support/LetsAssist/Logs`.
Le righe decisive sono `Video local encoder pacing`, `Video sender pressure`,
`Video flow 1s`, `Progressive video startup` e `Video bitrate adapted`.
Servono a distinguere costo medio, ritmo locale, sostituzioni, scarti nativi,
pressione reale e payload trasmesso rispetto al target.

Con movimento continuo e osservazioni sane, l'esplorazione parte da 2 Mbps
e prova 3 → 4,5 → 6,75 → 8 Mbps. Non è un aumento garantito: CPU, costo
persistente, feedback insufficiente o rete possono impedirlo correttamente.
Il confronto fra codec deve usare il payload misurato, oltre al target.

La compilazione e regressione Windows del codice condiviso restano da
eseguire su Windows. I test locali Intel tramite Rosetta non sostituiscono
la verifica dell'encoder HEVC sul MacBook fisico.
