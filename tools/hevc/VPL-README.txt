LetsAssist - Intel VPL Diagnostics 4 (separato dall'app)

Estrarre lo ZIP in una nuova cartella e avviare Run-VPL-Diagnostics.cmd.
Attendere il percorso Reports finale. Le sei prove richiedono diversi minuti.
Non servono diritti amministratore. Watchdog: 240 secondi per processo.

Sei prove HEVC/VBR in 4K con buffer richiesto di 250 KB:
- scorrimento continuo della trama, senza ripartenze alle transizioni bitrate;
- la stessa trama con salti ogni 60 frame, come nella scena complessa v3.
Ciascuna scena viene provata con controlli predefiniti, QP massimo esplicito51,
e QP massimo51 insieme a MaxFrameSize=33334 byte.
QP51 e' un limite consentito, non un QP imposto a ogni fotogramma. Non si assume
che differisca dal default del driver. Il limite frame non garantisce1Mbps:
serve a misurare la risposta ai picchi e puo' essere adattato o superato.

1500 frame per prova, cinque fasi2 -> 4 -> 1 -> 4 -> 1Mbps. VBR MaxKbps125%
del target. Query, Init e Reset sono verificati con lettura dei parametri
accettati: QP minimo/massimo, MaxFrameSize, bitrate, buffer e ritardo iniziale.
Gli eventuali salti di scena sono marcati nel report con il numero di frame.
Sono conservate le misure raw/zeri finali/byte rimanenti ogni500ms.
I flussi salvati sono integri; nessun byte viene rimosso.

Ogni flusso completato viene decodificato per verificare1500frame e dimensioni.
Non viene effettuato un confronto pixel per pixel o una misura della qualita'.
Un controllo rifiutato dal driver viene riportato, senza nascondere l'errore
ricreando l'encoder con impostazioni diverse.

Usa libvpl.dll di System32 e il runtime Intel installato. Non installa driver
o SDK, non acquisisce il desktop e non modifica LetsAssist0.3.217.
Condividere l'intera cartella Reports: contiene dati macchina/driver e scene
sintetiche, nessuna password o connessione remota.
