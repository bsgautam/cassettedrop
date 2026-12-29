# CassetteDrop

**Files move. Barriers don't.** CassetteDrop is a privacy-first beta for direct file transfers between browsers, with an original cassette-inspired interface with animated tape spools.

## Start sharing

Open https://cassettedrop.bsgautam.chatgpt.site/ on two devices. On one, create an invite and privately share the generated link with the other. On the other device, generate an answer and return it to the original inviting device. Compare the matching pairing fingerprint before sending. Choose a file; the receiver explicitly accepts or declines. Save the file and check the verification status.

The app does not upload your files to a file server. WebRTC's ordered, encrypted data channel handles transport. Pairing codes include temporary SDP/ICE information, so send them over a trusted channel, not publicly. Public STUN is used to attempt direct connectivity; no TURN relay, tracking, file storage, subscription or billing is configured. Same Wi-Fi is recommended. NAT/firewalls may prevent remote connections. Device names are user labels, not authenticated accounts.

## Install and limits

- Windows: download the setup ZIP from the website, extract and run the unsigned per-user installer; no admin required. It opens the web transfer app using Chrome or Edge app mode. Alternatively install from Edge/Chrome directly.
- Android: Chrome menu → Install app/Add to Home screen. The optional test-signed Android companion APK (Android 8+) opens the website; it is not a native transfer engine.
- iOS/iPadOS: Safari Share → Add to Home Screen. No native signed App Store build is included.
- All platforms: keep both apps open. Native background receiving is not guaranteed. Notifications depend on browser and OS permissions.
- Browser memory receiver has a 128 MiB cap. Supported desktop Chrome/Edge may stream directly to a user-selected writable file; storage, OS and connection constraints still apply. One file at a time; interrupted transfers restart, not resume.
- Speed is measured from bytes acknowledged by the receiver, not a simulated speed indicator. There is no universal throughput guarantee.
- Treat files only from trusted peers. File names are sanitized, explicit acceptance is required, and a chained SHA-256 digest from sender and receiver must match.

## Technical architecture

No server dependencies: static HTML/CSS/JS, installable browser PWA, WebRTC, Web Crypto, and optional File System Access API. 64 KiB chunks with a 1 MiB acknowledgement window and sender queue backpressure; ordered transfer and final integrity acknowledgment. No network relay. Motion honors reduced-motion settings.

`dist/` is the web app; `packages/` contains browser launcher source. To run locally for development use `python3 -m http.server --directory dist 8771`; secure contexts (HTTPS or localhost) are required.

**Beta verification:** desktop/mobile layouts, source validation, launcher package hashes, and transfer protocol tests are checked separately. An in-process 16 MiB + 17-byte transfer using the actual file protocol passed byte-for-byte SHA-256 comparison, rejection, filename sanitization and cancellation; this is not an ICE/WebRTC network test. Cloud-browser networking can prevent ICE candidate collection; actual physical-device and remote-network compatibility need testing. This project does not claim a verified native Android or iOS file engine.

MIT License. © 2026 Bhupendra Singh Gautam.
