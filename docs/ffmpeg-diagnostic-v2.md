# FFmpeg/QSV Diagnostics v2

La v2 approfondisce gli esiti GEEKOM della v1 senza modificare l'applicazione.
Build e pacchetto: `scripts/build-ffmpeg-diagnostics.ps1`,
`artifacts/LetsAssist-FFmpeg-Diagnostics-v2.zip`.

## Decode e bassa latenza

Il precedente errore `decode_count_or_bframes` viene separato. La decodifica
completa richiede dimensioni, PTS unici, numero di frame, assenza di errori e drain;
la presenza di frame B viene contata e non causa da sola un errore di decode.
Il report mantiene `zeroBRequirementMet=false` quando presenti, e annota GPB
restituito dal driver rispetto alla richiesta gpb=0. Non equiparare B a GPB senza
leggere la configurazione: ordine osservato e famiglia dei frame sono fatti distinti.

Sono riportate violazioni dell'ordine dei pacchetti e dei frame restituiti,
massimo numero di pacchetti rimasti dopo receive e anticipo massimo dell'input
rispetto al pacchetto codificato. Decoder a un thread per escludere il ritardo
dovuto al threading per frame. Questi valori non rappresentano latenza di rete
né sostituiscono un'analisi completa delle reference picture list. Le fixture v1
non conservano il DTS originale: la v2 conserva il formato per compatibilità e
valuta l'ordine usando i PTS e la sequenza dei record, senza inventare misure DTS.

## Matrice di 12 prove

Tutte 4K, 1500 frame, 5 fasi da 300, target 2/4/1/4/1 Mbps, Max=125%, buffer
iniziale a metà, stessa texture continua/complex del VPL v4 e FFmpeg v1.

| Build | Ingresso/scena | Buffer iniziale/runtime KB | Low power | Preset | Output minimo |
|---|---|---|---|---|---|
| BtbN | CPU/continua | 250/250 | auto | medium | originale |
| BtbN | CPU/continua | 1000/1000 | auto | medium | originale |
| BtbN | CPU/continua | 1000/250 | auto | medium | originale |
| BtbN | CPU/continua | 1000/1000 | 0, 1 | medium, veryfast | originale |
| BtbN | upload/continua | 1000/1000 | 1 | veryfast | originale |
| BtbN | CPU/tagli | 1000/1000 | 1 | veryfast | originale |
| Esperimento | CPU/continua | 250/250 | auto | medium | originale |
| Esperimento | CPU/continua | 1000/1000 | auto | medium | originale |
| Esperimento | CPU/continua | 250/250 | auto | medium | 2 MiB |

La riga low-power/preset rappresenta quattro combinazioni, per un totale di 12.
L'opzione low_power è una richiesta: supporto, VDENC effettivo e GPB sono riportati
nei log. Nessun fallback automatico su una modalità diversa in caso di errore.

## Separare buffer d'uscita e controllo bitrate

Primo esperimento senza patch: aprire con buffer 1000 KB e ridurlo a 250 KB prima
del primo frame. FFmpeg dimensiona i pacchetti all'apertura, quindi questa strada
potrebbe preservare lo spazio maggiore. Localmente però Reset restituisce
`MFX_ERR_INCOMPATIBLE_VIDEO_PARAM (-14)`. La prova resta nel pacchetto per il GEEKOM;
un rifiuto non viene trasformato in successo o ignorato.

Secondo esperimento: build minima separata di FFmpeg alla stessa revisione
`7ba069f4f11d126f52a740156dbab6476a8a865a`, con la patch
`tools/hevc/patches/qsv-diagnostic-output-buffer.patch`:

- opzione diagnostica `diagnostic_packet_bytes`: minimo dell'allocazione d'uscita,
  non limite alla dimensione del frame e non modifica a BufferSizeInKB;
- valore 0 mantiene il dimensionamento upstream, 2097152 offre 2 MiB;
- propagazione dell'errore negativo di SyncOperation prima di leggere il frame;
- GetVideoParam su struttura separata dopo Reset, con valori accettati e status.

Il confronto causale usa **la stessa build sperimentale** con opzione 0/2097152,
stesso driver, preset e BRC250. Il confronto con BtbN è un controllo aggiuntivo:
le opzioni di compilazione e il collegamento al dispatcher differiscono, quindi
non tutte le differenze fra build possono essere attribuite alla patch.

Primi risultati brevi locali: con opzione 0 il ritorno nativo è -5,
`insufficient input/output buffer`, capacità250000 e lunghezza0. Con 2 MiB,
150 frame e quattro cambi completati mantenendo BRC250. Non è ancora una patch
di produzione: niente retry automatico, crescita adattiva o integrazione sessione.

## Riproducibilità e distribuzione

Il pacchetto conserva al livello principale le DLL BtbN della v1. `experiment/`
contiene due DLL distinte e una copia del medesimo probe, licenza LGPL2.1,
patch e ricette. Il decoder usato dal launcher rimane quello della build BtbN.
I processi separati impediscono di mescolare nello stesso processo DLL omonime.

Per compilare la variante servono Git Bash, GCC/WinLibs, NASM, mingw32-make,
pkgconf, gendef e dlltool. La libreria import VPL viene generata dal dispatcher
di sistema; gli header Intel sono fissati al commit dei diagnostici precedenti.
La variante usa System32/libvpl.dll, presente sulle macchine già diagnosticate,
senza distribuirlo. Le dipendenze di compilazione restano in artifacts.

`scripts/build-ffmpeg-qsv-experiment.ps1` verifica la revisione, applica la patch
e chiama `configure-ffmpeg-qsv-experiment.sh`. Le librerie abilitate sono ridotte
a QSV HEVC e decode HEVC; il runtime winpthreads richiesto da libatomic è collegato
staticamente, senza dipendenze dal PATH del compilatore sulla macchina utente.
Gli hash dei binari stock e sperimentali sono nel manifest e nel report.

Watchdog, limite file, verifica hash/contabilità e raccolta errori restano attivi.
VP9 non è incluso nella nuova matrice: il cambio bitrate del relativo wrapper
rimane un problema separato, non risolto da questo intervento.

## Validazione locale

Suite completa: `artifacts/ffmpeg-diagnostics-v2/Reports/20260909-102305-085d5401`.
Nove encode e nove decode da 1500 frame completati; tre rifiuti registrati:
buffer250 upstream, Reset iniziale1000->250, buffer250 nella build sperimentale
con allocazione originale. Nessun timeout. Nove flussi con IRAP1/0/0/0/0,
zero violazioni dell'ordine. Hash, header, 13500 pacchetti, contabilità e 900 finestre
verificati da `validate-ffmpeg-diagnostics.ps1`.

L'esperimento BRC250/output2MiB completa i cinque target: bitrate stabilizzato
1.881/4.152/1.098/3.976/1.099 Mbps. Quattro readback nativi confermano status0,
BufferKB250 e target4M/1M/4M/1M. Il controllo con stessa build/output250000
restituisce nativamente -5 e nessun byte. Questo conferma il problema della
capacità d'uscita per la scena locale senza aumentare il buffer del rate control.

Sul computer assistente VDENC resta ON anche richiedendo low_power0: il report
separa la richiesta dalla configurazione ottenuta. Il preset veryfast è accettato
come TargetUsage7, ma nei test continui il target1M produce circa1.29M; non
dichiarare migliore un preset solo perché impiega meno tempo. Nessun confronto
di qualità a parità di bitrate. Tempi influenzati anche da generazione, log e I/O.

Regressione con fixture GEEKOM v1: 1500 frame,1499B,decode completo,
zero violazioni d'ordine e zero pacchetti pendenti dopo receive con un thread.
Test di sensibilità: copia della stessa fixture con PTS dei primi due pacchetti
scambiati produce due violazioni sia nell'ordine input sia nell'output, mantenendo
distinto il successo della decodifica. Nessun originale modificato.

ZIP estratto in percorso con spazi e suite breve eseguita con Windows PowerShell5:
`artifacts/ffmpeg-validation/v2 package smoke/Reports/20260909-103256-eca68ec8`.
Nove encode/decode da150frame e tre rifiuti come nella suite completa; readback
strutturati e confronto low_power presenti nel report del pacchetto finale.
22 file nel pacchetto, hash verificati e allowlist senza report/handoff/DLLIntel.
Tutte le 25 funzioni VPL importate dalla variante sono presenti anche nel dispatcher
GEEKOM2.15. Watchdog con figlio artificiale bloccato, profili/fixture invalidi e
cinque hash runtime0.3.217 verificati. Il test fisico v2 sul GEEKOM è ancora pendente.
