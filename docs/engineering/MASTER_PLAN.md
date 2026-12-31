# OwnMind — Master Engineering Plan

- **Branch:** `feat/audit-fixes-edge-engine` (branched from `main` @ `e13ac616e3d327d0dfe0228376a8a32b4af39f4f`)
- **Mission Date:** 2026-12-30
- **Reference:** `https://github.com/hyperionaidev/smolmaxxing.git` (MIT License, patch on `llama.cpp` `8642541`)
- **Current Runtime:** `llamadart 0.6.10` (`leehack/llamadart-native@b8638`)

## 1. Baseline Status
- `flutter pub get`: exit `0` (updated 7 transitive deps in `pubspec.lock`, added `analyzer`/`exclude` block in `analysis_options.yaml`).
- `flutter analyze`: exit `1` (49 issues: 2 warnings `unused_import` & `unreachable_switch_default`, 1 `unnecessary_brace_in_string_interps`, 24 `withOpacity` deprecations, 22 Flutter 3.47+ `package:flutter/material.dart` info notices — kept for `^3.11.4` SDK compatibility).
- `flutter test`: exit `1` (`3 passed, 1 failed` — stale `local_api_server_service_test.dart:55`).
- Android SDK: `platforms` android-34/35/36, `build-tools` 33.0.2/34.0.0/35.0.0, `adb`, `apksigner`, `keytool`, Java 21. **No Android NDK installed**; **no ADB device/emulator attached**.
- GitHub: `gh` authenticated with ADMIN access to `argamerzz9582-debug/OwnMind`; zero releases, zero secrets configured.

## 2. Work Breakdown & Dependency Order

### Wave 1 — Foundation Models & Leaf Services (No Cross-Conflicts)
1. `lib/services/wakelock_service.dart` — Ref-counted holds (`Set<String>`), Android-only notification permission guard, throttled progress updates, force-release on `onClose()`.
2. `lib/services/chat_storage_service.dart` — O(1) `getChat(id)`, API auth token + Edge engine settings (`engineType`, `edgeContextSize`, `edgeThreads`, `edgeBatchSize`, `edgeMicroBatchSize`, `apiAuthEnabled`, `apiAuthToken`, `apiAllowedOrigins`), schema version key.
3. `lib/models/ai_model_info.dart` — Safe `fromJson` validation (no crash on bad entry), optional `sha256` field.
4. `lib/services/log_service.dart` — Path redaction helper for `exportAll()`.
5. `lib/services/background_optimizer_service.dart` — Check `context.mounted` before persisting `_promptedKey`, `!kIsWeb` guard.
6. `lib/services/inference/` (NEW):
   - `inference_engine.dart` — Unified `InferenceEngine` interface, `EngineType` (`standard`/`edge`), `EngineCapabilities`, `EngineLoadConfig`, `EngineRuntimeStats`, `ModelCompatibilityLabel`, `ModelInspectionResult`, `GenerationRequest`, `GenerationChunk`.
   - `gguf_inspector.dart` — Pure-Dart pre-load GGUF binary header parser (`RandomAccessFile`) detecting magic/version, architecture, quant type, block/context/embedding dims, MoE expert count & `*_exps.weight` tensors, resident vs expert byte estimate, and compatibility label.
   - `llamadart_engine.dart` — Unified `Standard`/`Edge` implementation over `llamadart 0.6.10` with real `BackendPerfContextData` telemetry, TTFT, `finishReason`, honest capabilities flags, and conservative Edge profile defaults.

### Wave 2 — Core Services
7. `lib/services/llm_service.dart` — Integrate unified `InferenceEngine` + `GgufInspector`; load mutex; GPU→CPU fallback; generation run token & proper `stopGeneration()` teardown; expose `finishReason`, `loadMs`, `ttftMs`, `lastInspection`, `engineCapabilities`, `runtimeStats`; fix `generate()` ignoring `temperature` & wrong template; pass `'llm'` wakelock holder; remove unused import.
8. `lib/services/model_manager.dart` — Per-download `Map<String, http.Client>`; HTTP `200`/`206` status & `Content-Range` check; timeouts; GGUF magic & optional SHA-256 verification; safe `activeDownloads` access; atomic `.part` → rename on download, import, and cross-partition move; `_safeModelPath()` traversal defense; per-item catalog catch; pass `'download:<filename>'` wakelock holder.

### Wave 3 — API Server & Controllers
9. `lib/services/local_api_server_service.dart` — Optional/mandatory Bearer token auth (`0.0.0.0` requires key, constant-time compare); restricted CORS (no blind `*`); fix `setAllInterfaces()` rebind; `_requestInFlight` lock before body read (`429`); max body size (`413`); SSE `flush()` & disconnect cancel; accurate `finish_reason` & `model`; cached device IP; sanitized errors; `'api_server'` wakelock holder.
10. `lib/controllers/chat_controller.dart` — Add `deleteAllChats()` calling storage + stopping gen; route `sendMessage()` through unified `generateChatCompletion()` with `LlamaChatMessage` & `temperature`; re-entrancy guard & run ID; real subscription/stop cancel; `deleteChat()` resurrection fix; separate `globalSystemPrompt` from active chat prompt; throttled `chats.refresh()` (~40ms) + periodic partial save; secure IDs.
11. `lib/controllers/model_controller.dart` — Monotonic `_loadRequestId` guard; dispose `ever()` workers & `_pulseTimer` in `onClose()`; replace hanging `Completer` dialog; `HttpClient.close()` in `finally`, `https` check & timeout; GGUF inspection cache; `.toLowerCase().endsWith('.gguf')`; `.whereType<File>()`; fix lint warning.
12. `lib/controllers/theme_controller.dart` — Lazy Hive box lookup (safe for unit tests).

### Wave 4 — UI, Platform, Hygiene & CI
13. `lib/main.dart`, `lib/bindings/app_bindings.dart` — Remove duplicate `ThemeController` & unused import; Hive corruption recovery; log platform errors to `LogService`.
14. `lib/screens/splash_screen.dart` — Init `WakelockService` before `LocalApiServerService`; `_hasError` + Retry button.
15. `lib/screens/settings_screen.dart` — Wire `chatCtrl.deleteAllChats()`; fix Global System Prompt `TextEditingController` leak/caret jump (`StatefulWidget`); API auth token & CORS controls; **OwnMind Edge Engine settings panel** (engine selector, experimental badge, context/threads/batch/microBatch, compatibility & runtime stats); fix port save on blur; fix hardcoded `v2.0.0` → single constant / `pubspec.yaml` aligned `2.1.0+3`; fix `.withOpacity`.
16. `lib/widgets/chat_bubble.dart`, `lib/screens/api_endpoints_screen.dart`, `lib/screens/model_library_screen.dart`, `lib/screens/logs_screen.dart`, `lib/widgets/model_card.dart`, `lib/widgets/chat_sidebar.dart`, `lib/screens/home_screen.dart` — Fix Light Mode inline code contrast (`1.04:1` → AA), `ApiEndpointsScreen` contrast + `mounted` check, `_showAddUrlDialog` controller leak, `LogsScreen` instance filter, `unreachable_switch_default`, tooltips & `Semantics`, `48dp` key targets, `.withOpacity` cleanup, model compatibility badges in `ModelCard`.
17. **Android / Platform / Repo Hygiene**:
    - `android/app/build.gradle.kts` — Secure env/`key.properties` release signing config (no silent debug fallback unless `-PallowDebugSigning=true`), explicit `minSdk = 24`, R8/ProGuard comment/keep safety.
    - `android/app/src/main/AndroidManifest.xml` & `res/xml/network_security_config.xml` — Remove global `usesCleartextTraffic`, allow loopback only via network security config, `allowBackup="false"`.
    - `android/gradle.properties` — Sensible `-Xmx4G -XX:MaxMetaspaceSize=1G`.
    - `macos/Runner/Release.entitlements` — Add `network.client`, `network.server`, `files.user-selected.read-only`.
    - `linux/CMakeLists.txt` — Guard/remove hardcoded Pop!_OS C++13 paths.
    - `.gitignore` (restore clean Flutter + keystore ignores), `LICENSE` (MIT), remove `test.cpp` & `.github/workflows/spanish_translation_files.zip`, bump `pubspec.yaml` to `2.1.0+3` & promote `crypto`.
    - `.github/workflows/build-apk.yml` — Least-privilege `permissions: contents: read`, pinned SHAs, Flutter version pinned, `analyze` + `test` gates, secret-based signing with cleanup, APK signature & SHA-256 verification.

### Wave 5 — Testing, Build, Verification & Documentation
18. Comprehensive unit & widget tests: `gguf_inspector_test.dart`, `inference_engine_test.dart`, `local_api_server_service_test.dart`, `model_manager_test.dart`, `chat_controller_test.dart`, `wakelock_service_test.dart`, `widget_test.dart`.
19. `flutter analyze`, `flutter test`, independent review pass, attempt Android APK build (`arm64-v8a`), verify artifact if built, write all `docs/engineering/*.md` deliverables, focused git commits on `feat/audit-fixes-edge-engine`.

## 3. Explicit Blockers & Honest Boundaries
- **Native patched `llama.cpp` (Smolmaxxing `O_DIRECT` MoE pager / dense streaming):** Requires Android NDK (not installed) + rebasing 5,596-line patch from `8642541` to `b8638` + custom `llamadart` native bundle. **Honest decision:** implement the real, verified pure-Dart GGUF inspector + conservative memory-first `EdgeInferenceEngine` over `llamadart 0.6.10` now, clearly marking native MoE paging / `O_DIRECT` streaming as unavailable (`supportsMoeExpertPaging: false`).
- **Production signing & GitHub Release:** Zero GitHub secrets exist and no owner-backed secure keystore storage is provided. Will configure production signing in Gradle + CI cleanly and **stop short of committing keys or publishing an improperly signed release**.
- **Physical device / emulator runtime:** No ADB device or emulator is attached; runtime launch and physical-device benchmarks will be honestly marked unexecuted/blocked.
