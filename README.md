<div align="center">

<img src="dist/icon-192.png" width="112" alt="CassetteDrop logo" />

# CassetteDrop

### Files move. Barriers don’t.

**Free, open-source, privacy-first file transfer for Windows and Android.**

[![Live app](https://img.shields.io/badge/OPEN%20CASSETTEDROP-0B1525?style=for-the-badge&logo=vercel&logoColor=9cefe4)](https://cassettedrop.vercel.app/)
[![MIT License](https://img.shields.io/badge/LICENSE-MIT-9cefe4?style=for-the-badge)](LICENSE)
[![Windows preview](https://img.shields.io/badge/WINDOWS%20PREVIEW-0.1.3-f2cd87?style=for-the-badge)](https://github.com/bsgautam/cassettedrop/releases/tag/native-windows-preview-v0.1.3)
[![Android preview](https://img.shields.io/badge/ANDROID%20PREVIEW-0.1.1-f2cd87?style=for-the-badge)](https://github.com/bsgautam/cassettedrop/releases/tag/native-preview-v0.1.1)
[![Web beta](https://img.shields.io/badge/WEB%20BETA-0.1.4-9cefe4?style=for-the-badge)](https://cassettedrop.vercel.app/app/)

</div>

## Preview

[View the current CassetteDrop landing page](https://cassettedrop.vercel.app/).

## Built with

![HTML5](https://img.shields.io/badge/HTML5-E34F26?style=flat-square&logo=html5&logoColor=white)
![CSS3](https://img.shields.io/badge/CSS3-1572B6?style=flat-square&logo=css3&logoColor=white)
![JavaScript](https://img.shields.io/badge/JavaScript-F7DF1E?style=flat-square&logo=javascript&logoColor=black)
![WebRTC](https://img.shields.io/badge/WebRTC-333333?style=flat-square&logo=webrtc&logoColor=white)
![Web Crypto](https://img.shields.io/badge/Web_Crypto-SHA--256-2f8f84?style=flat-square)
![PWA](https://img.shields.io/badge/PWA-5A0FC8?style=flat-square&logo=pwa&logoColor=white)
![Vercel](https://img.shields.io/badge/Vercel-000000?style=flat-square&logo=vercel&logoColor=white)
![NSIS](https://img.shields.io/badge/NSIS-Windows%20installer-0078D4?style=flat-square&logo=windows&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-Native-02569B?style=flat-square&logo=flutter&logoColor=white)
![Android](https://img.shields.io/badge/Android-ARM64-3DDC84?style=flat-square&logo=android&logoColor=black)

## Download

CassetteDrop's native previews are built with Flutter: Windows v0.1.3 and Android v0.1.1. These are standalone apps, not browser launchers. The Windows-only update corrects Quick Pair's WebRTC offer negotiation to request data-only sessions explicitly, while retaining the compact interface, clear connection errors, manual fallback, and a resizable window with a default visible footprint of 1170 × 764 pixels (clamped to the available work area). Android v0.1.1 is unchanged; existing Android users do not need to reinstall for this Windows update. Manual native QR scanning has been confirmed on actual devices; full native transfer and physical-device Quick Pair remain unverified. The browser transfer workspace remains available separately.

| Platform | Package |
| :-- | :-- |
| Windows x64 v0.1.3 | [Native setup ZIP](https://github.com/bsgautam/cassettedrop/releases/download/native-windows-preview-v0.1.3/CassetteDrop-Native-Windows-x64-Setup.zip) — extract and run the unsigned installer; SmartScreen may warn |
| Android ARM64 v0.1.1 | [Native preview APK](https://github.com/bsgautam/cassettedrop/releases/download/native-preview-v0.1.1/CassetteDrop-Flutter-Android-arm64.apk) — test-signed, Android 8+ |
| Web browser | [Open CassetteDrop](https://cassettedrop.vercel.app/app/) |
| Windows release notes & checksums | [Windows v0.1.3](https://github.com/bsgautam/cassettedrop/releases/tag/native-windows-preview-v0.1.3) |
| Android release notes & checksums | [Android v0.1.1](https://github.com/bsgautam/cassettedrop/releases/tag/native-preview-v0.1.1) |

## Start sharing

### One-scan native pairing (Windows → Android)

1. Open CassetteDrop on Windows and Android. Connect both devices to the same private IPv4 /24 network, usually the same Wi-Fi/router. A guest network with device isolation may not work.
2. Create a short pairing QR on Windows, then scan it with CassetteDrop on Android. If Windows Firewall requests network access, allow private networks only; do not disable the firewall.
3. Review and accept the connection in the apps. Pairing exchanges encrypted, authenticated handshake data locally; no cloud pairing or file relay is involved.

This is a preview feature. The local protocol security fixture passed 43 assertions; physical Windows-to-Android Quick Pair and full native transfer still need real-device testing. Manual native QR scanning has been physically confirmed. If short QR pairing cannot connect, use the two-way manual QR/clipboard flow below.

### Manual pairing fallback (native or web)

Open the installed native app or the [browser transfer workspace](https://cassettedrop.vercel.app/app/) on two devices. Pairing uses a manual invite/answer exchange. Create an invite and share its QR or copy its pairing link. On the receiving device, import the invite, confirm it and generate an answer. Send the answer back to the first device using supported QR scanning or the clipboard, then connect. Compare the matching pairing fingerprint before sending. Choose a file, review the receiver's accept/decline prompt (or opt in to trusted-session auto-save), then check the transfer verification status. QR encode/decode and pairing compression run locally; no QR API or signaling server is used.

The app does not upload your files to a file server. WebRTC's ordered, encrypted data channel handles transport. Pairing codes include temporary SDP/ICE information, so send them over a trusted channel, not publicly. Public STUN is used to attempt direct connectivity; no TURN relay, tracking, file storage, subscription or billing is configured. Same Wi-Fi is recommended. NAT/firewalls may prevent remote connections. Device names are user labels, not authenticated accounts.

## Install and limits

- Windows: download the native setup ZIP, extract it and run the unsigned installer. The native app does not require a browser. Windows x64 only in this preview. A desktop shortcut is optional; the updated resizable desktop window defaults to a 1170 × 764 physical-pixel visible footprint, clamped to the available work area.
- Android: open the test-signed ARM64 APK on Android 8 or newer. Your device may ask for permission to install an app from this source. Transfer notifications can be enabled on Android where permission is available. No reinstall is needed if Android v0.1.1 is already installed; only older test-signed previews may need replacement. This preview is not a Play Store release.
- Web alternative: the browser workspace remains at https://cassettedrop.vercel.app/app/. Browser install and transfer behavior depend on the browser and OS.
- Keep both apps open. Background receiving is not guaranteed.
- Browser memory receiver has a 128 MiB cap. Supported desktop Chrome/Edge may stream directly to a user-selected writable file; storage, OS and connection constraints still apply. One file at a time; interrupted transfers restart, not resume.
- Speed is measured from bytes acknowledged by the receiver, not a simulated speed indicator. There is no universal throughput guarantee.
- Treat files only from trusted peers. File names are sanitized, explicit acceptance is required, and a chained SHA-256 digest from sender and receiver must match.

## Technical architecture

Native Flutter clients and a separate static HTML/CSS/JS browser app deployed on Vercel Hobby. The transfer protocol uses an encrypted WebRTC data channel and SHA-256 integrity checks; the browser app also supports optional File System Access API. 64 KiB chunks with a 1 MiB acknowledgement window and sender queue backpressure; ordered transfer and final integrity acknowledgment. No network relay. Motion honors reduced-motion settings.

`dist/` is the web app; `packages/` contains historical browser launcher source. The native Flutter source is available in the release-linked source tree. To run locally for development use `python3 -m http.server --directory dist 8771`; secure contexts (HTTPS or localhost) are required.

**Beta verification:** desktop/mobile layouts, source validation, native package hashes, and transfer protocol tests are checked separately. An in-process 16 MiB + 17-byte transfer using the actual file protocol passed byte-for-byte SHA-256 comparison, rejection, filename sanitization and cancellation; this is not an ICE/WebRTC network test. Cloud-browser networking can prevent ICE candidate collection; actual physical-device and remote-network compatibility need testing. The Windows and Android native preview builds have passed compilation and automated protocol tests; the new local one-scan pairing security fixture passed 43 assertions. Manual native QR scanning has been physically confirmed. Quick Pair and full native transfer on physical devices remain unverified.

MIT License. © 2026 Bhopendra Singh Gautam.
