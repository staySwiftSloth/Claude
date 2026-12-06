# Scripts

## `verify-ollama-gemma4-macos.sh`

Checks that a Mac is ready to run Gemma 4 26B-A4B (`gemma4:26b`) in Ollama, and verifies where Ollama and the model came from. It only reads by default: `--pull` downloads the model and `--test` loads it. It runs on the bash 3.2 that ships with macOS and needs no extra tools.

```bash
chmod +x llm/scripts/verify-ollama-gemma4-macos.sh

# 1. Before installing: check a downloaded release file
llm/scripts/verify-ollama-gemma4-macos.sh --verify-file ~/Downloads/Ollama.dmg

# 2. After installing: check everything, download the MLX build of gemma4:26b if
#    it is missing (or if you only have the GGUF copy), then run a speed test
llm/scripts/verify-ollama-gemma4-macos.sh --pull --test

# Later runs: pin the Team ID it printed the first time, and skip re-hashing
llm/scripts/verify-ollama-gemma4-macos.sh --team-id <ID> --quick
```

| Section | What it checks | How |
| --- | --- | --- |
| 1. System | macOS 14+, Apple silicon (not Rosetta), RAM, GPU memory limit, free disk, Low Power Mode | `sw_vers`, `sysctl`, `df`, `pmset` |
| 2. Tools | Built-in commands, the `ollama` CLI, that macOS JavaScript works | `command -v`, `osascript` |
| 3. Ollama | Install origin (app, Homebrew or unknown), intact code signature, Apple Developer ID, bundle identifier, hardened runtime, Team ID (pinned or shown), Gatekeeper notarization, stapled ticket, version ≥ 0.20.0 (Gemma 4), ≥ 0.21.0 (Gemma 4 on MLX) and ≥ 0.40.0 (`gemma4:26b` on MLX by default), the MLX engine library (`libmlxc.dylib`), latest release | `codesign`, `spctl`, `stapler`, GitHub API |
| 4. Server | Running, same version as the CLI, `OLLAMA_HOST` not open to the network | `/api/version` |
| 5. Model | **Which tag gives the MLX build with your Ollama**, pulled (with `--pull`: downloaded MLX-only), family is gemma4, **which engine variant you have (MLX or llama.cpp) and whether the tag offers MLX**, local copy matches the Ollama registry, every model file re-hashed against its SHA-256 file name (a missing file fails), disk space before a pull | `/api/tags` (`runner`), `/api/show` (`manifests`), registry manifest, `ollama pull --runner mlx`, `shasum -a 256` |
| 6. Test (`--test`) | Generates 64 tokens, reports tokens/s, share of the model on the GPU, and which engine served it (`runner` from `/api/ps`, falling back to the server log) | `/api/generate`, `/api/ps`, `server.log` |

Exit status: `0` no failures (warnings allowed), `1` at least one failure, `2` bad usage. Every WARN and FAIL line comes with a `fix:` line.

**Running Gemma 4 on MLX (your M3 Pro)**
- From **Ollama 0.40.0**, models whose architecture the MLX runtime supports run on MLX automatically on Apple silicon, and the release notes list gemma4 ([v0.40.0 release](https://github.com/ollama/ollama/releases/tag/v0.40.0)). An MLX-capable tag is a *manifest list* with one variant per engine. On Apple silicon Ollama prefers `mlx`, then `llamacpp`, then `ggml`, and `ollama pull` downloads only the chosen variant.
- **Which tag the script picks** (when you do not pass `--model`), by the lower of the CLI and server versions:

  | Ollama | Tag | Pull command | Why |
  | --- | --- | --- | --- |
  | 0.40.0 and later | `gemma4:26b` | `ollama pull --runner mlx gemma4:26b` | the list has an MLX variant; `--runner mlx` makes the pull fail instead of fetching the GGUF one |
  | 0.21.0 to 0.39.x | `gemma4:26b-mlx` | `ollama pull gemma4:26b-mlx` | MLX runs safetensors models only, and `gemma4:26b` is GGUF here |
  | 0.20.x | none | none | Gemma 4 runs, but only as GGUF; update first |

- **If you pulled `gemma4:26b` before updating to 0.40, you still have the llama.cpp copy.** 0.40.2 upgraded old models in the background, but 0.40.3 paused that ([v0.40.2](https://github.com/ollama/ollama/releases/tag/v0.40.2), [v0.40.3](https://github.com/ollama/ollama/releases/tag/v0.40.3)). The script flags this, and `--pull` replaces it with the MLX build.
- Check by hand: `ollama ps` shows a **RUNNER** column, and `ollama show gemma4:26b` lists the runner and available runners. Ollama has no minimum memory for MLX in its code, so 36 GB is fine.

**Download the MLX build and validate it**

Easiest: `llm/scripts/verify-ollama-gemma4-macos.sh --pull`. It chooses the tag from the table above, downloads it, and then runs every check below. It stops with a fix if the Ollama server is off, the registry has no MLX build, the MLX engine is missing, or a file fails its hash. Without the script:

1. Make sure Ollama is running (`open -a Ollama`) and check the version: `ollama --version`.
2. Download:
   - 0.40.0 and later: `ollama pull --runner mlx gemma4:26b` (the flag is hidden from `--help`). Or call the API: `curl http://127.0.0.1:11434/api/pull -d '{"model":"gemma4:26b","runner":"mlx"}'`.
   - 0.21.0 to 0.39.x: `ollama pull gemma4:26b-mlx`.
   - Older: update Ollama first (menu bar icon, or ollama.com/download).
3. Confirm the engine: `ollama show gemma4:26b` should list runner `mlx`. After a first prompt, `ollama ps` should show `mlx` under RUNNER.
4. Validate the files. Ollama already hashes each file as it downloads and deletes any that do not match. To re-check what is on disk, every file in `~/.ollama/models/blobs` is named after its SHA-256:
   ```bash
   cd ~/.ollama/models/blobs
   for f in sha256-*; do h=$(shasum -a 256 "$f" | cut -d' ' -f1); [ "sha256-$h" = "$f" ] && echo "OK  $f" || echo "BAD $f"; done
   ```
   Files from other models are checked too; a `BAD` for the Gemma files means `ollama rm gemma4:26b` and pull again. The script does this only for files the model's manifest names, and also fails if a named file is missing (an incomplete download).
5. Compare the ID in `ollama list` with the tag's ID on [ollama.com/library/gemma4/tags](https://ollama.com/library/gemma4/tags). The script also compares the manifest with `registry.ollama.ai`.

**Where the MLX checks are in the code**

Script, `llm/scripts/verify-ollama-gemma4-macos.sh` (line numbers as committed; `grep -n` the function name if you edit it):

| What | Lines | Function |
| --- | --- | --- |
| Version thresholds (0.20.0, 0.21.0, 0.40.0) | 97-99 | settings |
| Tag and `--runner` choice by Ollama version | 597-610 | `pick_model` |
| Fix commands per version | 613-630 | `pull_cmd`, `mlx_fix` |
| Version-based messages in section 3 | 472-489 | `check_install` |
| MLX engine library (`libmlxc.dylib`) present, Metal 4 needs macOS 26 | 510-531 | `check_mlx_runtime` |
| CLI/server version used for the decision | 553-554 | `check_server` |
| Registry lists an MLX variant | 583-592, 862-868 | `fetch_registry`, `check_model` |
| MLX-only download and error mapping | 656-701 | `pull_model` |
| Replace a GGUF copy with the MLX build | 891-899 | `check_model` |
| Which engine the stored copy uses | 907-953 | `read_entry`, `probe_engine` |
| MLX pass, or warn/fail with the fix | 957-986 | `check_engine` |
| Pulled copy is held to MLX (fail, not warn) | 840-852 | `after_pull` |
| Copy matches the registry | 778-801 | `compare_registry` |
| Every file re-hashed, missing or bad file fails | 706-772 | `queue_of`, `verify_blobs` |
| Engine that actually served the prompt (`--test`) | 1038-1055 | `check_test` |

Ollama source that these rely on, at [v0.40.21](https://github.com/ollama/ollama/tree/v0.40.21) (the version thresholds were checked at each release tag):

| What | File:line |
| --- | --- |
| Apple silicon prefers mlx, then llamacpp, then ggml | [`manifest/manifest.go:854`](https://github.com/ollama/ollama/blob/v0.40.21/manifest/manifest.go#L854) |
| Runner names; "no compatible manifest found" | [`manifest/manifest.go:28-37`](https://github.com/ollama/ollama/blob/v0.40.21/manifest/manifest.go#L28-L37) |
| Every manifest carries `schemaVersion` (how the script tells manifests from weights) | [`manifest/manifest.go:44`](https://github.com/ollama/ollama/blob/v0.40.21/manifest/manifest.go#L44) |
| `PullModel` picks the variant; error when MLX is unavailable | [`server/images.go:1193`](https://github.com/ollama/ollama/blob/v0.40.21/server/images.go#L1193), [`:1247`](https://github.com/ollama/ollama/blob/v0.40.21/server/images.go#L1247) |
| SHA-256 check after download; "digest mismatch" | [`server/images.go:1300`](https://github.com/ollama/ollama/blob/v0.40.21/server/images.go#L1300), [`:1868-1870`](https://github.com/ollama/ollama/blob/v0.40.21/server/images.go#L1868-L1870) |
| Same check for MLX tensor files | [`transfer/download.go:301-343`](https://github.com/ollama/ollama/blob/v0.40.21/transfer/download.go#L301-L343) |
| `runner` in the pull API; in `/api/show` (`manifests`) | [`api/types.go:986`](https://github.com/ollama/ollama/blob/v0.40.21/api/types.go#L984-L986), [`:947-963`](https://github.com/ollama/ollama/blob/v0.40.21/api/types.go#L947-L963) |
| Hidden `--runner` flag on `ollama pull` | [`cmd/cmd.go:2717-2718`](https://github.com/ollama/ollama/blob/v0.40.21/cmd/cmd.go#L2717-L2718) |
| Where the MLX library is searched for; Metal 4 needs macOS 26 | [`mlx/dynamic.go:98`](https://github.com/ollama/ollama/blob/v0.40.21/mlx/dynamic.go#L98), [`:383`](https://github.com/ollama/ollama/blob/v0.40.21/mlx/dynamic.go#L383) |
| gemma4 registered for the MLX runner | [`mlxrunner/model/architectures/architectures.go:11`](https://github.com/ollama/ollama/blob/v0.40.21/mlxrunner/model/architectures/architectures.go#L11) |

Older releases: Gemma 4 arrived in v0.20.0 (`model/models/gemma4`), Gemma 4 on MLX in v0.21.0 (`x/models/gemma4`, safetensors only), and manifest lists, `--runner` and MLX by default in v0.40.0.

**What "verified" means here**
- **Ollama app:** Apple's notarization and the Developer ID signature are the independent checks. Ollama's Team ID is not published in its public build files, so the script shows the ID on the first run and you pin it with `--team-id` from then on. Any later change to the signer then fails.
- **Downloads:** `--verify-file` compares a `.dmg`, `.zip` or `.tgz` with the `sha256sum.txt` attached to the GitHub release, then checks Apple's signature and notarization. The checksum and the file both come from GitHub, which is why the Apple check matters.
- **Model:** Ollama stores each model file under its own SHA-256 hash, so re-hashing proves no file changed since the pull. Comparing the manifest with `registry.ollama.ai` confirms it is the published `gemma4:26b`. A mismatch usually means the tag was updated, and the script tells you to pull again.

**Testing:** linted with ShellCheck and run on Linux against stand-ins for the macOS commands (`sw_vers`, `sysctl`, `codesign`, `spctl`, `osascript`), a stand-in `ollama` that records its arguments and "downloads" a prepared model store, and a fake Ollama/registry/GitHub server. The model stores are real content-addressed files (a manifest list, its MLX child manifest, a config and tensor files), including a weight file that starts with `{` and names a digest, to prove it is not read as a manifest. Everything ran under **bash 3.2.57 built from Apple's open-source bash** (the shell macOS runs as `/bin/bash`), and the pull scenarios were repeated under bash 5. Scenarios: MLX copy healthy; not pulled; `--pull` on 0.40.3 (arguments `pull --runner mlx gemma4:26b`) and from an old GGUF copy; the three pull errors (no compatible manifest, MLX runtime missing, digest mismatch); a missing and a corrupted weight file; registry with no MLX build; 0.33.0 choosing `gemma4:26b-mlx`; 0.20.5 refusing to pull; no MLX library, and a Metal 4-only library on macOS 15 and 26; a pull that stores nothing; the earlier cases (corrupted GGUF, bad or unsigned downloads, wrong Team ID, Ollama missing, `--offline`, bad options). Only the shell matched a Mac in those runs: `sed`, `stat`, `date` and the macOS tools were still Linux versions or stand-ins, and no real download happened. It has not been run on a real Mac yet, so treat the first run on the M3 Pro as the real test.

**Assumptions to recheck as Ollama changes:** every threshold was read from Ollama's source at the release tag (0.20.0 Gemma 4, 0.21.0 Gemma 4 on MLX, 0.40.0 manifest lists, `--runner` and MLX by default). That `gemma4:26b` carries an MLX variant comes from the v0.40.0 release notes and the ollama.com tag pages (`gemma4:26b-mlx` is listed at 18 GB); this sandbox could not reach the Ollama registry, so the script checks it live on your Mac and says so if the registry lists no MLX variant. The `--runner` flag is hidden, so it could be renamed. The signing identifiers (`com.electron.ollama`, `ai.ollama.ollama`) and the model store layout (`manifests/` and `manifests-v2/`) come from Ollama's source code.
