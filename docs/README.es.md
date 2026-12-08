# LetsAssist

<p align="center">
  <a href="../README.md"><kbd>&nbsp;English&nbsp;</kbd></a>
  <a href="README.it.md"><kbd>&nbsp;Italiano&nbsp;</kbd></a>
  <a href="README.de.md"><kbd>&nbsp;Deutsch&nbsp;</kbd></a>
  <kbd>&nbsp;<strong>Español</strong>&nbsp;</kbd>
  <a href="README.fr.md"><kbd>&nbsp;Français&nbsp;</kbd></a>
  <a href="README.pt.md"><kbd>&nbsp;Português&nbsp;</kbd></a>
</p>

LetsAssist es una aplicación de asistencia remota de código abierto escrita en Go con Fyne para Windows (x64 y ARM64), macOS (Universal para Apple Silicon e Intel, macOS 13.0+) y Linux (Ubuntu/Debian amd64 y arm64, Wayland y X11).

## Capturas de pantalla

| Windows | macOS | Linux |
| :---: | :---: | :---: |
| ![Ventana principal de LetsAssist en Windows](screenshots/windows.png) | ![Ventana principal de LetsAssist en macOS](screenshots/macos.png) | ![Ventana principal de LetsAssist en Linux](screenshots/linux.png) |

## Por qué existe LetsAssist

La asistencia remota debería ser fácil de iniciar y sencilla de entender. LetsAssist integra [Tailcat](https://github.com/tailscale/tailcat) directamente en la aplicación para que dos ordenadores puedan conectarse por internet sin abrir puertos en el router, crear cuentas ni gestionar claves API. Primero intenta una conexión directa punto a punto (P2P) y recurre automáticamente a relays DERP cifrados cuando no existe una ruta directa.

En una red local, LetsAssist detecta directamente otros equipos y se conecta mediante QUIC sin necesidad de acceso a internet.

## Gratis, sin suscripción

LetsAssist es gratuito tanto para uso personal como profesional, sin suscripciones, planes de pago ni límites de uso.

Como LetsAssist se apoya en conexiones punto a punto e infraestructura abierta existente en lugar de operar sus propios servidores multimedia centrales, puedes realizar sesiones de soporte sin registrarte ni pagar por puesto.

## Cómo funciona una conexión

Encontrar el otro ordenador, establecer una ruta de red, autenticar la sesión y transportar el vídeo y el control se gestionan en pasos independientes:

- **Descubrimiento ([Nostr](https://github.com/nostr-protocol/nostr), con [MQTT](https://mqtt.org/) sobre WSS como respaldo):** Ayuda a ambas aplicaciones a encontrarse e intercambiar detalles temporales de conexión por WebSockets (TLS), incluso a través de proxies HTTP/HTTPS, SOCKS5 y PAC/WPAD. Por defecto utiliza relays públicos de Nostr y brokers MQTT sobre WSS integrados, y se pueden añadir relays personalizados en Configuración. Los mensajes de señalización están firmados y cifrados de extremo a extremo con XChaCha20-Poly1305. Las actualizaciones de pantalla y los archivos nunca viajan por este canal.
- **Ruta de red ([Tailcat](https://github.com/tailscale/tailcat)):** Crea un túnel WireGuard temporal entre ambos ordenadores, usando una ruta directa punto a punto siempre que sea posible y recurriendo a relays DERP cifrados detrás de NAT estrictos o proxies corporativos.
- **Transporte de la sesión (QUIC con TLS 1.3):** Transmite el vídeo de la pantalla, la entrada de teclado y ratón, las actualizaciones del cursor, el texto del portapapeles y las transferencias de archivos sobre una conexión QUIC cifrada, tanto en LAN como por internet.
- **Autenticación por contraseña (OPAQUE, RFC 9807):** Verifica la contraseña de un solo uso mediante un intercambio mutuo de claves autenticado por contraseña vinculado a la sesión TLS antes de abrir cualquier canal de pantalla, entrada, portapapeles o archivos.

## Qué puedes hacer con LetsAssist

- **Compartir pantalla y dar control remoto.** Resuelve incidencias, cambia ajustes o guía a otra persona con vídeo H.264 y HEVC acelerado por hardware y calidad adaptativa, además de un respaldo por software cuando la codificación por hardware no está disponible.
- **Mantener el control de tu sesión.** Quien recibe ayuda ve un borde claro y un indicador de estado mientras comparte su pantalla, conserva prioridad automática al mover su ratón físico y puede finalizar la sesión localmente en cualquier momento pulsando `Escape`.
- **Enviar y recibir archivos.** Transfiere uno o varios archivos en cualquier dirección y sigue el progreso desde la ventana Transferencia de archivos.
- **Copiar y pegar texto.** Comparte enlaces, comandos o notas breves mediante la sincronización del portapapeles de texto plano.
- **Ajustar la vista remota.** Cambia a pantalla completa, ajusta la escala y la calidad de vídeo, abre el Monitor de sesión para revisar las estadísticas de conexión y utiliza la interfaz en English, Italiano, Deutsch, Español, Français o Português.

## Iniciar una sesión

1. Abre LetsAssist en ambos ordenadores. Ninguna de las dos personas necesita una cuenta ni un token.
2. Pide a quien recibe ayuda que comparta en privado su **ID de LetsAssist de 12 dígitos** y su **contraseña de un solo uso**.
3. En el ordenador que ofrece asistencia, introduce el ID y luego la contraseña cuando se solicite.

## Compilar desde el código fuente

```bash
# Compila la biblioteca criptográfica estática en Rust (OPAQUE / Nostr)
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Ejecuta las pruebas en el workspace y en el módulo proxy
go test -race ./...
go test -C pkg/proxy -race ./...

# Compila la aplicación de escritorio
go build -trimpath ./cmd/letsassist
```

Los scripts de empaquetado para cada plataforma se encuentran en `scripts/`:

- **macOS Universal (`.app` y `.dmg`, macOS 13.0+):** `scripts/build-macos-preview.sh` y `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` y `arm64`, Wayland y X11):** `scripts/build-linux-all.sh` y `scripts/package-linux-deb.py`
- **Windows (runtime `x64` y `arm64` y ejecutable portátil en un solo archivo `.exe`):** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1` y `scripts/package-portable.ps1`

## Licencia

LetsAssist se distribuye bajo la licencia [GNU Affero General Public License v3.0](../LICENSE). Los avisos de licencias de terceros figuran en [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
