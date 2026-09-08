LetsAssist - Diagnostica H.265/HEVC (strumento separato, versione 2)

1. Estrarre TUTTO lo ZIP in una cartella locale.
2. Preferibilmente chiudere LetsAssist e altre applicazioni che usano la GPU.
3. Fare doppio clic su Run-HEVC-Diagnostics.cmd. Non servono diritti di amministratore.
4. Attendere "Diagnostics finished". Normalmente bastano pochi secondi;
   un codec bloccato viene fermato dopo 45 secondi e le altre prove proseguono.
5. Conservare e condividere la cartella creata dentro Reports. Ripetere sui due peer.

Contenuto del report: Windows, GPU/driver, eventuali pacchetti HEVC visibili
all'utente corrente, elenco MFT e risultato di ogni prova a 1080p/4K.
Il report principale e' report.json; i probe-*.json e stderr aiutano a diagnosticare
eventuali errori. I file .hevcprobe contengono solo immagini sintetiche grigie.

Lo strumento non cattura il desktop, non legge password o configurazione LetsAssist,
non stabilisce sessioni remote e non installa codec, driver o servizi.
La policy PowerShell viene impostata soltanto per il processo del launcher.
Non e' necessario disattivare protezioni di Windows per usare il pacchetto.

Interpretazione:
- bitrate_before_types/configured/streaming: HRESULT esatti e valore letto
  prima e dopo la richiesta. In streaming viene anche tentato SetValue diretto;
  S_FALSE (0x00000001) non viene considerato un cambio applicato.
- enumerato: Media Foundation espone quel codec;
- activated/configured: il componente accetta attivazione e formato richiesto;
- encoded_output_produced: sono stati prodotti dati compressi;
- synthetic_pattern_verified: il decoder ha ricostruito gli 8 fotogrammi attesi;
- timedOut/error: prova non riuscita, non equivalenti a hardware assente.

Un encoder che produce dati NON prova da solo la decodifica o la compatibilita'
tra peer. Se mancano decoder, la verifica viene indicata come non eseguita.
Le due fixture incluse sono generate dall'encoder Intel locale, senza contenuti
personali, per provare anche computer privi di encoder. Nessun codec e' incluso.

Limiti: usa buffer NV12 in memoria CPU, profilo Main 8 bit. Non misura ancora
D3D11 zero-copy, accelerazione effettiva del decoder, latenza interattiva,
bitrate sostenuto o conformita' dell'assenza di B-frame. Le proprieta' API
accettate non garantiscono il comportamento del bitstream. Non abilita H.265
nelle sessioni LetsAssist e non modifica la versione approvata 0.3.217.
