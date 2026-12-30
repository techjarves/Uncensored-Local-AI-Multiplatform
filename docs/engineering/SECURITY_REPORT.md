# OwnMind — Security Report

## Summary of Security Fixes Applied
- **Local API Server (`local_api_server_service.dart`):**
  - Added Bearer token auth (`Authorization: Bearer <token>`, constant-time comparison via `constantTimeEquals`). Optional on loopback, **mandatory** when `allInterfaces` (`0.0.0.0`) is enabled.
  - Removed wildcard `Access-Control-Allow-Origin: *`. CORS is **disabled by default** and opt-in only via explicit `allowedOrigins` allowlist.
  - Added 2 MB request body limit (`413 Payload Too Large`), TOCTOU lock (`_requestInFlight`), parameter bounds checks (`max_tokens` 1–32768, `temperature` 0–2, `top_p` 0–1), sanitized error messages, and redacted `/healthz` when auth is required.
- **Data Privacy (`settings_screen.dart`, `chat_controller.dart`, `chat_bubble.dart`, `log_service.dart`):**
  - Fixed **Delete All Chats** to clear Hive persistence (`ChatController.deleteAllChats()`).
  - Blocked remote image fetching in Markdown replies (`sizedImageBuilder`).
  - Redacted absolute device paths in `LogService.exportAll()`.
- **Model Supply Chain & Filesystem (`model_manager.dart`, `model_controller.dart`):**
  - Enforced `https://` for downloads and custom model URLs.
  - Added HTTP `200`/`206` status checks, `Content-Range` check, exact `Content-Length` truncation guard, 30s timeouts, GGUF magic header check, optional SHA-256 verification, and atomic `.part` → rename.
  - Added `sanitizeFilename()` / `safeModelPath()` path traversal defense and per-download `HttpClient` isolation.
- **Android Hardening (`AndroidManifest.xml`, `network_security_config.xml`, `build.gradle.kts`):**
  - Removed global `usesCleartextTraffic="true"`; scoped cleartext solely to `127.0.0.1` / `localhost`.
  - Set `android:allowBackup="false"` and `android:fullBackupContent="false"`.
  - Replaced hardcoded debug release signing with env/`key.properties` release signing and fail-closed Gradle guard.
- **CI/CD Supply Chain (`.github/workflows/build-apk.yml`):**
  - Removed unreviewed binary `.github/workflows/spanish_translation_files.zip` and stray `test.cpp`.
  - Added `permissions: { contents: read }`, pinned real commit SHAs, pinned Flutter `3.50.0`, added `analyze` + `test` gates, and added `shred -u` temp keystore cleanup.
  - Restored clean `.gitignore` protecting `*.jks`, `*.keystore`, `*.p12`, `key.properties`, `.env*`.

## Remaining Security Items / Disclosures
- **Catalog SHA-256 hashes:** `assets/models_catalog.json` entries still need verified upstream SHA-256 digests and commit-pinned Hugging Face URLs.
- **Redirect downgrade check:** On non-Android platforms, `http.Client` follows redirects automatically; a manual HTTPS-only redirect handler is recommended for future hardening.
- **API token storage:** Generated Bearer token is stored in Hive `settings` box (excluded from Android backup via `allowBackup="false"`). Migrating to OS keystore (`flutter_secure_storage`) is a good follow-up.
- **Production signing keystore:** No owner-backed production keystore / GitHub secrets exist yet (see `SIGNING_AND_RELEASE.md`).
- **No secrets committed:** Verified via `git grep` scan.
