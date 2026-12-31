# OwnMind — Android Platform & CI Follow-Up Notes

This document tracks platform, security, and CI/CD follow-ups identified in the Wave 2 re-audit that require CI verification, repository-settings changes, or physical-device validation before altering production behavior.

## 1. Replace `disable_battery_optimization 1.1.2` to Drop Jetifier & `jcenter()`
- **Why:** `disable_battery_optimization 1.1.2` transitively pulls `com.afollestad.material-dialogs:0.9.6.0` (`com.android.support:support-compat:27.0.1`), injects deprecated `jcenter()` and `jitpack.io` repositories into `rootProject.allprojects`, targets `compileSdk 31` / `targetSdk 31` with AGP `4.1.0`, merges `oppo.permission.OPPO_COMPONENT_SAFE`, and forces `android.enableJetifier=true` (removed in AGP 9.0).
- **Planned Fix:** Replace the plugin with a small (~20-line) Kotlin `MethodChannel` in `MainActivity.kt` (or a dedicated helper) launching:
  - `Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (with `package:$packageName` URI) for direct exemption requests, falling back to `Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`.
  - `PowerManager.isIgnoringBatteryOptimizations(packageName)` for status checks.
- **Validation Required:** Verify on an Android 12–16 device/emulator and run a clean CI Gradle build with `android.enableJetifier=false` (and without `jcenter()`), confirming no duplicate `androidx.core` classes remain.

## 2. Pin Hugging Face URLs & `sha256` Digests in `assets/models_catalog.json`
- **Why:** All catalog URLs currently point to mutable `/resolve/main/` paths without verified `sha256` digests, so upstream file updates can silently alter downloads or corrupt resumed `.part` files when combined with `Range` requests.
- **Planned Fix:** Pin each Hugging Face URL to an immutable commit SHA (`/resolve/<commit-sha>/...`), compute and populate `sha256` digests for every entry, and verify download resume behavior (`ETag` / `If-Range`) end-to-end.
- **Validation Required:** Fetch each pinned URL header/checksum via network-enabled CI or local runner and run `ModelManager` download/resume/checksum unit tests against real digests.

## 3. Add GitHub Actions `environment: release` Protection Rule
- **Why:** Currently `build-android` can execute on pushes to non-release branches (e.g. `feat/audit-fixes-edge-engine`) with access to repository-level signing secrets. The workflow intentionally does **not** set `environment: release` yet because the GitHub environment does not exist on the repository and referencing a missing environment without protection rules adds confusion (or blocks releases until configured).
- **Planned Fix:**
  1. Create a `release` environment in GitHub repository settings (`Settings -> Environments`).
  2. Configure deployment branch/tag policy (e.g. `main` and `v*` tags only) and optional required reviewers.
  3. Move `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` to environment secrets under `release`.
  4. Add `environment: release` to the signing/release job(s) in `.github/workflows/build-apk.yml` (separating unsigned smoke checks on feature branches from production signing).
- **Validation Required:** Test a dry-run tag push or `workflow_dispatch` after creating the environment and moving secrets.

## 4. Migrate Local API Bearer Token to `flutter_secure_storage`
- **Why:** `localApiAuthToken` is currently persisted in plaintext Hive storage alongside chat data. Even though `android:allowBackup="false"` and `android:dataExtractionRules` block backup and device-to-device transfer on API 24–36, rooted devices or local backup inspection on older tooling benefit from Keystore-backed encryption.
- **Planned Fix:** Move `localApiAuthToken` (and any future secrets) to `flutter_secure_storage` (Android Keystore / EncryptedSharedPreferences or modern Tink-backed storage, macOS Keychain, Linux libsecret), with a one-time migration from Hive that deletes the legacy Hive key.
- **Validation Required:** Verify token migration, persistence across app restarts, and desktop keyring fallbacks (especially headless/no-keyring Linux environments).

## 5. Track Upstream `llamadart` Hook `progress_callback` & SHA-256 Tarball Verification
- **Why:** `llamadart 0.6.10`'s native-assets build hook (`hook/build.dart`) downloads prebuilt native `.tar.gz` bundles without verifying a pinned SHA-256 checksum during CI/local builds. CI now sets `persist-credentials: false` on `actions/checkout` to reduce token exposure while hooks execute, but supply-chain integrity of the downloaded tarball still relies on HTTPS transport and upstream release integrity.
- **Planned Fix:** Track/contribute upstream support in `llamadart` for:
  - Pinned SHA-256 digest verification of downloaded native backend archives before extraction.
  - Optional `progress_callback` / structured logging during hook downloads for better CI diagnostics.
- **Validation Required:** Upgrade `llamadart` once upstream publishes a release with checksum verification, then test `android-arm64` `[cpu, vulkan, opencl]`, `linux-x64`, and `windows-x64` builds in CI.

## 6. Deferred Build-Hardening Checks (Android 15/16)
- **16 KB page alignment (`zipalign -c -P 16`):** CI now checks and logs the result of `zipalign -c -P 16 4` as a non-fatal warning when unsupported or misaligned. Once confirmed green across all bundled `.so` libraries (`llamadart` native backends + Flutter engine), promote it to a hard failure.
- **R8 / `--obfuscate` / `abiFilters` / `cpu_profile: compact`:** Evaluate enabling shrinking/obfuscation with keep rules for FFI/plugins and verifying APK size vs. runtime compatibility on physical `arm64-v8a` devices.
- **AGP 9.0 readiness:** Pin `distributionSha256Sum` in `android/gradle/wrapper/gradle-wrapper.properties`, add `dependencyResolutionManagement` in `android/settings.gradle.kts`, and track Flutter/plugin upgrades that drop `builtInKotlin=false` and `newDsl=false`.
- **Foreground Service `dataSync` timeout (Android 15/16):** `android:stopWithTask="true"` and `RebootReceiver` / `RECEIVE_BOOT_COMPLETED` removal are in place; device testing should verify long-running (>6h) inference/LAN server sessions handle Android 15/16 `Service.onTimeout()` cleanly without leaving stuck wake-lock state.
