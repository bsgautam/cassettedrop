# CassetteDrop native Flutter Android client

This is a separate native Flutter application, **not a WebView, Trusted Web Activity or external browser launcher**. It uses Flutter widgets and native Android platform channels for file downloads. The Android application ID is `com.cassettedrop.mobile`, separate from the earlier browser-companion package.

## Build

Install the official Flutter stable SDK (3.50.4 tested target), Java 17 or 21, Android SDK platform 36 and Android build tools. Run from this repository:

```sh
flutter doctor -v
bash native_flutter/build-android.sh
```

The script generates a disposable official Flutter Android template, overlays the native UI/protocol code and Android storage host, analyzes and tests Dart source, and builds an ARM64 test APK. It does not touch the Vercel web app or existing Android companion. The artifact is debug-signed for device testing; it is not a Play Store signed production build.

The native file export channel supports Android 10+ MediaStore Downloads/CassetteDrop without broad storage permission. It copies only previously verified files from CassetteDrop's private app cache and never opens an existing output URI or auto-executes a downloaded file. Android 8/9 keep verified files app-local if shared Downloads export is unavailable. No camera permission is requested until the scanner is opened. Browser/PWA features and this separate Flutter client should be described independently.

File transfer interoperability uses the existing CassetteDrop QR SDP exchange and encrypted WebRTC data channel; confirm matching fingerprints and explicitly accept files unless the receiver opts into trusted session auto-save. Actual physical device validation is required before calling the native client production-ready.

MIT source license; packages are under their respective open-source licenses. No billing-enabled resources or secrets are needed for this Android test APK build.
