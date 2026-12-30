# OwnMind — Architecture & Data Flow

```mermaid
flowchart TD
  Main["main.dart (Hive recovery + global error log)"] --> Bindings["AppBindings (GetX DI)"]
  Splash["SplashScreen (Retry UI)"] --> Storage["ChatStorageService (Hive v2)"]
  Splash --> Wake["WakelockService (Ref-counted Set)"]
  Splash --> ModelMgr["ModelManager (Safe paths, 200/206, SHA-256, .part)"]
  Splash --> Llm["LlmService (Load mutex + gen run ID)"]
  Splash --> Api["LocalApiServerService (Bearer auth + opt-in CORS)"]

  ChatCtrl["ChatController (Single template path, run ID, 40ms throttle)"] --> Llm
  ChatCtrl --> Storage
  ModelCtrl["ModelController (_loadRequestId, GGUF inspection cache)"] --> ModelMgr
  ModelCtrl --> Llm
  Api --> Llm
  Api --> Storage
  Llm --> Engine["InferenceEngine interface"]
  Engine --> LlamaEngine["LlamaDartInferenceEngine (Standard / Edge)"]
  Engine --> Gguf["GgufInspector (Pure-Dart pre-load parser)"]
```

## Key Architectural Upgrades
- **Startup order fixed:** `WakelockService.init()` runs before `ModelManager.init()` and `LocalApiServerService.init()`.
- **Unified inference path:** Both `ChatController` and `LocalApiServerService` route through `LlmService.generateChatCompletionChunks()` → `InferenceEngine.generate()`, ensuring `temperature`, embedded GGUF chat templates, `finishReason`, and `TTFT` telemetry behave consistently.
- **Deterministic concurrency:** Generation run IDs + `Completer` teardown in `LlmService`, re-entrancy lock + `_generatingChatId` in `ChatController`, monotonic `_loadRequestId` in `ModelController`, `_requestInFlight` lock before body read in `LocalApiServerService`, and ref-counted holds in `WakelockService`.
- **Single-source identity/state:** `globalSystemPrompt` separated from per-chat `systemPrompt`; `ThemeController` registered once; dynamic version via `package_info_plus`.
