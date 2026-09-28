# Consolidamento macOS — 0.5.5

Aggiornamento locale del 28 settembre 2026. Questo documento distingue i test
riproducibili dalla validazione con due computer. Non certifica il completamento
del porting né una release di distribuzione.

## Codice condiviso

- `LetsAssistSessionLifecycle` governa l'ordine di avvio e arresto, gli eventi
  Idle/Ready obsoleti, la rientranza dei callback, l'avvio unico del desktop e
  la finalizzazione unica della sessione. MainForm Windows e l'adattatore Darwin
  lo usano entrambi. Le eccezioni di una fase vengono registrate senza saltare
  le fasi successive di pulizia. La costruzione e la distruzione concreta dei
  backend restano affidate ai rispettivi adattatori.
- `LetsAssistInternetBootstrap` condivide la creazione asincrona della coppia
  di chiavi temporanee, l'invio della credenziale all'assistito e l'ingresso
  dell'assistente nella rete. Conserva gli identificativi delle chiavi per la
  revoca anche in caso di errore, eliminando i valori segreti dopo l'uso.
  Ora condivide anche la scelta esplicita PAT/Setup Key: una credenziale assente
  non viene sostituita automaticamente con l'altra. Il PAT resta locale e crea
  chiavi temporanee; la Setup Key viene inviata cifrata dopo l'autenticazione e
  mantiene l'iscrizione dell'assistente. L'assistito resta temporaneo.
- `LetsAssistOverlayEndpoint` valida lo stesso indirizzo privato e la stessa
  porta del peer in entrambi i percorsi.
- `LetsAssistReceiverRendezvous` governa ora l'ammissione dell'assistito sia
  dai worker adottati da Windows e Mac: proprietà del tentativo, binding,
  rifiuti e throttling, credenziale accettata una sola volta, join, offerta
  dell'indirizzo e scadenze. La perdita del canale pubblico non interrompe
  un join o una sessione già avviati. Il cambio relay è ammesso soltanto prima
  dell'inizio dell'autenticazione.
- `TAdmissionSession.OpenEndpoint` rifiuta in entrambi i percorsi indirizzi
  non cifrati o provenienti da un binding diverso da quello autenticato.
  Il worker usa il timeout di autenticazione predefinito già usato da Windows,
  eliminando il limite separato di 30 secondi; resta il timeout di risposta.
- `TOverlaySession.PrepareAssistant` decide in comune quando il peer è pronto,
  quando attendere, quando scadere e quando verificare il percorso proxy
  prima dell'apertura del relay e dell'avvio di QUIC.
- `TOverlaySession.OfferLocalAddress/SelectFallback` condivide l'indirizzo LAN
  autenticato, il consumo unico della destinazione e il divieto di ripiego
  diretto con proxy configurato. Il Mac usa ora anche questo percorso in assenza
  di credenziali, oppure se provisioning, join, attesa o relay falliscono.
  Le offerte tardive/duplicate non avviano una seconda connessione. Il parser
  degli indirizzi locali conserva la sintassi già usata da Windows.
  L'attesa della creazione delle chiavi non sospende il limite di ripiego;
  chiavi ottenute dopo l'avvio del collegamento LAN non vengono inviate al peer
  e non avviano un join tardivo. Gli identificativi restano disponibili per la revoca.
- `LetsAssistPublicDial` e `LetsAssistInternetSession` non dipendono da unità
  macOS. Gli adattatori `MacPublicDial` e `MacInternetSession` forniscono HTTP,
  credenziali, librerie native e directory temporanee. Un errore di pulizia non
  sostituisce più il motivo iniziale del fallimento; viene registrato separatamente.

- `GuiConnectionStart` condivide validazione ID/indirizzo, guardie di disponibilità,
  ordine della preparazione e abilitazione della discovery LAN. Nessuna modifica
  al listener precede la validazione. Una richiesta entrante concorrente impedisce
  il nuovo tentativo senza annullare l'ammissione in corso.
- `GuiPasswordEntry` governa validità, conferma, annullamento, chiusura, ripetizione
  e consumo della password già verificata. Usa lo stesso `PasswordPromptForm.lfm`;
  solo la presentazione modale Windows/non modale Cocoa è parametrizzata.
- `GuiInternetController` è il ponte comune fra GUI e worker: polling sul thread
  proprietario, stati, password, avvio unico di QUIC, ritardo del nuovo tentativo
  fino all'arresto del receiver, annullamento e raccolta del cleanup. Non permette
  a callback rientranti di avviare una seconda connessione. Gli errori del trasporto
  vengono conservati fino alla fine della pulizia.
- MainForm Windows ora adotta **gli stessi `LetsAssistInternetSession` e
  `LetsAssistPublicReceiver` usati dal Mac**. Sono rimossi i vecchi driver Windows
  paralleli per ammissione, provisioning, join, offerta dell'indirizzo, attesa,
  fallback e chiusura overlay. `WindowsInternetSession` conserva WinHTTP, archivio
  DPAPI e percorsi Windows; `MacInternetSession` conserva gli adattamenti nativi.
- `GuiSessionResources` condivide gli agganci lifecycle a clipboard, file, qualità,
  sfondo, diagnostica e log. I due `LifecycleAction` conservano la composizione
  nativa: trasporto, video, cursore, input, firma, audit Windows e finestre Cocoa.
- `LetsAssistOverlayPathLog` riusa il campionamento e i testi dei log Windows;
  i worker accodano i messaggi per la GUI, inclusi quelli prodotti al termine.

Questa estrazione completa i quattro gruppi di consolidamento applicativo
individuati nella revisione precedente. Non significa che i backend nativi siano
identici né sostituisce la compilazione Windows e le prove fra due macchine.
Il Mac conserva lo stato persistente NetBird nella sottocartella `netbird` dei dati
applicativi (directory 0700, file privati senza link); PAT e assistito usano stato
temporaneo. I test usano credenziali e servizi simulati, senza cambiare preferenze
né credenziali reali.

## Verifiche eseguite sul Mac

| Area | Verifica | Esito |
| --- | --- | --- |
| Connect e LAN | Validazione prima delle modifiche, ordine delle azioni, rinvio per receiver in chiusura, guardie sessione/proxy | PASS |
| Password | Modale e non modale: conferma normalizzata, annullamento, chiusura, invalidazione, retry e consumo unico del segreto | PASS |
| Ponte GUI–Internet | OPAQUE reale con servizi simulati: callback sul thread GUI, rientranza, QUIC unico, richiesta entrante concorrente, errore trasporto, chiusura e retry differito | PASS |
| Ciclo sessione | Eventi obsoleti, duplicati, riconnessione, callback rientranti, errori di avvio e cleanup | PASS |
| Bootstrap Internet | Successo, mancato invio, mancato join, eccezioni, chiavi parziali e revoca unica | PASS |
| Worker Internet | Cancellazione durante il caricamento, cleanup, conservazione del primo errore | PASS |
| Rendezvous | Fixture di successo, password errata, fallback, cancellazione e receiver | PASS |
| Policy receiver condivisa | Binding errato, richieste duplicate, throttling, credenziale unica, scadenze, reset e disconnessione del canale pubblico | PASS |
| Percorso assistente condiviso | Attesa, indisponibilità, timeout, proxy con sonda confermata, relay fallito e arresto | PASS |
| Scelta credenziali e LAN | PAT/Setup Key espliciti, selezione vuota, assenza credenziali, indirizzo unico, timeout e divieto di bypass proxy | PASS |
| Worker Internet completo | OPAQUE reale e servizi simulati: PAT, Setup Key, LAN, HTTP/mint/join/relay falliti, password errata e cancellazione; ripetuto con proxy configurato | PASS |
| Sessione QUIC | Loopback nativo, rifiuti di autenticazione/consenso/binding, controller e cancellazione | PASS |
| Monitor | Un monitor reale; selezione, coordinate Retina/verticali/negative e scollegamento simulati | PASS |
| GUI Cocoa | Risorse originali, OTP, focus, pulsanti, minimizzazione e ripristino | PASS |
| Designer Lazarus 4.8 | MainForm e, nella revisione finale, PasswordPromptForm, DiagnosticsForm, FileTransferForm e RemoteSessionForm originali aperti nel designer; albero componenti e proprietà, DesignTimePPI 96 | PASS |
| Barra viewer condivisa | Layout Windows estratto, apertura/chiusura e hint comuni; regressione Cocoa su wrap, DPI, hover, cursore e fullscreen/ripristino | PASS |
| Viewer | Area utile 90%/80%, geometrie verticali, DPI 96/120/144/192, fullscreen/ripristino, resize manuale e cursore | PASS |
| Bundle | ARM64, dipendenze incluse, payload consentito, assenza di export di test, firma deep/strict | PASS |

Script: `scripts/test-macos-consolidation.sh`, `scripts/test-macos-public-dial.sh`,
`scripts/test-macos-session.sh`, `scripts/test-macos-displays.sh`.
Harness GUI: `PasswordEntryTests.lpi`, `MacPasswordFieldTests.lpi` e
`MacVideoFormInputTests.lpi`; inclusi in `test-macos-consolidation.sh --gui`.
L'audit del bundle è ripetibile con:

```sh
python3 scripts/audit-macos-bundle.py /percorso/LetsAssist.app
```

I test di consolidamento, incluso `ReceiverRendezvousTests`, sono inclusi anche
in `build-core.ps1` e `test-core.ps1`; la loro esecuzione su Windows è ancora
da effettuare. La suite rendezvous completa, i test lifecycle/bootstrap e GUI
Cocoa sono passati dopo questa estrazione. Build ARM64 e audit della copia
standard sono stati ripetuti; nessun `.lfm`, testo o dimensione GUI è cambiato
in questo intervento.

## Verifiche ancora necessarie

1. Compilazione Windows e regressione Mac–Windows in entrambi i ruoli, su LAN
   e Internet, inclusi proxy, disconnessione e riconnessione. Per l'ultimo blocco
   verificare anche Setup Key, riutilizzo dell'iscrizione persistente e ripiego
   LAN dopo rendezvous autenticato: i servizi simulati non certificano l'account
   NetBird reale o il server proxy reale.
2. Due monitor fisici: spostamento del viewer tra schermi con scale diverse,
   schermo verticale e scollegamento durante una sessione. È disponibile un
   solo monitor; le geometrie simulate non sostituiscono questa prova.
3. Sessione reale durante cambio di Space, sospensione/riattivazione e revoca
   di Registrazione schermo o Accessibilità. I test di perdita del focus e dei
   gate applicativi non certificano queste transizioni del sistema operativo.

## Revisione del progetto e dei controller — 28 settembre 2026

Le cinque finestre originali sono caricabili dal designer Lazarus 4.8 senza
errori di componenti o risorse. Diagnostics e File transfer mancavano dall'elenco
form di `LetsAssistMac.lpi`: sono stati aggiunti i riferimenti ai Pascal originali,
con `HasResources` e `ResourceBaseClass=Form`, come nel progetto Windows. Non
vengono create copie delle risorse. I cinque `.lfm` risultano identici a HEAD;
le modifiche di sessione proposte dall'IDE sono state scartate alla chiusura.
Lo stile Cocoa applicato a runtime non viene eseguito dal designer.

La revisione ha eliminato la duplicazione del layout della barra viewer e dello
stato della linguetta: `GuiRemoteToolbar` contiene il codice estratto da
`RemoteSessionForm.PositionOverlay/SetOverlayVisible` Windows. I due form lo
richiamano con i propri controlli originali. Ordine, dimensioni logiche, wrap,
frecce e hint Windows sono conservati; pittura e tracking Cocoa restano Mac.
`MacVideoForm` è un alias del form condiviso, non una seconda risorsa GUI;
`MacNetBirdForm` e `MacNetBirdFrame` non sono nel percorso applicativo corrente.

I quattro residui individuati nella revisione (Connect, password, driver Internet,
cablaggi lifecycle) sono ora estratti nei moduli comuni elencati sopra.
Fullscreen, cornice nativa, rendering video, focus, miniaturizzazione, input e
cursori mantengono gli adattamenti Cocoa/Win32 necessari. `MacVideoForm` resta
un alias della finestra originale e i cinque LFM restano invariati.

Dopo il consolidamento: suite lifecycle/bootstrap/cleanup/Connect, policy Internet
senza e con proxy, ponte GUI–worker, rendezvous/receiver, password modale/non modale,
GUI Cocoa, viewer e QUIC loopback superati. Le prove con proxy usano fixture:
non rappresentano una nuova validazione su server proxy reali. Il test condiviso
`ConnectionStartTests` è registrato in build-core/test-core Windows;
`PasswordEntryTests` in build-input/test-input. **Windows non è stato compilato**.
La build standard ARM64 0.5.5 è ricompilata con la firma locale stabile e lo stesso
bundle ID. L'utente ha autorizzato la pubblicazione delle modifiche sul ramo
`macos-apple-silicon`; nessun merge su main o release di distribuzione. Log locali:
`full-consolidation-*.log`, `full-password-entry-*.log` e
`consolidation-InternetSessionPolicyTests-*.log`.

## Limiti della build locale

Il bundle corrente richiede **macOS 26.0**: varie librerie native sono state
compilate con quel deployment target. Il requisito viene ricavato dai Mach-O;
non basta abbassare `LSMinimumSystemVersion` per supportare macOS precedenti.
Un target più basso richiederà la ricompilazione coerente delle dipendenze e
prove sul sistema minimo scelto.

La firma è quella locale di sviluppo già configurata, non un Developer ID
Apple; il bundle non è notarizzato. Packaging per distribuzione, relative
licenze e avvisi delle dipendenze richiedono una verifica separata prima di
una pubblicazione. Handoff, impostazioni, credenziali, log e artefatti dei test
restano fuori dal bundle e dal materiale da pubblicare. Versione 0.5.5 invariata.
