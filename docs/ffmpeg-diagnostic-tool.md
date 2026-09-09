# Diagnostica FFmpeg/QSV v1

La versione corrente è descritta in [Diagnostica v2](ffmpeg-diagnostic-v2.md).
Questo documento conserva configurazione e risultati della v1; lo script di
build ora produce il pacchetto v2.

## Scopo e decisione architetturale

Il 9 settembre 2026 si valuta FFmpeg/libavcodec come livello codec comune per
Windows, Linux e macOS, prima di integrare un backend Intel diretto in LetsAssist.
Questa prima diagnostica è Windows x64. Non modifica la versione 0.3.217, la
negoziazione, il trasporto o i codec installati nel sistema.

Il probe C++ chiama le API C di libavcodec/libavutil. Non esegue ffmpeg.exe per
codificare e non ricrea l'encoder fra i cinque target. Costituisce una prova delle
API da esporre in futuro con un piccolo ponte C a Free Pascal, non il ponte stesso.
Non contiene codice RustDesk o patch a FFmpeg.

## Build ripetibile

Eseguire `scripts/build-ffmpeg-diagnostics.ps1` con g++ disponibile.
La build usa archivio BtbN LGPL shared fissato per nome e SHA256:

- FFmpeg `n8.1.2-51-g7ba069f4f1`, build 2026-09-08;
- archivio `ffmpeg-n8.1.2-51-g7ba069f4f1-win64-lgpl-shared-8.1.zip`;
- SHA256 `6b04a3cc5def603c116af9d84a193537537d3f3ec5fa7bb54150e556601749bf`;
- [release](https://github.com/BtbN/FFmpeg-Builds/releases/tag/autobuild-2026-09-08-23-15);
- [sorgente FFmpeg](https://github.com/FFmpeg/FFmpeg/tree/7ba069f4f1).

I soli header Intel già fissati dai probe VPL servono alla struttura pubblica
AVQSVFramesContext e al tipo delle superfici. Nessuna chiamata diretta a MFX
nel probe. Il dispatcher e la configurazione dell'encoder sono gestiti da FFmpeg.
I dettagli della build/runtime e del device selezionato restano nei log.

Il pacchetto contiene il probe, tre DLL FFmpeg (avcodec, avutil, swresample),
launcher, sorgente, manifest SHA256 e licenze. Non include ffmpeg.exe, SDK Intel,
report precedenti, credenziali, handoff o binari LetsAssist. Le DLL sono locali;
non vengono copiate in System32 o nelle directory di produzione.

## Matrice

| Backend / ingresso | Dimensioni | Scena | Bitrate | Buffer KB |
|---|---|---|---|---|
| HEVC QSV / RAM | 1080p | continua | dinamico | 250 |
| HEVC QSV / RAM | 4K | continua, tagli | dinamico | 250 |
| HEVC QSV / upload D3D11 | 4K | continua, tagli | dinamico | 250 |
| HEVC QSV / RAM, upload D3D11 | 4K | continua | fisso | 250 |
| HEVC QSV / RAM | 4K | continua, tagli | dinamico | 1000 |
| HEVC QSV / upload D3D11 | 4K | continua | dinamico | 1000 |
| VP9 libvpx / RAM | 1080p, 4K | continua | dinamico | 250 |

Dodici processi di codifica indipendenti. Ogni successo viene decodificato in un
ulteriore processo con il decoder software FFmpeg HEVC o VP9.

1500 frame, cinque fasi da 300 frame, timebase 1/30. Target dinamici 2/4/1/4/1 Mbps,
massimo 125%, buffer inizialmente a metà. Fisso: 2 Mbps in tutte le fasi.
Scena continua identica a VPL v4: stessa texture deterministica, traslazione
toroidale 7/11 pixel per frame senza reset alle transizioni. Scena complex:
ripartenza della traslazione ogni 60 frame, come VPL v3/v4.

QSV: preset medium (TargetUsage 4), AsyncDepth 1, GopRefDist 1, GPB off,
adaptive I/B off, lookahead 0, HRD off tramite strict unofficial, HEVC Main,
GOP 1800. Nessun frame cap. La configurazione effettiva iniziale appare nel log
di FFmpeg. I campi del contesto modificati alle transizioni sono richieste:
non sono un readback MFX, e non vengono dichiarati parametri accettati.

VP9: realtime, cpu-used 8, quattro thread, row-mt, lag 0, drop-threshold 0.
È una prova del backend software, non un fallback automatico della sessione.

## Misure e controlli

- Pacchetti originali, PTS, dimensioni, flag key, IRAP HEVC e code zero finali.
- Contabilità per fase e finestre nominali di 500 ms; bitrate stabilizzato sulla
  seconda metà della fase. Le code zero sono misurate, mai rimosse.
- Tempo apertura, submit-to-packet p50/p95, upload p95, tempo totale non cadenzato.
- File binario limitato a 128 MiB, 16 MiB per pacchetto; header versione/codec,
  dimensioni, numero atteso, record PTS e pacchetti. SHA256 registrato dal launcher.
- Decoder: numero frame, dimensioni, PTS unici, errori, B-frame e drain completo.
- Watchdog per processo, scadenza interna encoder, rilascio risorse RAII; report
  aggiornato dopo ogni prova e conservazione degli errori.

L'inventario distingue ciò che è compilato dalle prove riuscite. L'adattatore
D3D11 predefinito è l'indice 0, sostituibile con `-AdapterIndex`; un fallimento
hardware non viene nascosto passando a software nello stesso test.

## Limiti e prima osservazione

Non si misurano rete, cattura reale, qualità visiva o latenza remota. L'ingresso
D3D11 parte da NV12 generato sulla CPU e include un upload esplicito: non prova
ancora l'interoperabilità diretta con DXGI. Il tempo submit-to-packet esclude
generazione/upload e risente anche del logging; non è un benchmark comparativo
definitivo. Decode corretto non significa immagini identiche o qualità equivalente.

La build FFmpeg non modificata dimensiona il buffer di output QSV a partire dal
BufferSizeInKB restituito dall'encoder. Il codice esaminato non propaga un errore
negativo di SyncOperation prima di interpretare FrameType/DataLength:
[qsvenc.c](https://github.com/FFmpeg/FFmpeg/blob/7ba069f4f1/libavcodec/qsvenc.c).
Questo rende plausibile un legame fra i frame grandi e `Invalid FrameType:0`, ma
il probe non intercetta direttamente il ritorno di SyncOperation.

Nelle prove brevi locali (150 frame), 4K/buffer250 fallisce prima di emettere il
primo pacchetto; 1080p/buffer250 fallisce al primo aumento dopo 30 frame. Con
buffer1000, CPU e upload 4K completano 150 frame e i cambi bitrate, con un primo
pacchetto di 363433 byte e nessun IRAP aggiunto alle transizioni. La decodifica
software della fixture CPU è riuscita. Per questo la matrice comprende entrambi
i buffer e controlli fissi. Cambiare buffer modifica anche il controllo bitrate:
non è una prova isolata della sola dimensione del buffer d'uscita.

Non generalizzare il risultato breve al normale test da 1500 frame o al GEEKOM.
Gli errori sono risultati diagnostici da analizzare, non test da considerare superati.

## Esecuzione

Estrarre `artifacts/LetsAssist-FFmpeg-Diagnostics-v1.zip` e avviare
`Run-FFmpeg-Diagnostics.cmd`. Tenere acceso il monitor e attendere il riepilogo.
Inviare l'intera cartella timestamp sotto Reports. Non serve installare estensioni
HEVC per il decoder software incluso.

`-Smoke` usa 30 frame per fase e serve al controllo del pacchetto, non al confronto
stabilizzato con VPL v4. Timeout predefinito 330 secondi per processo, configurabile
30..600; l'encoder ha anche una scadenza interna di 270 secondi.

## Validazione locale completa

Report `artifacts/ffmpeg-diagnostics/Reports/20260909-090054-ea7b5d09/report.json`,
assistente Intel Graphics / driver 32.0.101.8724 / runtime MFX 2.16.
Dodici encode: sei completati da 1500 frame e sei fallimenti 4K/buffer250,
tutti prima del primo pacchetto. Sei decode completi da 1500 frame, zero B-frame.
I quattro flussi QSV completati hanno un IRAP iniziale e zero alle transizioni.

| Prova completata | Bitrate stabilizzato nelle cinque fasi, Mbps |
|---|---|
| QSV 1080p / 250 KB | 2.085 / 4.070 / 1.069 / 4.076 / 0.998 |
| QSV 4K continuo / 1000 KB, CPU e upload | 1.888 / 4.151 / 1.101 / 3.871 / 1.100 |
| QSV 4K con tagli / 1000 KB | 2.617 / 4.509 / 2.077 / 4.554 / 2.078 |
| VP9 1080p | 2.221 / 2.211 / 2.207 / 2.205 / 2.213 |
| VP9 4K | 3.414 / 3.370 / 3.215 / 3.395 / 3.400 |

Encode/decode riusciti non implicano rispetto del target: i tagli 4K superano
ancora il target basso. VP9 non segue i cambi richiesti; nel wrapper libvpx di
questa revisione il percorso dinamico modifica qmax, non il bitrate del contesto:
[libvpxenc.c](https://github.com/FFmpeg/FFmpeg/blob/7ba069f4f1/libavcodec/libvpxenc.c).
Quindi il backend software funziona, ma il suo adattamento bitrate attraverso
queste assegnazioni non è validato e necessita un intervento distinto.

Le fixture QSV CPU/upload continue 4K sono identiche SHA256. Zero code finali
nei quattro stream QSV. Massimo pacchetto continuo 363433 byte; con tagli 455475.
I tempi unpaced VP9 sono 15.58 secondi per 1500 frame 1080p e 54.72 secondi per
1500 frame 4K, su questo assistente: nessuna estrapolazione alla CPU N100.

`scripts/validate-ffmpeg-diagnostics.ps1` ha verificato hash, header e tutti i
pacchetti delle fixture completate, PTS unici, code zero, 600 finestre e contabilità
per fase, oltre ai risultati decoder. Evidenza: `artifacts/ffmpeg-validation/`.
Prova ZIP estratto in percorso con spazi tramite Windows PowerShell 5 completata;
la suite breve riproduce anche il fallimento 1080p alla transizione anticipata.
Watchdog verificato con processo apposito che dorme: terminato solo il figlio,
output conservato. Input e fixture invalidi rifiutati. Cinque hash della produzione
0.3.217 invariati. La validazione GEEKOM è ancora da eseguire.
