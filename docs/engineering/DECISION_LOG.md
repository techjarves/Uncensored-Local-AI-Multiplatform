# OwnMind — Architecture & Engineering Decision Log

| Date | Decision | Rationale | Alternatives Considered |
|---|---|---|---|
| 2026-12-30 | Branch on `feat/audit-fixes-edge-engine` instead of editing `main` directly | Preserve repo safety and avoid unapproved merges | Editing `main` directly (rejected) |
| 2026-12-30 | Keep `applicationId = "com.portableai.portable_ai_flutter"` | Avoid breaking Android update continuity; updated visible app labels to `OwnMind` | Renaming app ID now (deferred to coordinated breaking release) |
| 2026-12-30 | Implement `EdgeInferenceEngine` over `llamadart 0.6.10` + pure-Dart `GgufInspector` with honest `false` native paging flags | Android NDK not installed; stock `llamadart` hardcodes `use_mmap=true` (`b8638`); Smolmaxxing patch targets `8642541` Linux musl | Faking MoE paging badges (rejected); vendoring uncompilable C++ patch (rejected) |
| 2026-12-30 | Keep `package:flutter/material.dart` imports (suppress only fatal errors in CI with `--no-fatal-infos`) | Flutter 3.47+ deprecation notice; migrating breaks `^3.11.4` SDK users | Migrating to `package:material_ui/material_ui.dart` (rejected for compat) |
| 2026-12-30 | Promote `crypto` and `package_info_plus` (already in `pubspec.lock`) instead of adding `uuid`/`flutter_secure_storage` | Zero lockfile churn and minimal native plugin risk | Adding new native plugins without Android build verification (deferred) |
| 2026-12-30 | Fail-closed Android release signing requiring env/`key.properties` unless `ALLOW_DEBUG_SIGNING_FOR_RELEASE=true` | Prevent accidental public distribution of debug-signed APKs | Hardcoding debug signing or committing a keystore (rejected) |
| 2026-12-30 | Do NOT generate or publish a production keystore/GitHub Release from this ephemeral VM | No owner-backed secure vault or GitHub secrets exist; Maven Central 429 blocked local APK build | Generating throwaway keys in VM (rejected) |
| 2026-12-30 | Remove `.github/workflows/spanish_translation_files.zip` & `test.cpp` | Opaque unreviewed binary archive in CI directory & unrelated scratch file | Extracting zip blindly into `lib/` (rejected) |
| 2026-12-30 | Bump `pubspec.yaml` to `2.1.0+3` and read dynamically via `package_info_plus` | Align behind/drifted `1.1.0+2` vs hardcoded UI `v2.0.0` | Leaving mismatch (rejected) |
