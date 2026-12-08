# LetsAssist

<p align="center">
  <a href="../README.md"><kbd>&nbsp;English&nbsp;</kbd></a>
  <a href="README.it.md"><kbd>&nbsp;Italiano&nbsp;</kbd></a>
  <a href="README.de.md"><kbd>&nbsp;Deutsch&nbsp;</kbd></a>
  <a href="README.es.md"><kbd>&nbsp;Español&nbsp;</kbd></a>
  <a href="README.fr.md"><kbd>&nbsp;Français&nbsp;</kbd></a>
  <kbd>&nbsp;<strong>Português</strong>&nbsp;</kbd>
</p>

O LetsAssist é uma aplicação open-source de assistência remota escrita em Go com Fyne para Windows (x64 e ARM64), macOS (Universal para Apple Silicon e Intel, macOS 13.0+) e Linux (Ubuntu/Debian amd64 e arm64, Wayland e X11).

## Capturas de ecrã

| Windows | macOS | Linux |
| :---: | :---: | :---: |
| ![Janela principal do LetsAssist no Windows](screenshots/windows.png) | ![Janela principal do LetsAssist no macOS](screenshots/macos.png) | ![Janela principal do LetsAssist no Linux](screenshots/linux.png) |

## Porque existe o LetsAssist

A assistência remota deve ser simples de iniciar e fácil de compreender. O LetsAssist integra o [Tailcat](https://github.com/tailscale/tailcat) diretamente na aplicação para que dois computadores se possam ligar através da internet sem abrir portas no router, criar contas ou gerir chaves API. Tenta primeiro uma ligação direta ponto a ponto (P2P) e recorre automaticamente a relays DERP encriptados quando não há uma rota direta disponível.

Numa rede local, o LetsAssist encontra os outros computadores diretamente e liga-se através de QUIC sem necessitar de acesso à internet.

## Gratuito, sem subscrição

O LetsAssist é gratuito para uso pessoal e profissional, sem subscrições, planos pagos nem limites de utilização.

Como o LetsAssist assenta em ligações ponto a ponto e infraestruturas abertas existentes em vez de operar servidores multimédia centrais próprios, pode realizar sessões de suporte sem criar conta nem pagar por posto.

## Como funciona uma ligação

Encontrar o outro computador, estabelecer o percurso de rede, autenticar a sessão e transportar o ecrã e o controlo são tratados em etapas separadas:

- **Descoberta ([Nostr](https://github.com/nostr-protocol/nostr), com [MQTT](https://mqtt.org/) sobre WSS como alternativa):** Ajuda ambas as aplicações a encontrarem-se e a trocarem detalhes temporários de ligação por WebSockets (TLS), incluindo através de proxies HTTP/HTTPS, SOCKS5 e PAC/WPAD. Por predefinição são usados relays públicos Nostr e brokers MQTT sobre WSS integrados, podendo adicionar relays personalizados em Definições. As mensagens de sinalização são assinadas e encriptadas ponta a ponta com XChaCha20-Poly1305. Atualizações do ecrã e ficheiros nunca passam por este canal.
- **Percurso de rede ([Tailcat](https://github.com/tailscale/tailcat)):** Cria um túnel WireGuard temporário entre os dois computadores, usando uma rota direta ponto a ponto sempre que possível e recorrendo a relays DERP encriptados atrás de NAT restritivos ou proxies empresariais.
- **Transporte da sessão (QUIC com TLS 1.3):** Transporta o vídeo do ecrã, a entrada de teclado e rato, atualizações do cursor, texto da área de transferência e transferências de ficheiros numa ligação QUIC encriptada, quer em LAN quer pela internet.
- **Autenticação por palavra-passe (OPAQUE, RFC 9807):** Verifica a palavra-passe de utilização única através de uma troca mútua de chaves autenticada por palavra-passe vinculada à sessão TLS antes de abrir qualquer canal de ecrã, entrada, área de transferência ou ficheiros.

## O que pode fazer com o LetsAssist

- **Partilhar o ecrã e dar controlo remoto.** Resolva problemas, altere definições ou oriente alguém passo a passo com vídeo H.264 e HEVC acelerado por hardware e qualidade adaptativa, além de alternativa por software quando a codificação por hardware não está disponível.
- **Manter o controlo da sessão.** Quem recebe ajuda vê uma moldura clara e um indicador de estado enquanto o ecrã está partilhado, mantém prioridade automática sempre que move o rato físico e pode terminar a sessão localmente a qualquer momento premindo `Escape`.
- **Enviar e receber ficheiros.** Transfira um ou mais ficheiros em qualquer direção e acompanhe o progresso na janela Transferência de ficheiros.
- **Copiar e colar texto.** Partilhe ligações, comandos ou notas curtas através da sincronização da área de transferência em texto simples.
- **Ajustar a vista remota.** Alterne para ecrã inteiro, ajuste a escala e a qualidade de vídeo, abra o Monitor de sessão para consultar estatísticas da ligação e utilize a interface em English, Italiano, Deutsch, Español, Français ou Português.

## Iniciar uma sessão

1. Abra o LetsAssist em ambos os computadores. Nenhuma das pessoas precisa de conta nem de token.
2. Peça a quem recebe ajuda para partilhar em privado o seu **ID LetsAssist de 12 dígitos** e a **palavra-passe de utilização única**.
3. No computador que presta assistência, introduza o ID e depois a palavra-passe quando solicitado.

## Compilar a partir do código-fonte

```bash
# Compilar a biblioteca criptográfica estática em Rust (OPAQUE / Nostr)
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Executar os testes no workspace e no módulo proxy
go test -race ./...
go test -C pkg/proxy -race ./...

# Compilar a aplicação desktop
go build -trimpath ./cmd/letsassist
```

Os scripts de empacotamento para cada plataforma encontram-se em `scripts/`:

- **macOS Universal (`.app` e `.dmg`, macOS 13.0+):** `scripts/build-macos-preview.sh` e `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` e `arm64`, Wayland e X11):** `scripts/build-linux-all.sh` e `scripts/package-linux-deb.py`
- **Windows (runtime `x64` e `arm64` e executável portátil único `.exe`):** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1` e `scripts/package-portable.ps1`

## Licença

O LetsAssist é disponibilizado sob a licença [GNU Affero General Public License v3.0](../LICENSE). Os avisos de licenças de terceiros estão listados em [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
