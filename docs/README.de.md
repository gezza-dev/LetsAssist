# LetsAssist

<p align="center">
  <a href="../README.md"><kbd>&nbsp;English&nbsp;</kbd></a>
  <a href="README.it.md"><kbd>&nbsp;Italiano&nbsp;</kbd></a>
  <kbd>&nbsp;<strong>Deutsch</strong>&nbsp;</kbd>
  <a href="README.es.md"><kbd>&nbsp;Español&nbsp;</kbd></a>
  <a href="README.fr.md"><kbd>&nbsp;Français&nbsp;</kbd></a>
  <a href="README.pt.md"><kbd>&nbsp;Português&nbsp;</kbd></a>
</p>

LetsAssist ist eine Open-Source-App für Fernwartung in Go mit Fyne für Windows (x64 und ARM64), macOS (Universal für Apple Silicon und Intel, macOS 13.0+) sowie Linux (Ubuntu/Debian amd64 und arm64, Wayland und X11).

## Screenshots

| Windows | macOS | Linux |
| :---: | :---: | :---: |
| ![LetsAssist-Hauptfenster unter Windows](screenshots/windows.png) | ![LetsAssist-Hauptfenster unter macOS](screenshots/macos.png) | ![LetsAssist-Hauptfenster unter Linux](screenshots/linux.png) |

## Warum es LetsAssist gibt

Fernwartung sollte sich unkompliziert starten lassen und leicht verständlich sein. LetsAssist bettet [Tailcat](https://github.com/tailscale/tailcat) direkt in die App ein, sodass sich zwei Computer über das Internet erreichen können, ohne Router-Ports zu öffnen, Konten anzulegen oder API-Schlüssel zu verwalten. Es versucht zunächst eine direkte Peer-to-Peer-Verbindung und weicht automatisch auf verschlüsselte DERP-Relays aus, wenn keine direkte Route verfügbar ist.

In einem lokalen Netzwerk findet LetsAssist Gegenstellen direkt und verbindet sich über QUIC ganz ohne Internetzugang.

## Kostenlos nutzbar, ohne Abonnement

LetsAssist ist sowohl für den privaten als auch für den beruflichen Einsatz kostenlos – ohne Abonnement, kostenpflichtige Stufe oder Nutzungslimit.

Da LetsAssist auf Peer-to-Peer-Verbindungen und bestehende offene Infrastruktur setzt, statt eigene zentrale Medienserver zu betreiben, lassen sich Supportsitzungen ohne Registrierung und ohne Lizenzkosten pro Arbeitsplatz durchführen.

## Wie eine Verbindung funktioniert

Das Auffinden des anderen Computers, der Aufbau des Netzwerkpfads, die Authentifizierung der Sitzung sowie die Übertragung von Bildschirminhalt und Steuerung erfolgen in getrennten Schritten:

- **Erkennung ([Nostr](https://github.com/nostr-protocol/nostr), mit [MQTT](https://mqtt.org/) über WSS als Reserve):** Hilft beiden Apps, einander zu finden und temporäre Verbindungsdaten über WebSockets (TLS) auszutauschen – einschließlich über HTTP/HTTPS-, SOCKS5- und PAC/WPAD-Proxys. Standardmäßig werden integrierte öffentliche Nostr-Relays und MQTT-über-WSS-Broker verwendet; eigene Relays lassen sich in den Einstellungen hinzufügen. Signalisierungsnachrichten werden Ende-zu-Ende mit XChaCha20-Poly1305 signiert und verschlüsselt. Bildschirmaktualisierungen und Dateien laufen niemals über diesen Kanal.
- **Netzwerkpfad ([Tailcat](https://github.com/tailscale/tailcat)):** Richtet einen temporären WireGuard-Tunnel zwischen beiden Computern ein, nutzt wann immer möglich eine direkte Peer-to-Peer-Route und weicht hinter restriktiven NATs oder Unternehmensproxys auf verschlüsselte DERP-Relays aus.
- **Sitzungstransport (QUIC mit TLS 1.3):** Überträgt Bildschirmvideo, Tastatur- und Mauseingaben, Cursor-Aktualisierungen, Zwischenablage-Text und Dateiübertragungen über eine verschlüsselte QUIC-Verbindung – sowohl im LAN als auch über das Internet.
- **Passwort-Authentifizierung (OPAQUE, RFC 9807):** Prüft das Einmalpasswort über einen gegenseitigen passwortauthentifizierten Schlüsselaustausch, der an die TLS-Sitzung gebunden ist, bevor irgendein Kanal für Bildschirm, Eingabe, Zwischenablage oder Dateien geöffnet wird.

## Was du mit LetsAssist tun kannst

- **Bildschirm teilen und Fernsteuerung gewähren.** Probleme beheben, Einstellungen ändern oder jemanden Schritt für Schritt anleiten – mit hardwarebeschleunigtem H.264- und HEVC-Video samt adaptiver Qualität sowie Software-Fallback, falls keine Hardware-Codierung verfügbar ist.
- **Die Kontrolle über die Sitzung behalten.** Die hilfesuchende Person sieht während der Bildschirmfreigabe einen deutlichen Rahmen und eine Statusanzeige, behält automatisch Vorrang, sobald sie die eigene Maus bewegt, und kann die Sitzung jederzeit lokal mit `Escape` beenden.
- **Dateien senden und empfangen.** Eine oder mehrere Dateien in beide Richtungen übertragen und den Fortschritt im Fenster Dateiübertragung verfolgen.
- **Text kopieren und einfügen.** Links, Befehle oder kurze Notizen per Nur-Text-Zwischenablagesynchronisierung teilen.
- **Remote-Ansicht anpassen.** In den Vollbildmodus wechseln, Skalierung und Videoqualität anpassen, den Sitzungsmonitor für Verbindungsstatistiken öffnen und die Oberfläche auf English, Italiano, Deutsch, Español, Français oder Português nutzen.

## Eine Sitzung starten

1. Öffne LetsAssist auf beiden Computern. Keine der beiden Personen benötigt ein Konto oder ein Token.
2. Bitte die hilfesuchende Person, ihre **12-stellige LetsAssist-ID** und ihr **Einmalpasswort** privat mitzuteilen.
3. Gib auf dem helfenden Computer zuerst die ID und anschließend bei Aufforderung das Passwort ein.

## Aus dem Quellcode kompilieren

```bash
# Statische Rust-Kryptografiebibliothek erstellen (OPAQUE / Nostr)
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Tests im Workspace und im Proxy-Modul ausführen
go test -race ./...
go test -C pkg/proxy -race ./...

# Desktop-Anwendung kompilieren
go build -trimpath ./cmd/letsassist
```

Paketierungsskripte für jede Plattform befinden sich in `scripts/`:

- **macOS Universal (`.app` und `.dmg`, macOS 13.0+):** `scripts/build-macos-preview.sh` und `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` und `arm64`, Wayland und X11):** `scripts/build-linux-all.sh` und `scripts/package-linux-deb.py`
- **Windows (`x64`- und `arm64`-Runtime sowie portable Einzeldatei `.exe`):** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1` und `scripts/package-portable.ps1`

## Lizenz

LetsAssist steht unter der [GNU Affero General Public License v3.0](../LICENSE). Lizenzhinweise zu Drittanbieter-Komponenten sind in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) aufgeführt.
