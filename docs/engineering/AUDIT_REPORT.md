# OwnMind — Engineering Audit Report (Reverified)

- **Baseline Commit:** `e13ac616e3d327d0dfe0228376a8a32b4af39f4f` (`main`)
- **Working Branch:** `feat/audit-fixes-edge-engine`
- **Baseline Checks:** `flutter analyze` exit `1` (49 issues: 2 warnings, 47 infos); `flutter test` exit `1` (`3 passed, 1 failed` — stale default server test at `test/local_api_server_service_test.dart:55`).

## Status of Verified Findings
| Severity | Fixed on Branch | Deferred / Blocked | Notes |
|---|---:|---:|---|
| **Critical** | 1 | 0 | `LocalApiServerService` auth, strict opt-in CORS, mandatory auth on `0.0.0.0` |
| **High** | 18 | 1 | All code/UI/CI/signing/platform fixes applied; physical-device / real production keystore & `repo.maven.apache.org` 429 block final APK signing & release |
| **Medium** | 19 | 5 | Deferred: full WCAG palette redesign, 48dp across every chip, `flutter_markdown_plus` migration, `hive` v2 → `hive_ce`, catalog SHA-256 pinning (upstream hashes not verified offline) |
| **Low** | 6 | 0 | Duplicate DI, unused imports, `mounted` guards, controller leaks, `test.cpp`, `static _activeFilter` |

## Extra Defects Caught During Reverification & Independent Review
1. **CI invalid `-PallowDebugSigning=true` CLI flag** → replaced with `ALLOW_DEBUG_SIGNING_FOR_RELEASE` env var.
2. **`response.done` firing on normal SSE finish** → guarded with `streamFinished`.
3. **`ModelManager` key mismatch (`safeName` vs raw `filename`)** → added `_trySanitize()` helper across `isDownloading`, `getDownloadState`, `cancelDownload`, `isModelDownloaded`.
4. **Truncated download promotion** → now rejects when `contentLength > 0 && receivedBytes != existingBytes + contentLength`.
5. **Rebind rollback gap & persisted failed port/interface** → rollback now checks address change too, keeps `onError` listener, and persists only after `start()` succeeds.
6. **`LlamaDartInferenceEngine.generate()` dropping `finishReason` on empty-delta final chunks** → now emits terminal chunk.
7. **`GgufInspector` uint64 negative wrap, array skip overflow, and recursion depth** → hardened.
8. **`ChatController.sendMessage()` falling back to `globalSystemPrompt` on empty existing chat prompt** → fixed so existing chats strictly keep their own prompt.
9. **`android/app/build.gradle.kts` relative `storeFile` resolution** → switched to `rootProject.file(...)`.
10. **Pending engine selection overwriting live capability badges** → only updates live badges when `!llm.isLoaded.value`.

See `audit-reports/10_BUG_REGISTER.md` for the full original register.
