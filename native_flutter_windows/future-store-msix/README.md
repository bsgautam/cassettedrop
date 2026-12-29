# Future Microsoft Store MSIX packaging (staging only)

**Status: isolated Store variant and packaging template staged. Not packaged, signed, installed, certified, submitted, listed, or approved. No account, reservation, external provider, billing, or legal terms accepted.** Public Windows NSIS/portable and Android APK releases remain unchanged.

## Staged files

- AppxManifest.template.xml: Windows.Desktop, x64, native CassetteDrop.exe, uap10:RuntimeBehavior packagedClassicApp, TrustLevel mediumIL, rescap runFullTrust. Exact Partner Center identity/product values intentionally absent.
- build-store-msix.ps1: validates an already verified Store-specific native Flutter payload and exact owner-provided identity/version; creates genuine transparent icon PNGs from the existing approved dist/icon-512.png (Git blob 64424cec56194c66fb662960540ce6d344b8f0d7); uses installed official Windows SDK MakeAppx with normal validation; produces only an explicitly named unsigned staging MSIX and SHA-256. No signing, certificate, installation or submission.
- StoreBuildEvidence.example.json: intentionally incomplete placeholder schema, not valid evidence. Real reviewed CI generates evidence only after Store-specific gates pass. Do not edit proof booleans by hand to bypass those gates.

Base accepted native Windows source: `9d311d1e1c60e5476214be807c57e778dbd48434` (Windows 0.1.9). The Store variant changes only the distribution-specific updater boundary and related privacy wording; transfer, Mini Mode, theme, save-folder and remembered-device logic remain intact. The separate website/owner build is unchanged.

## Store-specific native variant

`lib/store_build.dart` defines a compile-time flag, false by default. When true, Home does not mount the standalone EXE/ZIP updater; UpdateBanner also disables its own startup/lifecycle/check/download triggers; direct updater network and file-sink entrypoints return no update or fail closed before I/O. Store manages app updates. Credits privacy wording reflects this behavior.

Production Store target:

    flutter build windows --release --target lib/main.dart --dart-define=CASSETTEDROP_STORE_BUILD=true

Test the standalone default and Store-specific behavior independently:

    flutter test
    flutter test --dart-define=CASSETTEDROP_STORE_BUILD=true test/store_update_policy_test.dart

The Store-specific test exercises actual Home on Windows, widget startup/foreground and busy changes, and injected HTTP/file-stream sentinels to verify no updater I/O. This source stage has not run those tests or produced a native Store artifact. Do not package the ordinary updater-enabled binary or a diagnostic target. Real Store AOT output, actual WebRTC data-only/bytes gates, absence of updater UI and network requests on startup/foreground, and clean packaged runtime tests are mandatory. Inspect AOT endpoint strings only as supplemental evidence.

The separate Store build path must produce exact relative payload inventory, sizes and lower-case SHA-256; reviewed source SHA; tested Windows build; package version; and proof flags only from real tests. Keep evidence outside payload. Include exact resolved notices/license and reviewed native dependencies. Use the actual retail x64 Microsoft VCLibs Desktop framework identity from official SDK and declare the matching required dependency in the manifest rather than copying unreviewed CRT DLLs into the package. The Store package gate and evidence schema must be updated together before packaging; never substitute invented framework identity, certificate or missing runtime component.

## Exact owner inputs

Actual Partner Center Product identity: Identity Name, Publisher distinguished name, Publisher display name, reserved app display name, increasing four-part package version (last component zero for Store submission). Do not derive certificate identity from visible author name. Native release version and MSIX package version are distinct. Also supply reviewed Store source commit, runtime-validated Windows OS version (MaxVersionTested), official locally installed SDK MakeAppx, audited payload/evidence, fresh output directory. Script requires explicit confirmation switch, fails closed without prerequisites. Proposed min Windows 10 2004 for uap10 schema; actual compatibility must be tested.

Command shape, not executable substitutes for missing identity:
    .\build-store-msix.ps1 -IdentityName $reservedName -Publisher $reservedPublisher -PublisherDisplayName $reservedPublisherDisplayName -DisplayName $reservedDisplayName -Version $approvedPackageVersion -MaxVersionTested $actualTestedWindowsVersion -ExpectedSourceCommit $reviewedStoreCommit -VerifiedPayloadDirectory $verifiedStorePayload -StoreBuildEvidence $actualCiEvidenceJson -MakeAppxPath $installedSdkMakeAppx -OutputDirectory $freshStagingFolder -ConfirmPartnerCenterIdentity

## Capabilities and privacy

Full-trust medium-integrity packaged classic desktop app, not administrator or AppContainer. Ordinary native sockets and file picker use OS user permissions/firewall; don't declare AppContainer internetClient/privateNetworkClientServer merely for ordinary full-trust network access. The Store app uses local LAN and legacy manual WebRTC Google STUN (service may see network IP/metadata); no TURN relay/own cloud transfer files. Explain restricted runFullTrust need for native Flutter/Win32/file picker/WebRTC/local-LAN host in Partner Center. No unnecessary camera, microphone, broad file-system or administrator capability. No universal background/remote-network promise.

Store requires a privacy policy even for Win32. Review actual dependency/network behavior: local device/peer labels, history/settings, remembered credentials in platform secure storage if enabled in reviewed build, user-selected files, save locations, necessary local transport/STUN metadata and optional permissions. Do not claim absolute no tracking/telemetry without evidence. Privacy policy, screenshots, rating, listing, pricing/regions and legal terms need owner review before authorized actual submission.

## Future verification gate

1. Genuine PNG original logo assets (50x50 StoreLogo, 44x44, 150x150, scales and targetsize variants). No gray screenshot/redraw.
2. MakeAppx default semantic validation (no /nv), inspect manifest/blockmap/inventory/checksum. File is unsigned staging only, not an externally installable signed package. Microsoft handles Store signing after accepted submission. Never add unsigned-sideload Publisher marker to official Store identity, generate or install a self-signed root, or claim signed/certified.
3. Authorized disposable Windows runtime with proper test signing approved separately: installation, Start icon, first launch, file picker/save, firewall/private network, secure QR/remembered pairing, real two-device file hashes/cancellation, local key/history data and actual updater absence, updates/uninstall. Windows App Certification Kit is currently deprecated/no longer maintained; optionally use available local WACK, but actual Partner Center validation and certification remain mandatory. No guarantee.
4. Store and existing unpackaged app have different identity and data/registry virtualization/key-storage behavior; may coexist. Verify path_provider support/temp paths are per-user writable (not install directory), Win32 receive folder registry is persistent in the package context, secure-storage encrypted key/data lifecycle and remembered peer after app restart/upgrade, Downloads and selected writable local folders, Windows firewall/private LAN discovery and native WebRTC socket access. Do not assume existing unpackaged keys or registry are visible. Do not silently uninstall/overwrite/migrate private content or remembered keys. Require user consent to export/import history and files; re-pair if secrets unavailable. Verify fresh install, Store package upgrade, uninstall and coexistence. No automatic data migration promise.
5. Before actual upload, separate authorization and review of account, listing, identity, privacy policy, runFullTrust rationale, screenshots, age rating/content, price/regions, legal terms. No auto-reservation or submission.

Official references (verify current requirements before real submission):
https://learn.microsoft.com/en-us/windows/msix/desktop/desktop-to-uwp-manual-conversion
https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/package-identity-overview
https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements
https://learn.microsoft.com/en-us/windows/apps/publish/store-readiness-checklist
https://learn.microsoft.com/en-us/windows/msix/msix-container
https://learn.microsoft.com/en-us/windows/uwp/networking/networking-basics
https://learn.microsoft.com/en-us/windows/msix/package/create-app-package-with-makeappx-tool
https://learn.microsoft.com/en-us/windows/apps/design/style/iconography/app-icon-construction
https://learn.microsoft.com/en-us/windows/uwp/porting/desktop-to-uwp-behind-the-scenes
https://learn.microsoft.com/en-us/windows/msix/package/packaging-uwp-apps

**No native Store build, packaging tool or Store account invoked for this stage.** Actual Windows MakeAppx/runtime checks and Store CI integration remain pending.
