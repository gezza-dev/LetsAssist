# LetsAssist 0.6.0 — prova Fase 2-r1

Documento storico del relativo test. Per la build ufficiale validata
vedere [le note 0.6.0](release-0.6.0.md): la revisione conclusiva è la Fase 4-r1.
Le indicazioni di lavoro locale riportate sotto si riferiscono alla data
di preparazione del test, precedente alla promozione.

Pacchetto Universal ARM64 e x86_64, macOS 12.3 o successivo.
Copia di prova separata, con versione e identità di firma invariate.
Chiudere le altre copie di LetsAssist prima di aprirla.

## Correzioni rispetto alla Fase 2

L'esplorazione iniziale del bitrate resta disponibile per i primi 30 secondi
originali della sessione, anche dopo un movimento occasionale seguito da una
breve pausa. La pausa azzera la conferma di crescita, ma non termina
prematuramente l'esplorazione e non ne sposta la scadenza. La crescita richiede
ancora video in movimento, invii completati, feedback recente e trasporto sano.
Congestione persistente o un tentativo respinto interrompono l'esplorazione.

Il conteggio per FPS e crescita iniziale usa i fotogrammi realmente emessi
dalla pipeline, escludendo configurazioni codec, pacchetti vuoti e fine flusso.
Le chiamate di codifica completate restano una misura distinta: una chiamata
rapida che scarta un fotogramma non dimostra maggiore capacità dell'encoder.
Quando si verificano scarti nativi durante il movimento, il ritmo di cattura
si adegua al rapporto tra chiamate completate e immagini prodotte, con margine.
Il limite appreso non viene rimosso dai soli refresh statici; il recupero
procede con piccoli tentativi durante nuovo movimento senza scarti.

Queste correzioni sono nel codice condiviso. Rete e ricevente mantengono
protezioni separate. Restano invariati Metal, Surface, Callback, Notify, le
librerie native e la correzione HEVC della Fase 1. Nessuna modifica alla GUI.

Il recupero rapido della qualità a desktop fermo della Fase 3 e i limiti
DataRateLimits HEVC della Fase 4 **non sono inclusi**. Questa prova serve a
verificare crescita iniziale e ritmo sostenibile, non a certificare la
risoluzione di tutti i problemi di qualità statica.

## Prova su entrambi i Mac

Usare questa copia su entrambi i peer. Conservare risoluzione, profilo Video
quality e zoom delle prove precedenti. Provare entrambi i ruoli e i codec
H.264/H.265, prima in finestra e poi a tutto schermo.

1. Per riprodurre il caso del MacBook assistito, connettersi, eseguire un breve
   clic o movimento, attendere 8–10 secondi e poi trascinare continuamente una
   finestra per 20 secondi. La breve attività iniziale non deve impedire
   l'esplorazione quando inizia il trascinamento.
2. Fermarsi per 15 secondi, quindi riprendere per altri 20 secondi. Osservare
   fluidità, risposta ai clic e qualità di testi e sfondo, soprattutto H.264
   con il MacBook assistito. Annotare se la qualità resta ridotta dopo lo stop.
3. In una seconda connessione iniziare il trascinamento subito, per confrontare
   l'esplorazione con e senza la pausa iniziale.
4. Eseguire cinque disconnessioni/riconnessioni senza chiudere le app.
5. Conservare i log application e session di entrambi i peer, inclusi gli
   eventuali file esportati con suffisso `-assisted.log`, e indicare ruolo,
   codec e orario dei trascinamenti.

Con il profilo Quality l'esplorazione parte da 2 Mbps e, se le osservazioni
sono sane, prova 3 → 4,5 → 6,75 → 8 Mbps. Non è un aumento garantito né una
misura del payload effettivo. Dopo 30 secondi rimane il controller ordinario;
una pausa o riconfigurazione non riavvia l'esplorazione della stessa sessione.

I log sono in `~/Library/Application Support/LetsAssist/Logs`. Le righe
`Video output capacity` distinguono immagini prodotte e chiamate completate.
Confrontare anche `Video local encoder pacing`, `Video flow 1s`,
`Progressive video startup`, `Video sender pressure` e `Video bitrate adapted`.

La compilazione e regressione Windows di questo codice condiviso restano da
eseguire su Windows. I test Intel locali tramite Rosetta non sostituiscono la
verifica dell'encoder HEVC sul MacBook fisico.
