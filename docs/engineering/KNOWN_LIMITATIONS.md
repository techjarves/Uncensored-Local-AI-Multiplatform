# OwnMind — Known Limitations & Deferred Work

## External / Infrastructure Blockers
1. **Android APK local build blocked by Maven Central HTTP 429:** `repo.maven.apache.org` rate-limited this VM's egress IP while fetching `kotlin-stdlib:2.0.21` and `kotlin-gradle-plugin:2.2.20`. Build on GitHub Actions runners instead.
2. **Production signing & GitHub Release blocked:** No GitHub Actions signing secrets or owner-backed keystore vault exist yet.
3. **No Android device or emulator:** Physical-device launch, logcat inspection, and `Standard` vs `Edge` benchmarks could not be executed.
4. **No Android NDK installed:** Native cross-compilation of a Smolmaxxing-patched `llama.cpp` ARM64 `.so` is deferred.

## Technical Limitations in Current Codebase
- **Native Smolmaxxing features not linked:** `O_DIRECT` MoE expert paging, dense weight streaming, custom `Q1_0`/`Q2_0`/`TQ*` ARM64 kernels, `big.LITTLE` core pinning, `q8_0` KV-cache quant, and repack flash cache all report `false` in `EngineCapabilities`.
- **Catalog integrity:** `assets/models_catalog.json` entries lack pinned Hugging Face commit SHAs and verified `sha256` checksums.
- **Discontinued / legacy packages:** `flutter_markdown` (discontinued; migrate to `flutter_markdown_plus`) and `hive` v2 (consider `hive_ce`) were not mass-upgraded in this pass.
- **Accessibility follow-ups:** Light Mode inline code contrast (`1.04:1` → dark ink) and key tooltips/targets were fixed, but a full palette contrast pass (`darkTextD`, `green`/`orange` button text) and comprehensive `Semantics` pass remain deferred.
- **Redirect downgrade check:** On non-Android platforms, `ModelManager.downloadModel()` relies on `http.Client`'s default redirect handling; manual HTTPS-only redirect validation is recommended.
- **Web target:** Still contains default scaffold files (`web/`) and is unsupported due to `dart:io` and native `llamadart` FFI.
- **Desktop UX & README drift:** `README.md` still references upstream `techjarves` repo links and omits 2 catalog models; update docs when publishing the next release.
