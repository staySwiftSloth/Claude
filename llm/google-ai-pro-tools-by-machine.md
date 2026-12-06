# Google AI Pro tools on Windows (Core Ultra 9 185H, 32 GB) and macOS (M3 Pro, 36 GB)

Dec 6, 2026 · companion to [local-llm-hosting-185h-vs-m3pro.md](local-llm-hosting-185h-vs-m3pro.md)

## Bottom line

- **Every model in Google AI Pro runs in Google's cloud.** Both machines get the same models and the same limits. The hardware only matters for local open models such as Gemma 4. For those, the Mac is the better host (see the companion doc).
- **Daily setup on both machines:** the Gemini desktop app for chat and research, and **Google Antigravity** (IDE, desktop app and `agy` CLI) for coding.
- **Gemini CLI is no longer the AI Pro tool.** Since 18 June 2026, AI Pro accounts use **Antigravity CLI (`agy`)** instead. Gemini CLI now serves enterprise Code Assist licences ([Gemini CLI README](https://github.com/google-gemini/gemini-cli)).
- **Other models inside the plan:** Antigravity on AI Pro reportedly also offers **Claude Sonnet 5.5 and Claude Opus 5.5**. This comes from third-party reports, so check the model picker.
- **Locally:** Gemma 4 26B-A4B on the Mac, Gemma 4 E4B or 12B on the Windows laptop. Use local models for private, offline or unlimited work, and AI Pro for hard reasoning, long context and agentic coding.

> **How sure is this?** The container I researched from could not open Google's own pages (gemini.google, one.google.com, antigravity.google, ai.google.dev). Items marked ✅ come from primary sources I read in full: GitHub READMEs and docs from Google, Ollama, Intel, Apple MLX and LM Studio. Items marked ⚠️ come from search results that mostly cite third-party sites, and those sources sometimes disagree. Before you rely on a ⚠️ item, check it in the product's own model picker or plan page.

## 1. Models in Google AI Pro (US$19.99/month)

Google replaced the old "Pro" and "Flash" tiers with the element-named **Gemini 4** family in late 2026 ⚠️.

| Model | Released ⚠️ | Role (per secondary sources) ⚠️ | Gemini app on AI Pro ⚠️ | Antigravity on AI Pro ⚠️ |
| --- | --- | --- | --- | --- |
| **Gemini 4 Neon** | 18 Nov 2026 | Middle tier: balances depth and speed | Yes (listed on Google's subscriptions page) | Yes |
| **Gemini 4 Hydrogen** | 12 Nov 2026 | Fastest and cheapest | Yes, and on the free tier | Yes (free tier default) |
| **Gemini 4 Carbon** | 10 Nov 2026 | Most capable, for the hardest and longest tasks | Reportedly AI Ultra only | Reported on Pro, but sources conflict |
| **Gemini 4 Argon** | 13 Oct 2026 | First Gemini 4 release | Reportedly replaced by Neon in the app | Named in the Gemini CLI README as an Antigravity CLI model ✅. One source says it is being removed from Antigravity |
| **Deep Think** | n/a | Extended reasoning mode | No: AI Ultra only as of Oct 2026 | n/a |

**Other things AI Pro includes ⚠️:** a 1M-token context window, Deep Research, about 4x the free tier's usage in the Gemini app, 4x the standard NotebookLM limits, 1,000 Flow credits a month (Veo video), Gemini in Docs, Sheets and Drive, and 5 TB of storage.

**How usage limits work ⚠️:** Google now publishes multipliers ("4x free") rather than fixed prompt counts. Antigravity refreshes quota every **5 hours, up to a weekly cap**, and one source says the Gemini app moved to the same model in May 2026. On AI Pro, Antigravity lets you buy AI credits once the quota runs out.

**Other models available through AI Pro:**

| Model | Where | Details |
| --- | --- | --- |
| Claude Sonnet 5.5 / Claude Opus 5.5 (with a thinking variant) ⚠️ | Antigravity IDE and CLI | Third-party pricing guides say these are on AI Pro and Ultra. One says Claude and Gemini models have **separate** 5-hour and weekly meters, so switching models when one runs out can extend your day. Older Claude 4.6 and GPT-OSS-120B were removed from the free tier in Nov 2026 |
| Gemma 4 (E2B, E4B, 12B, 26B-A4B, 31B) | Your own machines | Google's open-weight models (Apache 2.0). They are not part of the plan, but they are Google's local option. Context is 128K for E2B/E4B and 256K for the rest ⚠️ ([model card](https://ai.google.dev/gemma/docs/core/model_card_4)) |

## 2. Cloud tools: what to install on each machine

Cloud tools run the same on both laptops. The 185H's 32 GB and the M3 Pro's 36 GB are both more than enough, because the models run on Google's servers. The table shows the differences that do exist (install method, OS version).

| Tool | Windows (185H) | macOS (M3 Pro) | Pros | Cons |
| --- | --- | --- | --- | --- |
| **Gemini app (web)** | Any browser | Any browser | New features land here first (Deep Research, Canvas, model picker). Nothing to install | It's a browser tab. Limits are shared with the desktop app |
| **Gemini desktop app** | Windows 10/11, since 10 Sep 2026. Hotkey Alt+Space ⚠️ | macOS 15+, since 15 Apr 2026. Hotkey Option+Space ⚠️ | Native, with a global hotkey for quick questions. Download from gemini.google/desktop | Newer than the web app. Google says more native features are still coming, so some web features may be missing |
| **Google Antigravity (IDE + Antigravity 2.0 desktop app)** | Windows 10+ ⚠️ | macOS 12 Monterey+ ⚠️ | Agent-first IDE with parallel agents. Offers Gemini 4 and Claude models. Quota refreshes every 5 h. MCP support | Quotas are dynamic and unpublished, with a weekly cap. The model lineup changes often (models removed at short notice) |
| **Antigravity CLI (`agy`)** ✅ replaces Gemini CLI for AI Pro | PowerShell installer or winget ⚠️ | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` or Homebrew ⚠️ | Terminal coding agent with your AI Pro login. Reads existing `GEMINI.md` and `AGENTS.md` files. `agy plugin import gemini` converts Gemini CLI extensions ⚠️ | MCP servers may need re-declaring by hand ⚠️. Shares quota with the IDE ⚠️ |
| **Gemini CLI (`gemini`)** ✅ | `npm install -g @google/gemini-cli` | `brew install gemini-cli` or npm | Open source, Node-based, identical on both OSes | **No longer accepts AI Pro logins.** Works only with a paid API key, Vertex AI or an enterprise Code Assist licence, and is "not optimized for Gemini 4+" ✅. Skip it unless you already pay for the API |
| **Gemini API CLI (`gemini-api`)** ✅ | Via its [GitHub releases](https://github.com/google-gemini/gemini-api-cli) | Same | Stateless commands that let scripts, CI or other agents (Claude Code, Codex, `agy`) call Gemini for text, media generation and file analysis | Not a coding agent. Needs an API key, **billed separately from AI Pro** |
| **Google AI Studio (web)** | Browser | Browser | AI Pro raises your daily quota in the AI Studio web UI (Playground and Build) ⚠️. Good for testing prompts and getting an API key | The subscription does **not** cover API-key usage, which is billed separately ⚠️ |
| **Jules (async GitHub agent)** | Browser | Browser | Runs coding tasks on GitHub repos in the cloud. Its published limits are 100 tasks/day and 15 concurrent on AI Pro ⚠️ | A Google developer-forum thread says Jules is being folded into Antigravity ⚠️ (not confirmed by Google). Don't build new workflows on it |
| **NotebookLM** | Browser or app | Browser or app | Research grounded in your own sources, audio overviews. 4x the standard limits on AI Pro ⚠️ | Weekly limits. Works only with the sources you upload |
| **Gemini Code Assist (VS Code / JetBrains)** | Extension | Extension | Inline completion and chat inside your existing editor | Status for AI Pro individuals is **unclear** after the June 2026 changes. The Gemini CLI README now describes Code Assist in enterprise terms ✅. Check whether it still accepts your AI Pro login before relying on it |

### Machine-specific notes

**Windows, Core Ultra 9 185H**
- Run `agy` in PowerShell or Windows Terminal. If your projects are Linux-based, install it inside WSL2 too, using the macOS/Linux install script.
- The iGPU and NPU don't affect any cloud tool. They only matter for local models (section 3).
- If your Dell has the optional RTX 4050/4060 (see the companion doc), that changes only the local side.

**macOS, M3 Pro**
- The Gemini desktop app needs macOS 15 or later. The M3 Pro supports it.
- Homebrew covers `agy` and, if you need it, `gemini-cli`.
- This is the better machine to run cloud agents and a local Ollama server side by side, because the extra unified memory leaves room for both.

## 3. Local tools and models (summary)

Full details, including the tool tables, Gemma 4 sizing and other open models, are in [local-llm-hosting-185h-vs-m3pro.md](local-llm-hosting-185h-vs-m3pro.md). In brief:

| | MacBook M3 Pro 36 GB (main host) | Windows Core Ultra 9 185H 32 GB (secondary) |
| --- | --- | --- |
| Memory the GPU can use | \~27 GB by default (raise it with `sysctl iogpu.wired_limit_mb`) | \~16 GB of shared iGPU memory. Intel's override feature officially needs Core Ultra Series 2+ ⚠️ |
| Recommended runtime | **Ollama** (uses Apple's MLX engine on Metal ✅), **LM Studio** (ships with the MLX engine ✅), `mlx-lm` for speed and fine-tuning ✅ | **LM Studio** or **Ollama** on Vulkan (on by default in Ollama on Windows ✅). Intel **AI Playground** and **OpenVINO GenAI** for the NPU (CPU/GPU/NPU ✅) |
| Avoid | n/a | **IPEX-LLM**: archived by Intel, unsupported, and flagged for known security issues ✅ |
| Best Google model | Gemma 4 26B-A4B (MoE) | Gemma 4 E4B or 12B. 26B-A4B only just fits |
| Best non-Google models | Qwen3.6-35B-A3B (general and coding), Qwen3-Coder-30B-A3B, gpt-oss-20b | gpt-oss-20b, Qwen 3.5 4B–9B. Small Qwen3 models (up to 8B) also run on the NPU |

Why the Mac wins locally: token speed is roughly memory bandwidth divided by the model's active size. The M3 Pro has about 150 GB/s and about 27 GB of GPU memory. The 185H has about 90–102 GB/s and about 16 GB.

## 4. Which tool for which job

| Job | Best tool | Machine |
| --- | --- | --- |
| Quick questions, writing, research | Gemini desktop app (Neon), or Deep Research on the web | Either |
| Agentic coding in a repo | Antigravity IDE or `agy`. Switch between Gemini 4 and Claude 5.5 when one model's quota runs out ⚠️ | Either. The Mac is better if you also run a local model |
| Reading large document sets | NotebookLM, or the Gemini app's 1M-token context | Either |
| Private or offline work, unlimited calls | Gemma 4 or Qwen through Ollama or LM Studio | Mac (main). Windows for models up to \~16 GB |
| Scripts or CI that call Gemini | `gemini-api` CLI or the Gemini API (pay-as-you-go, not covered by AI Pro) | Either |
| One local server for both laptops | Ollama on the Mac with `OLLAMA_HOST=0.0.0.0`, called from Windows over your LAN | Mac hosts, Windows connects |

## 5. Next steps

1. **Both machines:** install the Gemini desktop app and Antigravity. Sign in with the AI Pro account and note which models the pickers show you. That settles the ⚠️ model rows above.
2. **If you used Gemini CLI:** install `agy`, run `agy plugin import gemini`, and re-add your MCP servers. Then uninstall `gemini-cli`, unless you use it with a paid API key.
3. **Local:** follow the setup steps in the companion doc. Start with `ollama run gemma4:26b` on the Mac, and LM Studio (Vulkan) with Gemma 4 E4B on Windows.

## Sources

**Primary, read in full ✅**
- [Gemini CLI README: status banner and the move to Antigravity CLI](https://github.com/google-gemini/gemini-cli)
- [Gemini CLI quota and pricing doc (still lists AI Pro at 1,500 requests/day)](https://github.com/google-gemini/gemini-cli/blob/main/docs/resources/quota-and-pricing.md)
- [Ollama GPU docs (Metal, Vulkan on by default)](https://github.com/ollama/ollama/blob/main/docs/gpu.mdx), [Ollama Windows docs](https://github.com/ollama/ollama/blob/main/docs/windows.mdx), [Ollama FAQ (MLX on Metal)](https://github.com/ollama/ollama/blob/main/docs/faq.mdx)
- [IPEX-LLM README (archived, known security issues)](https://github.com/intel/ipex-llm)
- [OpenVINO GenAI README](https://github.com/openvinotoolkit/openvino.genai), [mlx-lm README](https://github.com/ml-explore/mlx-lm), [LM Studio mlx-engine README](https://github.com/lmstudio-ai/mlx-engine)

**Secondary (via search) ⚠️**
- Google AI Pro plan: [Google subscriptions page](https://gemini.google/sm/subscriptions/?hl=en-GB), [Google AI plans in AI Studio](https://ai.google.dev/gemini-api/docs/google-ai-plans), [Google One help](https://support.google.com/googleone/answer/14534406), [9to5Google](https://9to5google.com/2026/04/11/google-ai-pro-ultra-features/), [NotebookLM limits](https://support.google.com/notebooklm/answer/17670842)
- Gemini 4 models: [Google Cloud model versions](https://docs.cloud.google.com/gemini-enterprise-agent-platform/models/model-versions), [aiagentskit Gemini 4 overview](https://aiagentskit.com/blog/google-gemini-4-models/), [oakmega Gemini 4](https://oakmega.com/en/blog/gemini-4)
- Usage limits: [ai-toolbox Gemini limits 2026](https://www.ai-toolbox.co/gemini-management-and-productivity/gemini-usage-limits-2026), [whizi AI Pro limits](https://whizi.io/resources/google-ai-pro-limits/)
- Antigravity: [Wikipedia](https://en.wikipedia.org/wiki/Google_Antigravity), [fastero Antigravity guide](https://fastero.com/blog/google-antigravity), [limitdigest quotas](https://limitdigest.com/guides/antigravity-limits-explained/), [enjoy.dev Pro vs Ultra](https://enjoy.dev/blog/google-ai-pro-vs-ultra-antigravity/), [cloudzero pricing](https://www.cloudzero.com/blog/google-antigravity-pricing/)
- Antigravity CLI: [computingforgeeks install guide](https://computingforgeeks.com/install-antigravity-cli-linux-macos-windows/), [continuumcode agy guide](https://continuumcode.ai/guides/antigravity-cli/), [toolsbase migration guide](https://toolsbase.dev/en/blog/gemini-cli-to-antigravity-migration)
- Gemini desktop apps: [Google blog, Windows](https://blog.google/innovation-and-ai/products/gemini-app/gemini-app-now-on-windows/), [Google blog, macOS](https://blog.google/innovation-and-ai/products/gemini-app/gemini-app-now-on-mac-os/), [Workspace Updates, Windows](https://workspaceupdates.googleblog.com/2026/09/the-gemini-desktop-app-is-now-available-for-Windows.html)
- Jules: [Jules usage limits](https://jules.google/docs/usage-limits/), [forum: Jules discontinuation](https://discuss.ai.google.dev/t/jules-discontinuation/197011)
- AI Studio: [Google blog, AI Studio for Google One](https://blog.google/innovation-and-ai/technology/developers-tools/google-one-ai-studio/)
- Gemma 4: [model card](https://ai.google.dev/gemma/docs/core/model_card_4), [Gemma 4 announcement](https://blog.google/innovation-and-ai/technology/developers-tools/gemma-4/)
- Intel iGPU: [Intel Shared GPU Memory Override](https://www.intel.com/content/www/us/en/support/articles/000101789/graphics.html), [OpenArc 185H benchmarks](https://github.com/SearchSavior/OpenArc/issues/43), [Intel AI Playground](https://game.intel.com/stories/introducing-ai-playground/)
- Mac local: [M3 Pro 36 GB model picks](https://willitrunai.com/macs/m3-pro-36gb), [MLX vs llama.cpp benchmarks](https://yage.ai/share/mlx-apple-silicon-en-20260331.html)
- Other open models: [32 GB RAM picks](https://openclawdc.com/blog/best-local-llms-32gb-ram/), [Qwen3.6 vs Gemma 4 MoE](https://specpicks.com/reviews/qwen36-35b-a3b-vs-gemma4-26b-a4b-2026)
