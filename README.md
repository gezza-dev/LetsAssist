# LetsAssist

LetsAssist is an open-source remote assistance app for Windows, macOS and Linux. It lets you see another person’s screen, control their computer when needed, and exchange files during a support session. Both people use the same app, even when their computers run different operating systems.

## Why LetsAssist exists

LetsAssist was built around a deliberate choice: **focus on remote assistance and let NetBird handle the underlying network**. NetBird works out how to reach the other computer, tries a direct peer-to-peer connection, and automatically relays encrypted traffic when a direct route is unavailable. It creates a private network path without asking either person to open ports on their router. The computers join that network as temporary peers for the session and are removed when it ends.

This lets the project concentrate on making remote assistance easier to use without having to build its own NAT traversal system, deploy connection servers, or operate a worldwide relay network.

## Free to use, without a LetsAssist subscription

**LetsAssist is free for personal and professional use. The app has no subscription, paid tier, or usage cap.**

Many commercial remote assistance tools offer free access with conditions. For example, [AnyDesk](https://anydesk.com/en/professional-use) and [TeamViewer](https://www.teamviewer.com/en-us/global/support/knowledge-base/teamviewer-classic/licensing/personal-use/commercial-use-suspected/) offer free personal use but require a paid license for professional or commercial use.

Connectivity also has an operating cost. Tools built on WebRTC commonly use STUN to discover possible routes and TURN to relay traffic when a direct connection is unavailable. When a session is relayed, the screen stream and other session data pass through that infrastructure, consuming bandwidth for as long as the session runs. [WebRTC documentation](https://webrtc.org/getting-started/turn-server)

LetsAssist avoids running its own central connection servers and media relays by using existing services for internet connectivity. Those external services, including NetBird, have their own plans and terms. For a direct session on a local network, LetsAssist can work without internet access.

## How a connection works

Finding the other computer, establishing a network path, and carrying the session are separate jobs:

- **[Nostr](https://github.com/nostr-protocol/nostr), with [ntfy](https://ntfy.sh/) as a fallback, helps the apps find each other.** The apps use this channel to request and negotiate a support session. Screen updates and files do not travel over this channel.
- **NetBird establishes the private network path.** It tries a direct connection first and relays encrypted traffic when needed.
- **QUIC carries the session with TLS 1.3 encryption.** Screen updates, keyboard and mouse input, clipboard data, and file transfers are encrypted between the two computers whether the connection runs directly over a LAN or through NetBird, including when NetBird uses a relay.

LetsAssist connects to the default Nostr relays over secure WebSockets (WSS) and to ntfy over HTTPS. On both services, LetsAssist signs its signaling messages and uses **XChaCha20-Poly1305** to encrypt sensitive payloads end to end after authenticating the peers. The relays can still see routing metadata. Custom Nostr relays configured with plain `ws://` do not provide transport encryption; LetsAssist's payload encryption still applies.

LetsAssist uses MsQuic for transport. QUIC encrypts the connection and carries the session data, but it does not by itself make computers behind symmetric NAT, double NAT, or CGNAT reachable. NetBird handles that part so LetsAssist can focus on the support session.

## What you can do with LetsAssist

- **Share a screen and give remote control.** Troubleshoot a problem, change a setting, or walk someone through a task. If the computer has multiple displays, the person sharing can choose which one to show.
- **Stay in control of your session.** The person receiving help can see when their screen is being shared and can pause or end the session locally.
- **Send and receive files.** Select multiple files, copy them in either direction, and follow their progress in the file transfer window.
- **Copy and paste text.** Share a link, a command, or a short note through the clipboard.
- **Adjust the remote view.** Switch to full screen, choose a video quality setting, or open the Session monitor to see how the connection is performing.

## One-time setup for the person providing help

**Only the person providing help needs a NetBird account for sessions over the internet. The person receiving help does not need an account, a token, or a setup key.**

On the computer you use to provide help:

1. Create a free [NetBird account](https://docs.netbird.io/get-started).
2. In the NetBird dashboard, create either a [**Personal Access Token**](https://docs.netbird.io/manage/public-api#creating-an-access-token) or a [**Setup Key**](https://docs.netbird.io/manage/peers/register-machines-using-setup-keys#create-setup-key). You only need one.
3. In LetsAssist, open **Settings → Network**, choose the matching authentication method, and save the credential. LetsAssist remembers it for future sessions, so you don’t have to enter it each time.

The person receiving help simply opens LetsAssist and shares their **LetsAssist ID** and **one-time password** privately. The NetBird credential stays on the helper’s computer.

**For a direct session on the same local network, neither person needs to configure NetBird.**

## Start a session

1. Open the same version of LetsAssist on both computers.
2. Ask the person receiving help to share their **LetsAssist ID** and **one-time password** privately.
3. On the computer providing help, enter the ID and then the password when prompted.

For platform requirements, see the [macOS compatibility notes](docs/macos-compatibility.md) and the [Linux guide](docs/linux-porting.md).

LetsAssist is licensed under the [GNU Affero General Public License v3.0](LICENSE).
