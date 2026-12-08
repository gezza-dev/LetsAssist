# LetsAssist

<p align="center">
  <a href="../README.md"><kbd>&nbsp;English&nbsp;</kbd></a>
  <a href="README.it.md"><kbd>&nbsp;Italiano&nbsp;</kbd></a>
  <a href="README.de.md"><kbd>&nbsp;Deutsch&nbsp;</kbd></a>
  <a href="README.es.md"><kbd>&nbsp;Español&nbsp;</kbd></a>
  <kbd>&nbsp;<strong>Français</strong>&nbsp;</kbd>
  <a href="README.pt.md"><kbd>&nbsp;Português&nbsp;</kbd></a>
</p>

LetsAssist est une application open source d'assistance à distance écrite en Go avec Fyne pour Windows (x64 et ARM64), macOS (Universal pour Apple Silicon et Intel, macOS 13.0+) et Linux (Ubuntu/Debian amd64 et arm64, Wayland et X11).

## Captures d'écran

| Windows | macOS | Linux |
| :---: | :---: | :---: |
| ![Fenêtre principale de LetsAssist sur Windows](screenshots/windows.png) | ![Fenêtre principale de LetsAssist sur macOS](screenshots/macos.png) | ![Fenêtre principale de LetsAssist sur Linux](screenshots/linux.png) |

## Pourquoi LetsAssist existe

L'assistance à distance devrait être simple à démarrer et facile à comprendre. LetsAssist intègre [Tailcat](https://github.com/tailscale/tailcat) directement dans l'application afin que deux ordinateurs puissent se joindre par Internet sans ouvrir de ports sur le routeur, créer de comptes ni gérer de clés API. Il tente d'abord une connexion directe pair-à-pair et bascule automatiquement vers des relais DERP chiffrés lorsqu'une route directe n'est pas disponible.

Sur un réseau local, LetsAssist découvre directement les autres postes et se connecte via QUIC sans aucun besoin d'accès à Internet.

## Gratuit, sans abonnement

LetsAssist est gratuit pour un usage personnel comme professionnel, sans abonnement, sans offre payante ni limite d'utilisation.

Parce que LetsAssist repose sur des connexions pair-à-pair et des infrastructures ouvertes existantes plutôt que sur ses propres serveurs multimédias centraux, vous pouvez mener des sessions d'assistance sans créer de compte ni payer par poste.

## Fonctionnement d'une connexion

La découverte de l'autre ordinateur, l'établissement du trajet réseau, l'authentification de la session et le transport de l'écran et du contrôle sont traités en étapes distinctes :

- **Découverte ([Nostr](https://github.com/nostr-protocol/nostr), avec [MQTT](https://mqtt.org/) sur WSS en secours) :** Aide les deux applications à se trouver et à échanger les informations temporaires de connexion via WebSockets (TLS), y compris à travers des proxys HTTP/HTTPS, SOCKS5 et PAC/WPAD. Des relais Nostr publics et des brokers MQTT sur WSS intégrés sont utilisés par défaut, et des relais personnalisés peuvent être ajoutés dans Paramètres. Les messages de signalisation sont signés et chiffrés de bout en bout avec XChaCha20-Poly1305. Les mises à jour d'écran et les fichiers ne transitent jamais par ce canal.
- **Trajet réseau ([Tailcat](https://github.com/tailscale/tailcat)) :** Établit un tunnel WireGuard temporaire entre les deux ordinateurs, en privilégiant une route directe pair-à-pair dès que possible et en basculant vers des relais DERP chiffrés derrière des NAT stricts ou des proxys d'entreprise.
- **Transport de session (QUIC avec TLS 1.3) :** Transfère la vidéo d'écran, les entrées clavier et souris, les mises à jour du curseur, le texte du presse-papiers et les transferts de fichiers sur une connexion QUIC chiffrée, aussi bien en réseau local que sur Internet.
- **Authentification par mot de passe (OPAQUE, RFC 9807) :** Vérifie le mot de passe à usage unique via un échange de clés mutuel authentifié par mot de passe lié à la session TLS avant l'ouverture de tout canal d'écran, de saisie, de presse-papiers ou de fichiers.

## Ce que vous pouvez faire avec LetsAssist

- **Partager un écran et accorder le contrôle à distance.** Résolvez un problème, modifiez un réglage ou accompagnez un utilisateur grâce à la vidéo H.264 et HEVC accélérée par matériel avec qualité adaptative, ainsi qu'un repli logiciel lorsque l'encodage matériel est indisponible.
- **Garder le contrôle de votre session.** La personne assistée voit une bordure claire et un indicateur d'état pendant le partage d'écran, conserve automatiquement la priorité dès qu'elle déplace sa souris physique et peut mettre fin localement à la session à tout moment en appuyant sur `Escape`.
- **Envoyer et recevoir des fichiers.** Transférez un ou plusieurs fichiers dans les deux sens et suivez la progression depuis la fenêtre Transfert de fichiers.
- **Copier et coller du texte.** Partagez des liens, des commandes ou de courtes notes grâce à la synchronisation du presse-papiers en texte brut.
- **Ajuster la vue distante.** Passez en plein écran, réglez la mise à l'échelle et la qualité vidéo, ouvrez le Moniteur de session pour inspecter les statistiques de connexion et utilisez l'interface en English, Italiano, Deutsch, Español, Français ou Português.

## Démarrer une session

1. Ouvrez LetsAssist sur les deux ordinateurs. Aucune des deux personnes n'a besoin de compte ni de jeton.
2. Demandez à la personne assistée de partager en privé son **ID LetsAssist à 12 chiffres** et son **mot de passe à usage unique**.
3. Sur l'ordinateur qui apporte son aide, saisissez l'ID puis le mot de passe lorsque demandé.

## Compiler depuis les sources

```bash
# Compiler la bibliothèque cryptographique statique en Rust (OPAQUE / Nostr)
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Lancer les tests dans le workspace et le module proxy
go test -race ./...
go test -C pkg/proxy -race ./...

# Compiler l'application de bureau
go build -trimpath ./cmd/letsassist
```

Les scripts d'empaquetage pour chaque plateforme se trouvent dans `scripts/` :

- **macOS Universal (`.app` et `.dmg`, macOS 13.0+) :** `scripts/build-macos-preview.sh` et `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` et `arm64`, Wayland et X11) :** `scripts/build-linux-all.sh` et `scripts/package-linux-deb.py`
- **Windows (runtime `x64` et `arm64` et exécutable portable autonome `.exe`) :** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1` et `scripts/package-portable.ps1`

## Licence

LetsAssist est distribué sous licence [GNU Affero General Public License v3.0](../LICENSE). Les mentions de licences tierces sont répertoriées dans [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
