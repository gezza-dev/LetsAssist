# LetsAssist Chroma Lab v1

Laboratorio offline su un singolo fotogramma. Nessuna installazione o modifica di LetsAssist.

## Prova Windows

1. Estrarre tutto lo ZIP in una cartella scrivibile.
2. Riattivare ClearType (`cttune.exe`) e completare la procedura; riaprire Blocco note.
3. Sul monitor principale mostrare testo in Blocco note e alcune etichette delle icone. Usare inizialmente desktop SDR; il laboratorio non valida HDR o gestione ICC.
4. Avviare `Start-Windows.cmd`: ci sono 10 secondi per portare in primo piano il testo. Viene acquisito un solo screenshot locale del monitor principale, senza ridimensionamento (al massimo viene escluso un pixel sul bordo destro/inferiore per dimensioni pari).
5. Attendere PASS. La sottocartella `Reports/<data-id>` contiene originale, quattro video a un frame, immagini decodificate, report e log. Conservare tutto. Lo screenshot può includere ciò che è visibile sul monitor: scegliere contenuti di prova.
6. Trasferire SOLO l'intera sottocartella del report sul Mac, non servono i binari Windows.

Per una verifica sintetica automatica: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Capture.ps1 -Synthetic`. La parte superiore usa ClearType esplicito, quella inferiore antialias in scala di grigi. Questo test non sostituisce il desktop reale problematico.

## Verifica Mac

Servono Python 3 e FFmpeg/ffprobe nativi con decoder H.264 software. Usare quelli gia presenti nel laboratorio Mac; non sostituire le librerie dell'app. Lo script cerca anche /opt/homebrew/bin e /usr/local/bin. Se gli strumenti non sono disponibili, farli predisporre all'AI che segue il porting.

Nel Terminale, dalla cartella del report copiato:

```bash
bash ./Verify-Mac.command
```

Oppure specificare gli strumenti:

```bash
python3 lab.py verify . --ffmpeg /percorso/ffmpeg --ffprobe /percorso/ffprobe
```

Il test verifica hash di originale/bitstream e confronta i pixel YUV decodificati sul Mac con quelli ottenuti su Windows. Produce `report-mac.json`, `mac-*.png` e `compare-mac.html`. Si usa esplicitamente la decodifica software: QuickTime/Anteprima o un decoder hardware potrebbero non accettare i profili 4:4:4 e non sono la verifica prevista.

Aprire `compare-mac.html` nel browser. Cambiare immagine nel menu senza spostare il punto di osservazione. La visualizzazione 1:1 tiene conto di devicePixelRatio; 4x usa nearest-neighbour per ispezionare i contorni. Non valutare gli aloni solo nell'immagine adattata alle dimensioni della finestra. Conservare anche un confronto nelle normali condizioni di visualizzazione desiderate, dopo quello 1:1.

## Significato delle quattro varianti

- `420-qp0` e `444-qp0`: x264 senza perdita aggiuntiva nel dominio YUV. NON sono RGB lossless: rimangono conversione colore/arrotondamenti e, nel 420, perdita cromatica. Isolano il contributo del sottocampionamento.
- `420-crf18` e `444-crf18`: x264 veryfast/zerolatency a CRF18, senza B-frame. Stesso CRF non significa stesso bitrate o identica qualita percettiva.
- Entrambe le conversioni partono DIRETTAMENTE dallo stesso originale BGRA, con BT.601 limited, 8 bit. Non si ricostruisce il 444 dall'NV12.
- La build CLI indipendente usa swscale; il percorso produzione LetsAssist usa anche conversioni custom/GPU. Questo prova l'ipotesi cromatica, non replica esattamente la sessione o il relativo encoder hardware.
- `process_ms` include avvio processo, conversione e I/O su UN frame: non va trasformato in FPS, latenza della sessione o benchmark del solo encoder. I byte sono dimensioni del file MKV, inclusi metadati; non un bitrate di rete.
- PASS significa pipeline/formati/integrita verificati; il miglioramento visivo va confermato dall'utente. Non implica supporto hardware 444 o prestazioni adeguate a 4K.

## Esito da riportare

Inviare i due report JSON e indicare se il testo perde gli aloni in 444-QP0 e in 444-CRF18 rispetto ai rispettivi 420. Se necessario fornire ritagli identici delle PNG. Se il 444 migliora nettamente, il passo successivo e una prova in movimento con misure di CPU, bitrate e frame time, prima di integrare il formato nel protocollo.

## Dipendenze

Il pacchetto locale Windows include Python embeddable e FFmpeg GPL con libx264, separati dai runtime LetsAssist. Versioni, hash e provenienza sono in `DEPENDENCIES.txt`; licenze originali in `licenses`. Sorgenti di questo laboratorio inclusi. Nessun download viene effettuato quando si esegue il test. Nessun file e inviato automaticamente in rete.
