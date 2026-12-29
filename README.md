<div align="center">

<img src="dist/icon-192.png" width="112" alt="CassetteDrop logo" />

# CassetteDrop

### Files move. Barriers don’t.

**Free, open-source, privacy-first file transfer across Windows, Android and iOS.**

[![Live app](https://img.shields.io/badge/OPEN%20CASSETTEDROP-0B1525?style=for-the-badge&logo=vercel&logoColor=9cefe4)](https://cassettedrop.vercel.app/)
[![MIT License](https://img.shields.io/badge/LICENSE-MIT-9cefe4?style=for-the-badge)](LICENSE)
[![Version](https://img.shields.io/badge/BETA-0.1.4-f2cd87?style=for-the-badge)](https://cassettedrop.vercel.app/)

</div>

## Preview

Actual CassetteDrop landing page.

[<img src="docs/cassettedrop-hero.jpg" width="100%" alt="CassetteDrop landing page with Start sharing and Get the app buttons" />](https://cassettedrop.vercel.app/)

## Built with

![HTML5](https://img.shields.io/badge/HTML5-E34F26?style=flat-square&logo=html5&logoColor=white)
![CSS3](https://img.shields.io/badge/CSS3-1572B6?style=flat-square&logo=css3&logoColor=white)
![JavaScript](https://img.shields.io/badge/JavaScript-F7DF1E?style=flat-square&logo=javascript&logoColor=black)
![WebRTC](https://img.shields.io/badge/WebRTC-333333?style=flat-square&logo=webrtc&logoColor=white)
![Web Crypto](https://img.shields.io/badge/Web_Crypto-SHA--256-2f8f84?style=flat-square)
![PWA](https://img.shields.io/badge/PWA-5A0FC8?style=flat-square&logo=pwa&logoColor=white)
![Vercel](https://img.shields.io/badge/Vercel-000000?style=flat-square&logo=vercel&logoColor=white)
![NSIS](https://img.shields.io/badge/NSIS-Windows%20installer-0078D4?style=flat-square&logo=windows&logoColor=white)
![Android](https://img.shields.io/badge/Android-Java%20TWA-3DDC84?style=flat-square&logo=android&logoColor=black)

## Download

| Platform | Package |
| :-- | :-- |
| Windows | [Setup ZIP](https://cassettedrop.vercel.app/CassetteDrop-Windows-Setup.zip) — unsigned installer; browser app-mode launcher |
| Android | [Android app APK](https://cassettedrop.vercel.app/CassetteDrop-Android.apk) — test-signed Trusted Web Activity; full-screen after verified domain association |
| iOS & iPadOS | [Open in Safari](https://cassettedrop.vercel.app/app/) → Share → Add to Home Screen |
| Every platform | [Open CassetteDrop](https://cassettedrop.vercel.app/app/) |
| Package checksums | [SHA-256](https://cassettedrop.vercel.app/checksums.txt) |

## Start sharing

Open the dedicated transfer workspace at https://cassettedrop.vercel.app/app/ on two devices. The public landing page at https://cassettedrop.vercel.app/ contains downloads and install instructions only. The dedicated app has Share, History and Settings tabs, QR-based pairing and a viewport-fit desktop layout. The browser-backed launcher packages are unchanged because the stable /app/ route serves the current UI. On the first device, Create invite, then Show QR or copy its link. On the second device, Scan QR, confirm import and Generate answer. Show its answer QR and scan/confirm it on the first device, then Connect. Copy/paste is always available when camera access, QR capacity or image scanning fails. QR encode/decode and optional compression run locally; no QR API or signaling server is used. Compare the matching pairing fingerprint before sending. Choose a file; the receiver explicitly accepts or declines. Save the file and check the verification status.

The app does not upload your files to a file server. WebRTC's ordered, encrypted data channel handles transport. Pairing codes include temporary SDP/ICE information, so send them over a trusted channel, not publicly. Public STUN is used to attempt direct connectivity; no TURN relay, tracking, file storage, subscription or billing is configured. Same Wi-Fi is recommended. NAT/firewalls may prevent remote connections. Device names are user labels, not authenticated accounts.

## Install and limits

- Windows: download the setup ZIP from the website, extract and run the unsigned per-user installer; no admin required. It opens the dedicated /app/ workspace using Chrome or Edge app mode, not the public website. Install the updated setup over the earlier Windows setup to refresh its shortcut. Alternatively install from Edge/Chrome directly.
- Android: Chrome menu → Install app/Add to Home screen. The Android 1.0.2 test APK (Android 8+) uses a Trusted Web Activity with a compatible Chrome provider. It checks Digital Asset Links for the exact domain and signing certificate, then launches the dedicated app full-screen. If verification fails, it shows an in-app retry screen instead of opening an ordinary browser. It is not a separate native transfer engine. The new test certificate requires uninstalling the older companion APK before installing this version. Browser PWA installations are unaffected.
- iOS/iPadOS: Safari Share → Add to Home Screen. No native signed App Store build is included.
- All platforms: keep both apps open. Native background receiving is not guaranteed. Notifications depend on browser and OS permissions.
- Browser memory receiver has a 128 MiB cap. Supported desktop Chrome/Edge may stream directly to a user-selected writable file; storage, OS and connection constraints still apply. One file at a time; interrupted transfers restart, not resume.
- Speed is measured from bytes acknowledged by the receiver, not a simulated speed indicator. There is no universal throughput guarantee.
- Treat files only from trusted peers. File names are sanitized, explicit acceptance is required, and a chained SHA-256 digest from sender and receiver must match.

## Technical architecture

No server dependencies: static HTML/CSS/JS deployed on Vercel Hobby, installable browser PWA, WebRTC, Web Crypto, and optional File System Access API. 64 KiB chunks with a 1 MiB acknowledgement window and sender queue backpressure; ordered transfer and final integrity acknowledgment. No network relay. Motion honors reduced-motion settings.

`dist/` is the web app; `packages/` contains browser launcher source. To run locally for development use `python3 -m http.server --directory dist 8771`; secure contexts (HTTPS or localhost) are required.

**Beta verification:** desktop/mobile layouts, source validation, launcher package hashes, and transfer protocol tests are checked separately. An in-process 16 MiB + 17-byte transfer using the actual file protocol passed byte-for-byte SHA-256 comparison, rejection, filename sanitization and cancellation; this is not an ICE/WebRTC network test. Cloud-browser networking can prevent ICE candidate collection; actual physical-device and remote-network compatibility need testing. This project does not claim a verified native Android or iOS file engine.

MIT License. © 2026 Bhopendra Singh Gautam.
