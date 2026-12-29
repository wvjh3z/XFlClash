# Crisp 3.0.0 compatibility source

Source: https://pub.dev/packages/crisp_chat/versions/3.0.0
Archive SHA-256: `e21e3b115151f3bc43515910ebc4d376bcd5d5b9e406fe528d765f87336643c7`.
Original MIT license is retained in LICENSE. Only runtime source/metadata is vendored; examples and upstream development files are omitted.

The vendored Flutter package remains 3.0.0. Android uses `im.crisp:crisp-sdk:3.0.2`, minSdk 24, and `android/src/xb/java` exclusively. The original 2.x Java files in `android/src/main/java` remain for provenance and are excluded by Gradle. Do not combine the two source sets. iOS is unchanged. Desktop uses `desktop_webview_window` 0.4.0 and the application's own `CrispChatDriver`.

The Android bridge implements the application's support flow only. It preheats WebView on the foreground idle queue. An explicit tap starts a private `ComponentActivity` with a `CrispChatboxView`; only an ephemeral request ID travels in the intent. `CrispSessionController` receives a single merged data map and deduplicates pending writes. The plugin stores a local owner digest and a random nonce. A per-installation Android Keystore key derives the continuity ID from that nonce. Account changes and logout retire the nonce. A 2.x anonymous conversation is not automatically claimed by the next account. No Firebase integration, calling or recording permissions are enabled.

Upgrade procedure: compare a new upstream release, rerun mobile integrity and client lifecycle/navigation tests, then remove this compatibility source only when upstream accepts desktop_webview_window 0.4.0 and implements its new interfaces. Do not replace the shared Pub cache or change mobile SDK versions without a separately reviewed compatibility update.

`upstream-mobile-sha256.json` retains the originating hashes. `android-bridge-sha256.json` pins the five reviewed Android overrides/additions. Update only reviewed entries after a bridge change. Run `python3 -B tool/crisp_resource_inventory.py <official-3.0.2.aar>` from the client root to reproduce the pinned resource and WebView bundle contract. Run `python3 -B -m unittest tool.test.crisp_desktop_compat_test tool.test.android_release_contract_test` and the real AAPT fixture with `CRISP_SDK_AAR` set. See the project runbook for device checks.
