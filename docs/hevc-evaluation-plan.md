# Piano di valutazione H.265/HEVC

Data: 8 settembre 2026. Baseline fisicamente approvata: 0.3.217, commit
512957b. Questo documento propone le fasi; non abilita HEVC nell'applicazione.

Aggiornamento 9 settembre: per l'obiettivo multipiattaforma viene valutato prima
FFmpeg/libavcodec, con QSV e fallback software libvpx, tramite il
[diagnostico separato](ffmpeg-diagnostic-tool.md). La precedente esclusione di
librerie distribuite nella prima valutazione è superata per questo strumento.
Le prove dirette VPL restano il riferimento; nessuna decisione di migrazione
della produzione è implicita nei risultati dei probe.

Obiettivo: verificare se HEVC riduce i byte trasmessi a parità di nitidezza e
fluidità, soprattutto in 4K su mobile, senza peggiorare avvio, risposta agli
input, recupero dopo perdita o consumo a desktop fermo. Il vantaggio va misurato;
non si assume una percentuale di risparmio derivata da filmati tradizionali.

## Stato del codice

- LetsAssistProtocol riserva la capability HEVC e NegotiateVideoCodec la
  preferirebbe se entrambi i peer la annunciassero. Non abilitarla semplicemente:
  la pipeline non è ancora pronta.
- LetsAssistSession annuncia H.264; TVideoCodec contiene solo vcH264.
- MainForm costruisce encoder hardware/software e decoder Media Foundation
  specifici H.264. Anche discovery, configurazione iniziale e ricostruzione
  dell'encoder contengono assunzioni H.264.
- Riutilizzare cattura DXGI, preparazione GPU, trasporto, feedback e gestione
  desktop statico dove indipendenti dal codec. Verificare invece configurazione
  del flusso, parsing NAL, identificazione keyframe e riavvio decoder.

## 1. Inventario e prova delle capacità reali

Primo intervento proposto: un probe diagnostico separato, senza cambiare la
selezione del codec nelle sessioni. Eseguirlo su entrambe le macchine.

Rilevare GPU, adattatore utilizzato, driver, build Windows, encoder e decoder
HEVC esposti da Media Foundation. Distinguere quattro risultati: enumerato,
attivato, configurato, capace di produrre/decodificare fotogrammi validi.
Registrare accelerazione effettiva, formati, risoluzioni e controlli accettati.
Un nome trovato nel registro o un MFT enumerato non prova il funzionamento.

Servono soprattutto encoding sul GEEKOM e decoding sull'assistente. Provare
anche l'inversione dei ruoli; distinguere le capacità di invio e ricezione.
Verificare l'eventuale dipendenza da componenti HEVC installati nel sistema,
senza installazioni automatiche. Il supporto hardware teorico non garantisce
che quella combinazione di driver e Media Foundation sia utilizzabile.

Uscita: matrice dei due peer con esito, limiti ed errori espliciti. Se manca un
percorso utile, mantenere H.264 e definire il requisito mancante prima di proseguire.

## 2. Prototipo locale, fuori dalle sessioni reali

Usare inizialmente HEVC Main, 8 bit, 4:2:0/NV12 e API hardware/sistema Windows.
Escludere dalla prima valutazione HDR, Main10, 4:4:4 e librerie codec distribuite
insieme all'app. Confrontare la nitidezza del testo colorato: HEVC non elimina
automaticamente gli effetti del sottocampionamento cromatico.

Verificare encoding/decoding di immagini di test a 1080p e 4K, percorso D3D11,
output asincrono e latenza. Richiedere bassa latenza, assenza di B-frame e
riordinamento, keyframe forzato e variazione bitrate; controllare anche il
bitstream e il comportamento effettivo, non solo l'esito di SetValue.
Misurare dimensione del primo keyframe e tempo fino alla prima immagine.

Verificare VPS/SPS/PPS, access unit, configurazione Annex B, cambio dimensioni,
drain, flush e rilascio delle risorse. Uscita: prova locale ripetibile con
fotogrammi decodificati corretti e parametri realmente applicati.

## 3. Integrazione sperimentale e compatibilità

Generalizzare configurazione e factory video senza riscrivere i controllori di
rete. Aggiungere l'identificatore HEVC preservando il valore wire H.264.
Annunciare solo capacità verificate, con selezione coerente per la direzione
assistito -> assistente. Valutare l'estensione delle capability per separare
encode/decode senza rompere i peer precedenti.

H.264 rimane predefinito durante l'esperimento. HEVC viene attivato esplicitamente
per le prove. Negoziare un ritorno a H.264 in caso di mancata inizializzazione;
non inviare H.264 sotto una sessione concordata HEVC. Per guasti a sessione
avviata progettare un reset video concordato oppure una riconnessione controllata,
prima di promettere un cambio trasparente del codec.

Provare peer vecchio/nuovo, decoder assente, errore driver, keyframe richiesto,
cambio risoluzione, Cancel, Disconnect e riconnessioni ravvicinate. Registrare
codec scelto, implementazione, formato e motivo dell'eventuale fallback nei log.

## 4. Confronto misurato H.264 / H.265

Prima sequenze ripetibili con rete controllata, poi LAN e hotspot reale. Alternare
H.264/HEVC/H.264 e ripetere almeno tre volte: l'hotspot cambia nel tempo e il
percorso NetBird diretto/relay deve essere annotato.

Matrice: 1080p e 4K, finestra e schermo intero; primo trascinamento subito dopo
connessione, trascinamento di 45-60 secondi, scrolling, animazioni, testo piccolo,
pausa statica di almeno 90 secondi e successiva ripresa. Aggiungere banda
limitata, latenza, jitter e perdita controllati.

Confrontare sia qualità a bitrate simile sia byte effettivi a qualità comparabile,
mantenendo risoluzione e frequenza coerenti. Registrare bitrate medio/picchi,
byte iniziali, tempo al primo frame, latenze encode/decode/presentazione p50/p95,
code, scarti, blocchi, tempi di recupero, CPU/GPU e traffico/consumo durante pausa.
Il ritardo end-to-end degli input richiede una misura dedicata: non dedurlo dal
solo FPS. Non confrontare timestamp dei peer senza compensarne gli orologi.

Uscita: tabella comparativa e valutazione visiva di testo, sfondo e movimento.
Prima dei test concordare soglie numeriche sulla base della variabilità misurata
di H.264; un risparmio indicativo del 20% può essere un obiettivo sperimentale,
non una promessa né una condizione sufficiente se aumenta la latenza.

## 5. Decisione

Promuovere HEVC solo se il beneficio è ripetibile senza regressioni rilevanti di
nitidezza, avvio, reattività, desktop statico e stabilità. In caso contrario
mantenere H.264 predefinito e HEVC sperimentale o limitato a configurazioni
verificate. Perdita di connettività, driver difettosi e relay lenti non vengono
risolti dal cambio di codec.

Prima di distribuire il supporto, verificare disponibilità dei componenti di
sistema e requisiti di distribuzione/licenza applicabili: usare API Windows non
costituisce da solo una conclusione sui diritti di distribuzione. Nessuna nuova
dipendenza, pubblicazione o modifica cloud fa parte di questa fase di piano.

## Fonti tecniche

- [Intel N-Series: hardware video encode](https://edc.intel.com/content/www/us/en/design/products/platforms/processor-and-core-i3-n-series-datasheet-volume-1-of-2/001/hardware-accelerated-video-encode/): supporto hardware AVC/HEVC della famiglia; da verificare nel runtime dei peer.
- [Microsoft HEVC encoder](https://learn.microsoft.com/en-us/windows/win32/medfound/h-265---hevc-video-encoder): Media Foundation, profilo Main/NV12, controlli bitrate, latenza e keyframe.
- [Microsoft HEVC decoder](https://learn.microsoft.com/en-us/windows/win32/medfound/h-265---hevc-video-decoder): enumerazione MFT, subtype e framing del bitstream.
- [Microsoft low-latency mode](https://learn.microsoft.com/en-us/windows/win32/medfound/codecapi-avlowlatencymode): comportamento richiesto rispetto al riordinamento.
