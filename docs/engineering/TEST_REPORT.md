# OwnMind — Test, Benchmark & Release Documentation

## 1. Automated Verification Summary
- **Baseline:** `flutter analyze` exit `1` (49 issues); `flutter test` exit `1` (`3 passed, 1 failed`).
- **Current (post-review fixes):** See `FINAL_COMPLETION_REPORT.md` for final re-run exit code & counts.
- **Test Suites:**
  - `test/gguf_inspector_test.dart` (5 tests) — GGUF v3 dense header, MoE tensor detection, invalid magic, insufficient RAM budget, honest `EngineCapabilities`.
  - `test/inference_and_chat_test.dart` (6 tests) — temperature forwarding & re-entrancy guard, `deleteAllChats` Hive persistence, `deleteChat` non-resurrection, `globalSystemPrompt` separation, `WakelockService` ref-counting, `LogService` path redaction.
  - `test/model_manager_test.dart` (7 tests) — path traversal defense, HTTP `404`/`416`/`200`-on-`Range`, SHA-256 mismatch deletion, HTTPS-only enforcement, atomic stream import cancel cleanup.
  - `test/local_api_server_service_test.dart` (7 tests) — default-off init, auto-start when enabled, `/v1/models` + `503 model_not_loaded`, Bearer auth `401`/`200` + no wildcard CORS, `413` body cap, `setAllInterfaces` mandatory auth & rebind, `constantTimeEquals`.
  - `test/widget_test.dart` (2 tests) — `ChatBubble` inline code contrast in Light Mode (dark ink) and Dark Mode (bright ink).

## 2. Benchmark Status (No Fabricated Numbers)
- **Physical device / emulator:** **NOT AVAILABLE** in this remote VM (`adb devices -l` returned empty list).
- **Measured benchmarks:** **NONE** — do not claim TTFT, tok/s, peak RSS/PSS, thermal, or battery measurements until run on actual Android hardware.
- **When hardware is attached**, compare `Standard` vs `Edge` on identical device, model, quant, prompt, context, temperature, and thread counts using the in-app **Settings → Inference Engine** telemetry readout (`Load ms`, `TTFT ms`, `Gen t/s`, `Backend`, `GPU layers`).
