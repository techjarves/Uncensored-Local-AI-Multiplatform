# OwnMind — Benchmark Report

## Environment Recorded
- **Host:** Linux remote dev VM (`x86_64`, 4 vCPU, 15 GiB RAM, 85 GiB free disk)
- **Android Physical Device / Emulator:** **NONE** (`adb devices -l` empty)
- **Compatible GGUF Weights Downloaded:** **NONE** (no live inference executed)

## Measured Benchmarks
| Metric | Standard Engine | Edge Engine (Experimental) | Status |
|---|---|---|---|
| Model load time (ms) | *Not measured* | *Not measured* | **Blocked** (no Android device / GGUF model) |
| Peak RSS / PSS (MB) | *Not measured* | *Not measured* | **Blocked** |
| Time to First Token (ms) | *Not measured* | *Not measured* | **Blocked** |
| Prompt eval (tok/s) | *Not measured* | *Not measured* | **Blocked** |
| Generation (tok/s) | *Not measured* | *Not measured* | **Blocked** |
| Cancellation latency (ms) | *Not measured* | *Not measured* | **Blocked** |
| Storage reads / cache hits | *Not measured* | *Not measured* | **Blocked** (native `O_DIRECT` pager not linked) |
| Thermal / battery | *Not measured* | *Not measured* | **Blocked** |

## Ready-to-Run Benchmark Protocol
Once an Android arm64 device and a GGUF model (e.g., `gemma-2-2b-it-abliterated-Q4_K_M.gguf`) are available, run 3 iterations per engine using the identical prompt, temperature (`0.7`), and seed, recording the in-app **Settings → Inference Engine** readout alongside `adb shell dumpsys meminfo com.portableai.portable_ai_flutter` and battery/thermal stats.
