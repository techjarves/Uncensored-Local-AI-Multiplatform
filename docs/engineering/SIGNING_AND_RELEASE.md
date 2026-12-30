# OwnMind — Signing, CI/CD & Release Runbook

## Current Release Status
- **Production Signing Secrets:** **BLOCKED** — zero GitHub Actions secrets configured on `argamerzz9582-debug/OwnMind`, and no owner-backed secure keystore storage exists in this ephemeral VM.
- **Local APK Smoke Build:** **BLOCKED** — `repo.maven.apache.org` returned **HTTP 429 Too Many Requests** to this VM's shared egress IP while resolving `org.jetbrains.kotlin:kotlin-stdlib:2.0.21` and `kotlin-gradle-plugin:2.2.20`.
- **Android Device / Emulator:** **NONE** attached (`adb devices -l` empty).
- **GitHub Release:** **NOT PUBLISHED** (must not publish an unsigned/debug-signed or unverified APK).

## Update Continuity Warning
Changing the signing identity from the previous upstream release (`techjarves/Uncensored-Local-AI-Multiplatform`) breaks in-place Android upgrades. Users will need to uninstall the old APK and install the new signed build (or preserve the original upstream keystore if owned).

## Owner Steps to Enable Production Signing & Release
1. Generate a production keystore **locally on a trusted machine** (never in a repo or ephemeral cloud VM):
   ```bash
   keytool -genkeypair -v -keystore ownmind-release.jks -alias ownmind \
     -keyalg RSA -keysize 4096 -validity 10000
   ```
2. Back up `ownmind-release.jks` and passwords in an encrypted password manager / vault.
3. Add these **GitHub Actions Repository Secrets** (`Settings → Secrets and variables → Actions`):
   - `ANDROID_KEYSTORE_BASE64` (`base64 -w0 ownmind-release.jks`)
   - `ANDROID_KEYSTORE_PASSWORD`
   - `ANDROID_KEY_ALIAS` (`ownmind`)
   - `ANDROID_KEY_PASSWORD`
4. Push `feat/audit-fixes-edge-engine` → open PR → verify CI `verify` job passes → merge when authorized → run workflow on `main` (or tag `v2.1.0`).
5. CI will decode the temporary keystore to `$RUNNER_TEMP`, build `app-release.apk`, run `apksigner verify --print-certs`, emit `app-release.apk.sha256`, shred/delete the temp keystore (`if: always()`), and upload `ownmind-arm64-v8a-release-signed`.
6. Record the SHA-256 certificate fingerprint from `apksigner` output in the GitHub Release notes.
