LetsAssist - Intel VPL Diagnostics 3 (separato dall'app)

Estrarre lo ZIP in una nuova cartella locale e avviare Run-VPL-Diagnostics.cmd.
Attendere il percorso Reports finale. Le otto prove richiedono diversi minuti.
Non servono diritti amministratore; watchdog di 240 secondi per processo.

Confronta HEVC a 1080p e 4K, CBR e VBR, scena semplice e scena complessa.
Buffer richiesto: 250 KB. Ogni prova comprende 1500 frame NV12 sintetici,
cinque fasi da 300 frame a 30 fps nominali: 2 -> 4 -> 1 -> 4 -> 1 Mbps.
In VBR il massimo richiesto e' il 125% del target (2.5/5/1.25/5/1.25 Mbps).
Il massimo VBR non e' una garanzia di limite per ogni pacchetto o finestra.
La scena semplice riproduce la v2. La scena complessa scorre una trama fitta
con dettagli simili a caratteri; entrambe sono deterministiche e ripetibili.

Registra parametri richiesti/accettati, reset, IDR e finestre da 500 ms.
Distingue byte totali, coda di zeri finali e byte rimanenti. Questi ultimi
comprendono anche intestazioni e non sono una misura della qualita' video.
Non rimuove alcun byte dai flussi salvati. Non effettua normalizzazione NAL.
Ogni flusso completo viene decodificato per verificare frame e dimensioni;
non confronta i pixel con l'originale e non misura la latenza di rete.

Usa solo il dispatcher libvpl.dll di System32 e il runtime Intel installato.
Non installa driver o SDK. Non acquisisce il desktop, non apre sessioni remote
e non modifica LetsAssist 0.3.217. In caso di errore conserva il report.
Condividere l'intera cartella Reports: include dati macchina/driver e flussi
sintetici, nessuna password. H.264 non fa parte della matrice v3.
