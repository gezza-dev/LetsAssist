LetsAssist - Intel VPL Diagnostics 1 (separato dall'app)

Estrarre tutto lo ZIP in una cartella locale. Chiudere preferibilmente le altre
applicazioni che usano la GPU. Avviare Run-VPL-Diagnostics.cmd e attendere il
percorso Reports finale; le prove possono richiedere alcuni minuti.
Non servono diritti amministratore. Ogni processo ha un watchdog di 240 secondi.

Usa esclusivamente libvpl.dll di Windows System32 e il runtime hardware Intel
selezionato dal dispatcher di sistema. Se manca, registra l'errore: non installa
driver o SDK. Gli header Intel usati nella compilazione sono alla revisione
674d015bcb294bc39fa276e99a652ea045423e82 di github.com/intel/libvpl.

Per H.264 e HEVC, a 1080p e 4K, codifica 900 immagini sintetiche NV12 in RAM.
CBR, HRD disabilitato, niente B-frame: richieste 2 -> 4 -> 1 Mbps in tre fasi
da 300 frame. Svuota i frame pendenti prima del cambio. Interroga Query con
StartNewSequence OFF e chiama Reset solo se la query lo permette.
Registra stato API, target accettato, durata drain/reset, byte e IDR segnalati
dal runtime. Il bitrate settled usa gli ultimi 8 dei 10 secondi nominali
di ciascuna fase. Non e' una misura di latenza interattiva.

Salva solo flussi sintetici .hevcprobe e tenta la decodifica completa con il
decoder Media Foundation disponibile. Il controllo verifica numero di frame
e dimensioni: non misura qualita' visiva o accelerazione GPU del decoder.
I conteggi IDR derivano dai metadati VPL, non da un parser indipendente HEVC.
In caso di reset rifiutato non ricrea automaticamente l'encoder.

Condividere l'intera cartella Reports generata. Contiene dati macchina/driver
e immagini sintetiche, nessuna password o cattura del desktop. Nessuna modifica
a LetsAssist 0.3.217, nessun servizio o connessione remota viene creato.
