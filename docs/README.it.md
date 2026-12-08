# LetsAssist

<p align="center">
  <a href="../README.md"><kbd>&nbsp;English&nbsp;</kbd></a>
  <kbd>&nbsp;<strong>Italiano</strong>&nbsp;</kbd>
  <a href="README.de.md"><kbd>&nbsp;Deutsch&nbsp;</kbd></a>
  <a href="README.es.md"><kbd>&nbsp;Español&nbsp;</kbd></a>
  <a href="README.fr.md"><kbd>&nbsp;Français&nbsp;</kbd></a>
  <a href="README.pt.md"><kbd>&nbsp;Português&nbsp;</kbd></a>
</p>

LetsAssist è un'applicazione open-source di assistenza remota scritta in Go con Fyne per Windows (x64 e ARM64), macOS (Universal per Apple Silicon e Intel, macOS 13.0+) e Linux (Ubuntu/Debian amd64 e arm64, Wayland e X11).

## Screenshot

| Windows | macOS | Linux |
| :---: | :---: | :---: |
| ![Finestra principale di LetsAssist su Windows](screenshots/windows.png) | ![Finestra principale di LetsAssist su macOS](screenshots/macos.png) | ![Finestra principale di LetsAssist su Linux](screenshots/linux.png) |

## Perché esiste LetsAssist

L'assistenza remota dovrebbe essere immediata da avviare e semplice da capire. LetsAssist integra [Tailcat](https://github.com/tailscale/tailcat) direttamente nell'applicazione così che due computer possano raggiungersi via internet senza aprire porte sul router, creare account o gestire chiavi API. Tenta prima una connessione diretta peer-to-peer e passa automaticamente ai relay DERP cifrati quando non è disponibile un percorso diretto.

In rete locale, LetsAssist individua direttamente gli altri dispositivi e si connette su QUIC senza alcun bisogno di accesso a internet.

## Gratuito, senza abbonamento

LetsAssist è gratuito sia per uso personale che professionale, senza abbonamenti, piani a pagamento né limiti di utilizzo.

Poiché si basa su connessioni peer-to-peer e infrastrutture aperte esistenti invece di gestire propri server multimediali centralizzati, puoi avviare sessioni di supporto senza registrare un account né pagare licenze per postazione.

## Come funziona una connessione

La ricerca dell'altro computer, la creazione del percorso di rete, l'autenticazione della sessione e il trasporto di schermo e controllo sono gestiti in passaggi separati:

- **Rilevamento ([Nostr](https://github.com/nostr-protocol/nostr), con [MQTT](https://mqtt.org/) su WSS come backup):** aiuta le due applicazioni a trovarsi e scambiarsi i dettagli temporanei di connessione tramite WebSocket (TLS), anche attraverso proxy HTTP/HTTPS, SOCKS5 e PAC/WPAD. Per impostazione predefinita usa relay pubblici Nostr e broker MQTT su WSS integrati, ed è possibile aggiungere relay personalizzati in Impostazioni. I messaggi di segnalazione sono firmati e cifrati end-to-end con XChaCha20-Poly1305. Aggiornamenti dello schermo e file non transitano mai da questo canale.
- **Percorso di rete ([Tailcat](https://github.com/tailscale/tailcat)):** crea un tunnel WireGuard temporaneo tra i due computer, usando una rotta peer-to-peer diretta quando possibile e passando ai relay DERP cifrati dietro NAT restrittivi o proxy aziendali.
- **Trasporto della sessione (QUIC con TLS 1.3):** trasporta video dello schermo, input di tastiera e mouse, aggiornamenti del cursore, testo degli appunti e trasferimenti file su una connessione QUIC cifrata, sia in LAN che su internet.
- **Autenticazione con password (OPAQUE, RFC 9807):** verifica la password monouso mediante uno scambio di chiavi mutuo autenticato da password legato alla sessione TLS prima di aprire qualsiasi canale per schermo, input, appunti o file.

## Cosa puoi fare con LetsAssist

- **Condividere lo schermo e concedere il controllo remoto.** Risolvi un problema, modifica un'impostazione o guida un utente passo passo con codifica video H.264 e HEVC con accelerazione hardware e qualità adattiva, oltre al fallback software quando la codifica hardware non è disponibile.
- **Mantenere il controllo della sessione.** Chi riceve assistenza vede un bordo ben visibile e un indicatore di stato mentre lo schermo è condiviso, mantiene automaticamente la priorità ogni volta che muove il mouse fisico e può terminare la sessione localmente in qualsiasi momento premendo `Escape`.
- **Inviare e ricevere file.** Trasferisci uno o più file in entrambe le direzioni e segui l'avanzamento dalla finestra Trasferimento file.
- **Copiare e incollare testo.** Condividi link, comandi o brevi note tramite la sincronizzazione degli appunti di solo testo.
- **Personalizzare la vista remota.** Passa a schermo intero, regola il ridimensionamento e la qualità video, apri il Monitor della sessione per controllare le statistiche di connessione e usa l'interfaccia in English, Italiano, Deutsch, Español, Français o Português.

## Avviare una sessione

1. Apri LetsAssist su entrambi i computer. Nessuno dei due utenti ha bisogno di un account o di un token.
2. Chiedi a chi riceve assistenza di comunicare privatamente il proprio **ID LetsAssist a 12 cifre** e la **password monouso**.
3. Sul computer che fornisce assistenza, inserisci l'ID e poi la password quando richiesto.

## Compilazione da sorgente

```bash
# Compila la libreria crittografica statica in Rust (OPAQUE / Nostr)
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Esegui i test nel workspace e nel modulo proxy
go test -race ./...
go test -C pkg/proxy -race ./...

# Compila l'applicazione desktop
go build -trimpath ./cmd/letsassist
```

Gli script di pacchettizzazione per ciascuna piattaforma si trovano in `scripts/`:

- **macOS Universal (`.app` e `.dmg`, macOS 13.0+):** `scripts/build-macos-preview.sh` e `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` e `arm64`, Wayland e X11):** `scripts/build-linux-all.sh` e `scripts/package-linux-deb.py`
- **Windows (runtime `x64` e `arm64` ed eseguibile portatile singolo `.exe`):** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1` e `scripts/package-portable.ps1`

## Licenza

LetsAssist è rilasciato con licenza [GNU Affero General Public License v3.0](../LICENSE). Le note sulle licenze di terze parti sono elencate in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
