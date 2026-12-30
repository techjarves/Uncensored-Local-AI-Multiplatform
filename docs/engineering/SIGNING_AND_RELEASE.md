# OwnMind — Signing, CI/CD & Release Runbook

## Current Release Status (`v2.1.0`)
- **Production Signing Secrets:** **CONFIGURED** on `argamerzz9582-debug/OwnMind` (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`). Never commit keystores or print secret values.
- **CI Build & Verification:** **PASS** — GitHub Actions run [`52804637003`](https://github.com/argamerzz9582-debug/OwnMind/actions/runs/52804637003) on tag `v2.1.0` (`18be714a84aa510471a16b44a3a611a7d0e3f018`, `feat/audit-fixes-edge-engine`):
  - `Analyze & Test`: **PASS** (1m50s)
  - `Build Signed Android APK (arm64-v8a)`: **PASS** (4m58s) — keystore decoded to `$RUNNER_TEMP`, signed, verified, shredded/deleted (`if: always()`), and artifact uploaded.
  - `Publish GitHub Release`: **PASS** (16s) — verified checksum/signature and published `v2.1.0` directly from GitHub Actions.
- **CI Toolchain Alignment:**
  - `.github/workflows/build-apk.yml` is pinned to **Flutter `3.44.6`** (Dart `3.12.2`), matching Gradle `8.14.0`, AGP `8.11.1`, and KGP `2.2.20` without bypassing dependency validation (Flutter `3.50.0` requires Gradle `9.3.1` / AGP `9.1.1`, which breaks AGP 8 plugins such as `flutter_foreground_task`, `package_info_plus`, `shared_preferences_android`, `wakelock_plus`, and `disable_battery_optimization`).
  - `android.enableJetifier=true` is kept in `android/gradle.properties` because `disable_battery_optimization 1.1.2` transitively pulls `com.afollestad.material-dialogs:0.9.6.0` (`com.android.support:support-compat:27.0.1`), which otherwise duplicates `androidx.core:core:1.15.0` classes.
- **Published Release Artifact Verification:** **PASS**
  - File: `OwnMind-v2.1.0-arm64-v8a.apk` (`73,360,992` bytes / ~70.0 MiB)
  - SHA-256: `94399393d66b106e4665c0fa070f5af0a5cebd5bb9de10a77f5c6c28a9e8141f`
  - Package: `com.portableai.portable_ai_flutter`, `versionCode=3`, `versionName=2.1.0`, `minSdk=24`, `targetSdk=36`, `compileSdk=36`, label `OwnMind`
  - `apksigner verify --verbose --print-certs`: **Verifies** (APK Signature Scheme v2: `true`, 1 signer)
  - Native libraries: `arm64-v8a` (`libapp.so`, `libflutter.so`, `libllama.so`, `libllamadart.so`, `libmtmd.so`, `libggml.so`, `libggml-base.so`, `libggml-opencl.so`, `libggml-vulkan.so`, and ARMv8.0–ARMv9.2 CPU backends).
- **Android Device / Emulator Runtime Test:** **NOT EXECUTED** (`adb devices -l` empty in CI/VM environment).
- **GitHub Release:** **PUBLISHED** as tag `v2.1.0` (`OwnMind v2.1.0 — Edge Engine Update`) — https://github.com/argamerzz9582-debug/OwnMind/releases/tag/v2.1.0

## Signing Certificate Public Identity
- **DN:** `CN=OwnMind, OU=Mobile, O=OwnMind, L=IN, ST=IN, C=IN`
- **Key:** RSA 4096-bit (PKCS12 keystore, alias `ownmind`, valid until May 17, 2054)
- **SHA-256 Fingerprint:** `B6:85:B0:C3:B1:B0:16:D2:06:15:EB:1F:30:2C:4D:20:69:3C:6C:2C:67:A9:B6:68:D5:92:F8:58:DA:EE:E3:EF`
- **SHA-1 Fingerprint:** `3B:7C:38:A1:CD:92:46:AC:8D:31:2C:7D:29:12:64:FE:E6:74:95:8B`

## Update Continuity & Key Backup Warning
- Changing the signing identity from the previous upstream release (`techjarves/Uncensored-Local-AI-Multiplatform`) breaks in-place Android upgrades. Users coming from the upstream APK must uninstall the old build first (exporting/saving any local data they care about) before installing this signed build.
- **Back up the private keystore (`ownmind-release.jks`) and its password immediately** in an encrypted password manager / offline vault. If lost, future updates cannot be installed in-place over `v2.1.0`.

## Verify a Downloaded APK
```bash
sha256sum -c OwnMind-v2.1.0-arm64-v8a.apk.sha256
apksigner verify --verbose --print-certs OwnMind-v2.1.0-arm64-v8a.apk
```
Confirm the signer SHA-256 digest equals:
`b685b0c3b1b016d20615eb1f302c4d20693c6c2c67a9b668d592f858daeee3ef`
