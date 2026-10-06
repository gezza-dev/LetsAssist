# LetsAssist 0.6.0 — Fase 4-r1

**Stato aggiornato, 6 ottobre 2026:** Fase 4-r1 validata dall’utente e
promossa a build ufficiale macOS 0.6.0. Il pacchetto validato è stato copiato
senza ricompilazione. Vedere [le note 0.6.0](release-0.6.0.md) per lo stato
attuale e le verifiche Windows ancora pendenti. Le istruzioni seguenti
descrivono la preparazione e la prova di questa revisione.

Pacchetto Universal per macOS 12.3 o successivo, ARM64 e x86_64.

Questa revisione corregge la tendina Remote ID della Fase 4. La precedente
correzione aspettava che la finestra fosse visibile, causando sul Mac mini
un restringimento dopo l'apertura. Il riconoscimento della lista dipendeva
inoltre dalla struttura della finestra Cocoa, che può cambiare fra versioni
macOS. La prova sul MacBook ha confermato che la Fase 4 non risolveva il difetto.

L'adattatore usa ora la cella ComboBox originale di Lazarus e il callback
pubblico della sua lista per applicare le dimensioni durante la preparazione
delle righe. La larghezza segue il pannello Remote ID nelle unità logiche
Cocoa, senza richiedere un particolare stile della finestra popup. La
ComboBox, l'editor, gli ID memorizzati e la selezione restano quelli originali.

Per il cursore, oltre all'area di tracking della lista, viene controllata
la posizione del mouse nel ciclo nativo della tendina. Il recupero della
freccia agisce soltanto dentro la lista visibile, mentre è aperta. Alla
chiusura vengono rimossi sia il timer sia l'area di tracking.

Il percorso video, la policy FPS/bitrate e le tredici librerie native per
architettura sono identici alla Fase 3-r2 validata. Nessun DataRateLimits
aggiunto, nessuna modifica ai form LFM o al codice Windows.

## Prova sui due Mac

1. Passare sopra il testo Remote ID, aprire la tendina e spostarsi dentro
   la lista: deve comparire la freccia, mantenendo la barra verticale
   nell'editor di testo.
2. Controllare la larghezza sin dal momento dell'apertura: deve coincidere
   con quella del campo, senza restringimento visibile successivo.
3. Selezionare un ID, riaprire, chiudere con Escape e riprendere la
   digitazione. Ripetere con tema chiaro/scuro e una lista lunga.

Le verifiche locali comprendono due aperture/chiusure native per caso,
larghezza al primo aggiornamento della finestra visibile, cursore osservato
nel ciclo AppKit dopo aver posizionato il puntatore nella lista (senza
invocare direttamente le callback), scorrimento, cleanup ed editor editabile.
Sono eseguite a 96, 192 e 288 DPI su ARM64 e x86_64 tramite Rosetta, oltre
alla fixture GUI completa dei controlli originali. Rosetta su questo Mac
non sostituisce la prova su Monterey del MacBook Intel. Il controllo separato
dei margini verticali della fixture segnalato nella Fase 4 resta distinto
ed è ancora da approfondire; questa revisione riguarda cursore e larghezza.

Versione 0.6.0 invariata. La Fase 4 e i pacchetti validati sono conservati.
Nessun commit, push o promozione della build ufficiale. La compilazione Windows
delle modifiche condivise delle fasi precedenti resta da eseguire.
