# OwnMind Edge Engine (Experimental) — Design & Smolmaxxing Comparison

## Reference Inspected
- **Repo:** `https://github.com/hyperionaidev/smolmaxxing.git` (MIT License, Copyright 2026 Mohamed Rashad)
- **Patch:** `patches/llama.cpp-v0.8.0-tvbox.patch` (316 KB, 36 files, +4,441/-63 lines) on `ggml-org/llama.cpp` commit **`8642541`**
- **OwnMind runtime:** `llamadart 0.6.10` downloading prebuilt `leehack/llamadart-native@b8638` (`android-arm64: [cpu, vulkan, opencl]`, 7 dynamic ARMv8 CPU variants)

## Honest Capability Matrix
| Capability | Smolmaxxing (patched `8642541`) | OwnMind Edge Engine (`llamadart b8638`) |
|---|---|---|
| Memory-mapped weights (`OS mmap`) | Yes | **Yes** (`use_mmap=true` hardcoded in `llamadart`) |
| Pre-load GGUF header & MoE tensor inspection | Yes (tools/loader) | **Yes** (`GgufInspector`, pure Dart `RandomAccessFile`) |
| Conservative ctx / small `batch` & `ubatch` / thread caps | Yes (`-ub 4–8`, `-t 2`) | **Yes** (default `ctx=512`, `batch=128`, `ubatch=32`, `threads=2`) |
| CPU-only guard (no GPU/VRAM spike) | Yes | **Yes** (`gpuLayers: 0`, `GpuBackend.cpu`) |
| Higher repeat penalty for low-bit quants (`1.15`) | Yes (E99/E100) | **Yes** (auto-applied when `isLowBitQuant`) |
| Runtime telemetry (`loadMs`, `promptEval`, `eval`, `TTFT`, `reusedGraphs`) | Yes | **Yes** (`BackendPerfContextData` + Dart stopwatch) |
| Custom `O_DIRECT` MoE expert pager (`moe-pager-tv.inc`) | Yes (Linux-only) | **NO** (`supportsMoeExpertPaging: false`) |
| Dense weight streaming (`stream-tv.inc`) | Yes (Linux-only) | **NO** (`supportsWeightStreaming: false`) |
| Custom ARM64 kernels (`Q1_0`, `Q2_0`, `TQ1_0`/`TQ2_0`) | Yes | **NO** (`supportsCustomArm64Kernels: false`) |
| `big.LITTLE` CPU thread pinning (`sched_setaffinity`) | Yes | **NO** (`supportsThreadPinning: false`) |
| KV cache quantization (`q8_0`) | Yes | **NO** (`supportsKvCacheQuantization: false`) |
| Flash repack cache | Yes | **NO** (`supportsRepackFlashCache: false`) |

## Why We Did NOT Fake Native MoE Paging
1. Stock `llamadart 0.6.10` downloads prebuilt `b8638` binaries and hardcodes `use_mmap = true`.
2. `/opt/android-sdk/ndk` is **not installed** on this host, and Smolmaxxing's patch targets `8642541` (static musl Linux binaries, not Android app `.so` with LMK constraints).
3. All capability flags in `EngineCapabilities` and badges in **Settings → Inference Engine** report exact truth.

## Path to True Native Edge Backend (Future Phase)
1. Install Android NDK via `sdkmanager`.
2. Maintain a separate `libllamacpp_edge.so` pinned to `8642541` (or rebase patch onto `b8638`) with Android LMK-safe fallback (non-root apps do NOT have `adb shell` `mlock`/no-LMK privileges).
3. Bind through a second `InferenceEngine` implementation using `DynamicLibrary.open`, keeping `StandardEngine` untouched.
