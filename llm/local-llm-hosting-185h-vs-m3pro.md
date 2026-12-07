# Local LLM hosting: Intel Core Ultra 185H laptop vs MacBook M3 Pro

Dec 6, 2026 · @James

## Bottom line

Host on the **MacBook M3 Pro (36 GB)**. It has more usable fast memory (about 27 GB for the GPU versus about 16 GB on the Windows iGPU by default), higher memory bandwidth (about 150 GB/s), and the best-supported local stack in 2026: Ollama and LM Studio both run on Apple's MLX engine there. The Windows laptop is a good second box for small models (up to roughly 8B, or MoE models up to about 16 GB) and for trying Intel's NPU, but it is the slower, fussier option.

- **Mac stack:** Ollama (MLX engine; v0.40+ for Gemma 4 on MLX by default) as the always-on server, LM Studio for browsing and testing models, `mlx-lm` when you want raw speed or fine-tuning.
- **Windows stack:** LM Studio or Ollama on the Vulkan backend for general use; Intel AI Playground or OpenVINO GenAI if you want the NPU.
- **Best Google model to run locally:** Gemma 4 26B-A4B (MoE) on the Mac; Gemma 4 E4B or 12B on the Windows laptop.
- **Google AI Pro** gives you cloud Gemini (Gemini app, Antigravity IDE and Antigravity CLI, AI Studio, NotebookLM) but no extra local models. See [google-ai-pro-tools-by-machine.md](google-ai-pro-tools-by-machine.md) for the cloud side. Use it for the heavy jobs the laptops can't do, and keep private or offline work on the local Gemma.

## Hardware at a glance

Token generation speed is mostly set by memory bandwidth divided by the model's active size, so the Mac wins on both what fits and how fast it runs.

|  | MacBook Pro M3 Pro 36 GB | Windows, Core Ultra 9 185H, 32 GB |
| --- | --- | --- |
| Memory bandwidth | \~150 GB/s ([source](https://llmconfigurator.com/en/gpu/apple-m3-pro)) | \~90 GB/s (DDR5-5600) or \~102 GB/s (LPDDR5X-6400), the two options Dell ships |
| Memory the GPU can use | \~27 GB by default (75%), can be raised with `sudo sysctl iogpu.wired_limit_mb` | \~16 GB by default (half of RAM is shared GPU memory on Windows). Intel's Shared GPU Memory Override, which raises this, officially needs Core Ultra Series 2 or later ([Intel](https://www.intel.com/content/www/us/en/support/articles/000101789/graphics.html)), so expect the 185H to stay at \~16 GB |
| Accelerators | 18-core GPU (Metal/MLX), Neural Engine (not used by mainstream LLM tools) | Arc iGPU, 8 Xe cores (Vulkan/SYCL/OpenVINO), NPU \~11 TOPS (OpenVINO only) |
| Largest comfortable model (Q4) | \~30B dense or \~35B MoE (about 18 to 22 GB) | \~14B dense or \~26B MoE on the iGPU (up to about 16 GB) |
| 8B model, Q4, generation | \~20 to 30 tok/s (estimate) | \~8 tok/s on Vulkan ([llama.cpp Vulkan benchmark](https://github.com/ggml-org/llama.cpp/discussions/10879), Core Ultra 100 series, 7B Q4\_0) |

The Windows machine is a Dell Inspiron with the Core Ultra 9 185H, most likely the Inspiron 16 Plus 7640. Dell sells it with 32 GB of LPDDR5X-6400 or DDR5-5600, and optionally an **NVIDIA RTX 4050 (6 GB) or RTX 4060 (8 GB)** ([Dell tech specs](https://katalog.atcomp.cz/katalog/D-N-7640-N2-711S/Inspiron-16-Plus-7640-Tech-Specs.pdf)). Check Task Manager > Performance: a "GPU 1" entry named NVIDIA means you have the RTX card. Speeds marked "estimate" are derived from bandwidth, not measured on these exact machines.

## Tools for the MacBook M3 Pro

Ollama is the default pick. It added Apple's MLX engine as a preview in spring 2026 and made it stable in v0.30 ([Ollama blog](https://ollama.com/blog/mlx), [v0.30 write-up](https://dev.to/jovan_chan_9500711396d4e6/ollama-v030-on-apple-silicon-what-the-stable-mlx-release-actually-changed-from-the-preview-25h7)). **Gemma 4 runs on MLX by default only from v0.40.0**, which made every MLX-supported architecture, gemma4 included, run on MLX automatically on Apple silicon ([v0.40.0 release](https://github.com/ollama/ollama/releases/tag/v0.40.0)). A copy of `gemma4:26b` pulled before 0.40 stays on llama.cpp until you pull it again ([v0.40.3 release](https://github.com/ollama/ollama/releases/tag/v0.40.3) paused the automatic upgrade). Ollama's code sets no minimum memory for MLX, and 36 GB is plenty.

| Tool | Best for | Pros | Cons |
| --- | --- | --- | --- |
| [Ollama](https://ollama.com) (MLX engine) | Always-on local server for apps, IDEs, agents | One-line installs (`ollama run gemma4:26b`), OpenAI-compatible API on port 11434, Gemma 4 QAT and MTP speculative decoding (over 2x on Gemma 4 coding tasks) | Fewer knobs than llama.cpp; model library is curated, so brand-new community quants can lag |
| [LM Studio](https://lmstudio.ai) | Trying models, chat UI, comparing quants | Polished GUI, Hugging Face search, runs both MLX and GGUF models, local server, stable MTP speculative decoding (1.5x to 3x, [May 2026 update](https://codersera.com/blog/local-ai-runtimes-may-2026-update/)) | Closed source; heavier app; free but not open |
| [mlx-lm](https://github.com/ml-explore/mlx-lm) | Max speed, scripting, LoRA fine-tuning | Fastest path on Apple Silicon, Python API, fine-tune Gemma or Qwen on the laptop | Command line and Python only; Mac only |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) (Metal) | Power users, newest GGUF quants | Every model and quant format first, fine control of context and offload | Manual builds and flags; usually a bit slower than MLX on Mac |
| [Jan](https://jan.ai) / Open WebUI | A ChatGPT-style front end | Open source chat UIs that sit on top of Ollama or LM Studio | Not engines themselves; extra setup for Open WebUI (Docker) |

Recommended: install Ollama and LM Studio, point any chat UI or IDE plugin at Ollama's API.

## Tools for the Windows Core Ultra 185H laptop

Use the Vulkan backend (in Ollama or LM Studio) for the Arc iGPU; it works on Windows with the standard Intel driver and needs no extra setup ([Ollama GPU docs](https://docs.ollama.com/gpu)). Avoid the older IPEX-LLM route: Intel has archived the IPEX-LLM project itself, says it will no longer fix or support it, and flags it as having known security issues ([IPEX-LLM repo](https://github.com/intel/ipex-llm)). The community fork of its Ollama build is covered in this [setup guide](https://growlf.github.io/journal/Knowledge-Base/LLM/Ollama-Setup-Guide).

| Tool | Runs on | Pros | Cons |
| --- | --- | --- | --- |
| [LM Studio](https://lmstudio.ai) (Vulkan) | iGPU + CPU | Easiest on Windows, GUI, picks GPU offload for you, OpenAI-compatible server | Only uses \~16 GB of shared GPU memory; the rest spills to slower CPU |
| [Ollama](https://ollama.com) (Vulkan) | iGPU + CPU | Same API and model library as on the Mac, so tools and scripts move between machines | Intel iGPU tuning is less mature than on Mac; check `ollama ps` that the model is on GPU |
| [Intel AI Playground](https://github.com/intel/AI-Playground/releases) | iGPU, NPU | Intel's own free app; supports Core Ultra Series 1 (Meteor Lake); OpenVINO and llama.cpp backends; Gemma 4 E4B, Qwen 3.5 4B/9B, gpt-oss-20b presets | Small curated model list; latest v3.2 is a beta |
| [OpenVINO GenAI](https://dev.to/jangwook_kim_e31e7291ad98/intel-openvino-20260-run-llms-on-npu-for-free-2mae) / Model Server | CPU, iGPU, NPU | Only way to use the NPU; low power; INT4 models from Hugging Face via `optimum-cli` | Python/dev setup; NPU officially supports only small models (Qwen3 up to 8B); first NPU run is slow while it compiles |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) (Vulkan or SYCL) | iGPU + CPU | Windows prebuilt Vulkan and SYCL binaries; full control | Command line; SYCL needs Intel oneAPI |

Worth knowing: the NPU is about power efficiency, not speed. For chat and coding, the iGPU through Vulkan is faster.

**If your Inspiron has the RTX 4060 (8 GB) or 4050 (6 GB):** use Ollama or LM Studio with the CUDA backend instead of Vulkan. Models up to about 7 GB (Gemma 4 12B, Qwen3 8B, Gemma 4 E4B) then run fully on the NVIDIA card at roughly 35 to 50 tok/s on the 4060 (estimate). MoE models like Gemma 4 26B-A4B or gpt-oss-20b also work well by keeping the experts in system RAM (LM Studio and llama.cpp offer this as "MoE/expert offload"), likely 15 to 25 tok/s (estimate). That makes the Windows laptop much stronger for small and mid models, but the Mac still fits larger models (27 GB usable versus 8 GB of VRAM), so the overall recommendation stays the same.

## Google models: Gemma locally, Gemini through AI Pro

The Gemini models in your Google AI Pro plan are cloud-only and cannot be downloaded. Google's local option is the open-weight **Gemma 4** family (Apache 2.0, released 31 March 2026), which runs in Ollama, LM Studio, MLX and llama.cpp from day one ([Google blog](https://blog.google/innovation-and-ai/technology/developers-tools/gemma-4/?hl=pt), [release list](https://ai.google.dev/gemma/docs/releases?hl=en)).

### Gemma 4 on each machine

| Model | Type | Memory (Ollama QAT 4-bit) | Context | M3 Pro 36 GB | Core Ultra 185H 32 GB |
| --- | --- | --- | --- | --- | --- |
| Gemma 4 26B-A4B | MoE, \~3.8B active | \~15 GB | 256K | Best pick. \~25 to 35 tok/s (estimate) | Just fits the 16 GB iGPU limit; \~8 to 12 tok/s (estimate) |
| Gemma 4 31B | Dense | \~18 GB | 256K | Fits; \~7 to 9 tok/s, more with MTP speculative decoding | Too big for the iGPU; CPU spill makes it \~2 to 3 tok/s. Skip |
| Gemma 4 12B Unified | Dense (June 2026) | \~7 GB | 256K ([model card](https://ai.google.dev/gemma/docs/core/model_card_4)) | \~15 to 20 tok/s (estimate) | Good fit; \~8 to 10 tok/s (estimate) |
| Gemma 4 E4B | Edge, image + audio input | \~5 GB | 128K | Fast, 40+ tok/s | Best everyday pick; also an Intel AI Playground preset |
| Gemma 4 E2B | Edge | \~1 to 2 GB | 128K | Very fast | Fast; small enough to try on the NPU via OpenVINO |

Memory sizes come from the [Ollama v0.30 write-up](https://dev.to/jovan_chan_9500711396d4e6/ollama-v030-on-apple-silicon-what-the-stable-mlx-release-actually-changed-from-the-preview-25h7). For comparison, a newer Panther Lake laptop measured 16 to 19 tok/s on Gemma 4 26B-A4B ([Framework forum](https://community.frame.work/t/sampling-of-token-speed-stock-ubuntu-26-10-7-3-kernel/85772)); the 185H's older iGPU and slower memory should land well below that. Specialist variants also exist: TranslateGemma (4B/12B/27B), MedGemma 1.5 (4B), EmbeddingGemma 2 (740M, for local search/RAG).

### Where to download Gemma 4 26B-A4B

Google's Gemma docs list Hugging Face and Kaggle for the weights, and Ollama and llama.cpp for running them. All of these have the 26B-A4B:

| Source | What | Use it for |
| --- | --- | --- |
| Hugging Face, official | `google/gemma-4-26B-A4B-it` (Apache 2.0), `google/gemma-4-26B-A4B-it-qat-q4_0-gguf` | Full-precision weights; the QAT 4-bit GGUF for llama.cpp |
| Ollama | `gemma4:26b` (GGUF, or MLX variant on 0.40+), `gemma4:26b-mlx` (18 GB) | The simplest route on the M3 Pro; the only one that uses Ollama's MLX engine |
| llama.cpp | `ggml-org/gemma-4-26B-A4B-it-GGUF` | Windows laptop with Vulkan, or llama.cpp on the Mac |
| Gemini API | `gemma-4-26b-a4b-it` | Hosted use, no download |
| Hugging Face, community MLX | `mlx-community/gemma-4-26b-a4b-it-4bit` (about 15.4 GB), `lmstudio-community/gemma-4-26B-A4B-it-MLX-4bit` | mlx-lm or LM Studio only. Ollama could not pull MLX models from Hugging Face in [issue #20170](https://github.com/ollama/ollama/issues/20170) |

Vertex AI hosting was not confirmed. Weight memory is about 57.7 GB at BF16, 28.8 GB at 8-bit and 14.4 GB at 4-bit. The Mac script (`llm/scripts/verify-ollama-gemma4-macos.sh --model gemma4:26b --pull`; without `--model` it uses the small `gemma4:e2b-mlx`) downloads and verifies the Ollama MLX build.

### What Google AI Pro adds (US$19.99/month)

- **Gemini app:** higher limits on Google's top cloud models, 1M-token context, Deep Research ([9to5Google](https://9to5google.com/2026/04/11/google-ai-pro-ultra-features/), [Google One help](https://support.google.com/googleone/answer/14534406)).
- **Coding:** Google Antigravity (agentic IDE, desktop app and the `agy` Antigravity CLI), with quota that refreshes every 5 hours up to a weekly cap. **Gemini CLI no longer serves AI Pro accounts:** free individual and Google AI Pro/Ultra access moved to Antigravity CLI on 18 June 2026, and Gemini CLI is now for enterprise Gemini Code Assist licences ([Gemini CLI README](https://github.com/google-gemini/gemini-cli)). Its [quota page](https://geminicli.com/docs/resources/quota-and-pricing) still shows 1,500 requests/day for AI Pro, but that table predates the move. Whether Gemini Code Assist in VS Code/JetBrains still covers AI Pro individuals is unconfirmed.
- **Developer extras:** US$10/month Google Cloud credit and Google AI Studio access through Developer Program Premium, plus Colab compute units.

### How to combine them

Run Gemma 4 locally for private files, offline use and unlimited cheap calls. Send long-context, hard reasoning or big coding jobs to Gemini through Antigravity, Code Assist or the CLI. Both Ollama and Gemini expose OpenAI-style APIs, so many tools (Continue, Open WebUI, Cline) can switch between local Gemma and cloud Gemini per task.

## Other open models worth running

Mixture-of-experts (MoE) models with about 3B active parameters are the sweet spot for both laptops: they need the memory of a 30B model but run at the speed of a 3B one. Dense models above \~14B are slow on the Windows iGPU.

| Model | Params (total / active) | Q4 size | Strength | M3 Pro 36 GB | Core Ultra 185H 32 GB |
| --- | --- | --- | --- | --- | --- |
| Qwen3.6-35B-A3B | 35B / 3B MoE | \~21 GB | Best all-round general + coding in this size | Yes; \~24 to 49 tok/s ([estimate](https://llmconfigurator.com/en/gpu/apple-m3-pro)) | Over the 16 GB iGPU limit; partial CPU, slow |
| Qwen3-Coder-30B-A3B | 30B / 3B MoE | \~17 GB | Coding agents, tool calls | Yes; \~18 to 37 tok/s (estimate) | Borderline; a few layers on CPU |
| gpt-oss-20b (OpenAI) | 21B / 3.6B MoE | \~13 GB | Reasoning, tool use, Apache 2.0 | Yes; fast | Yes; good fit, also an OpenVINO preset in AI Playground |
| Qwen3.8-27B | 27B dense | \~18 GB | Strong dense model, Apache 2.0 | Yes; \~7 to 9 tok/s (estimate) | No, too slow |
| GLM-4.7-Flash / Nemotron 3 Nano | 30B / 3B MoE | \~19 GB | Alternatives to Qwen MoE | Yes | Borderline |
| Devstral Small 2 (Mistral) | 24B dense | \~13 GB | Coding agent | Yes; \~10 tok/s (estimate) | Fits but \~3 to 5 tok/s ([even a faster Intel iGPU gets \~5](https://community.frame.work/t/sampling-of-token-speed-stock-ubuntu-26-10-7-3-kernel/85772)) |
| Qwen3 / Qwen 3.5, 4B to 9B | dense | 3 to 6 GB | Quick chat, NPU-friendly | Very fast | Best small picks; Qwen3 up to 8B runs on the NPU via OpenVINO |

Too big for either machine: Qwen4-35B-A3B (needs \~37 GB at Q4, released 3 Dec 2026), Llama 3.3 70B (\~44 GB), gpt-oss-120b, DeepSeek V4 Flash and GLM-5.3 ([model roundup](https://vdf.ai/resources/local-llm/)). Use Gemini through AI Pro for that tier of quality.

## Setup steps

### MacBook M3 Pro (main host)

1. Install [Ollama](https://ollama.com) (v0.40 or later, so Gemma 4 runs on MLX by default; if you pulled `gemma4:26b` on an older version, pull it again) and [LM Studio](https://lmstudio.ai). [`scripts/install-ollama-macos.sh`](scripts/install-ollama-macos.sh) installs Ollama 0.40.21 when Ollama is missing or older than 0.40.0. It first checks the download against the release checksums and confirms Apple's signature and notarization, then saves Ollama's Team ID for later checks. It expects macOS 27 or later.
   Afterwards, run [`scripts/verify-ollama-gemma4-macos.sh`](scripts/verify-ollama-gemma4-macos.sh) `--pull --test` to check the install, pull the small MLX build `gemma4:e2b-mlx` (7.5 GB), re-hash its files and measure speed. Add `--model gemma4:26b` for Gemma 4 26B-A4B (details in [scripts/README.md](scripts/README.md)).
2. Pull a first model: `ollama run gemma4:26b`, then `ollama pull qwen3.6:35b-a3b` and `ollama pull gpt-oss:20b`. Check exact tags on the Ollama library page.
3. Optional: let the GPU use more memory, for example `sudo sysctl iogpu.wired_limit_mb=30720` (resets on reboot; leave \~6 GB for macOS).
4. Point a chat UI (Open WebUI or Jan) or IDE plugin (Continue, Cline) at `http://localhost:11434`. To reach it from the Windows laptop, set `OLLAMA_HOST=0.0.0.0` and use the Mac's LAN address.

### Windows Core Ultra 185H (secondary)

1. Update the Intel Arc graphics driver from Intel's site.
2. Install LM Studio (choose the Vulkan runtime) or Ollama; load Gemma 4 E4B, Gemma 4 12B or gpt-oss-20b.
3. Optional: install Intel AI Playground to try OpenVINO and the NPU with small Qwen or Gemma models.
4. Use Antigravity (IDE or `agy` CLI, Google AI Pro) here for anything heavier, or call the Mac's Ollama server over the network.

## Sources

- [Ollama: MLX on Apple Silicon](https://ollama.com/blog/mlx)
- [Ollama v0.40.0 release: MLX by default on Apple silicon](https://github.com/ollama/ollama/releases/tag/v0.40.0), [v0.40.3 release: background upgrade paused](https://github.com/ollama/ollama/releases/tag/v0.40.3)
- [Ollama v0.30 stable MLX write-up](https://dev.to/jovan_chan_9500711396d4e6/ollama-v030-on-apple-silicon-what-the-stable-mlx-release-actually-changed-from-the-preview-25h7)
- [Ollama GPU docs (Vulkan)](https://docs.ollama.com/gpu)
- [Local AI runtimes, May 2026 update](https://codersera.com/blog/local-ai-runtimes-may-2026-update/)
- [OpenVINO 2026.0 on Core Ultra NPU](https://dev.to/jangwook_kim_e31e7291ad98/intel-openvino-20260-run-llms-on-npu-for-free-2mae)
- [Intel AI Playground releases](https://github.com/intel/AI-Playground/releases)
- [Ollama on Intel Arc / Meteor Lake guide](https://growlf.github.io/journal/Knowledge-Base/LLM/Ollama-Setup-Guide)
- [llama.cpp Vulkan benchmarks](https://github.com/ggml-org/llama.cpp/discussions/10879)
- [Framework forum: Intel iGPU token speeds](https://community.frame.work/t/sampling-of-token-speed-stock-ubuntu-26-10-7-3-kernel/85772)
- [M3 Pro LLM estimates](https://llmconfigurator.com/en/gpu/apple-m3-pro)
- [Gemma 4 announcement](https://blog.google/innovation-and-ai/technology/developers-tools/gemma-4/?hl=pt) and [Gemma releases](https://ai.google.dev/gemma/docs/releases?hl=en)
- [Google AI Pro benefits](https://support.google.com/googleone/answer/14534406), [9to5Google AI Pro features](https://9to5google.com/2026/04/11/google-ai-pro-ultra-features/), [Gemini CLI quotas](https://geminicli.com/docs/resources/quota-and-pricing), [Gemini CLI README (move to Antigravity CLI)](https://github.com/google-gemini/gemini-cli)
- [IPEX-LLM repo (archived)](https://github.com/intel/ipex-llm), [Intel Shared GPU Memory Override](https://www.intel.com/content/www/us/en/support/articles/000101789/graphics.html)
- [Local LLM models, December 2026](https://vdf.ai/resources/local-llm/)
- [Gemma on ai.google.dev](https://ai.google.dev/gemma), [Gemma with Ollama](https://ai.google.dev/gemma/docs/integrations/ollama), [Gemma with llama.cpp](https://ai.google.dev/gemma/docs/integrations/llama-cpp), [Gemini API Gemma models](https://ai.google.dev/gemma/docs/core/gemma_on_gemini_api)
- Hugging Face: [google/gemma-4-26B-A4B-it](https://huggingface.co/google/gemma-4-26B-A4B-it), [google/gemma-4-26B-A4B-it-qat-q4_0-gguf](https://huggingface.co/google/gemma-4-26B-A4B-it-qat-q4_0-gguf), [ggml-org/gemma-4-26B-A4B-it-GGUF](https://huggingface.co/ggml-org/gemma-4-26B-A4B-it-GGUF), [mlx-community/gemma-4-26b-a4b-it-4bit](https://huggingface.co/mlx-community/gemma-4-26b-a4b-it-4bit), [lmstudio-community/gemma-4-26B-A4B-it-MLX-4bit](https://huggingface.co/lmstudio-community/gemma-4-26B-A4B-it-MLX-4bit)
- [Kaggle: Gemma 4](https://www.kaggle.com/models/google/gemma-4)
- Ollama tags: [gemma4](https://ollama.com/library/gemma4/tags), [gemma4:26b-mlx](https://ollama.com/library/gemma4:26b-mlx); [Ollama issue #20170: MLX pull from Hugging Face fails](https://github.com/ollama/ollama/issues/20170)
