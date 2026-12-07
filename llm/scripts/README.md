# Scripts

Two scripts for running Gemma 4 on Ollama's MLX engine on an Apple silicon Mac. The default is the small E2B build, `gemma4:e2b-mlx` (7.5 GB). Pass `--model gemma4:26b` (or `e4b-mlx`, `12b-mlx`, `31b-mlx`) to check a bigger size:

1. `install-ollama-macos.sh` installs a verified Ollama and saves its Team ID.
2. `verify-ollama-gemma4-macos.sh` checks the Mac, Ollama and the model, and downloads the MLX build.

Both share these settings (top of each script):

| Setting | Value | Meaning |
| --- | --- | --- |
| `MIN_MACOS_MAJOR` | 27 | macOS 27 or later |
| `MIN_OLLAMA` | 0.40.0 | required: `ollama pull` takes `--runner mlx` |
| `MLX_GEMMA4_OLLAMA` / `MLX_GEMMA4_MODEL` | 0.40.0 / `gemma4:e2b-mlx` | the default tag, pulled with `--runner mlx` |
| `REC_OLLAMA` | 0.40.21 | installed by the installer when the installed Ollama is below the minimum |
| `MIN_RAM_GB` / `REC_RAM_GB` / `MODEL_GB_DEFAULT` | set per model by `sizes_for` (table below) | verify script only |
| `DISK_HEADROOM_GB` | 5 | verify script only: spare disk on top of the download |

Per-model figures in the verify script (`sizes_for`). Download sizes are from the [ollama.com tag list](https://ollama.com/library/gemma4/tags):

| Model | Download | Min RAM | Recommended RAM |
| --- | --- | --- | --- |
| `gemma4:e2b-mlx` (default) | 7.5 GB (8) | 8 GB | 16 GB |
| `gemma4:e4b-mlx` | 9.5 GB (10) | 12 GB | 16 GB |
| `gemma4:12b-mlx` | 7.7 GB (8) | 16 GB | 24 GB |
| `gemma4:26b` / `26b-mlx` | 16–19 GB (19) | 24 GB | 32 GB |
| `gemma4:31b-mlx` | 19 GB (20) | 32 GB | 48 GB |

The live registry manifest for `gemma4:e2b-mlx` (checked 2026-12-07) is a plain MLX manifest: 2,073 files, 7.48 GB, ID `f4a8449d1781`. It has no `runner` field, so `--runner mlx` is accepted (Ollama rejects it only when a plain manifest names a different runner, `server/images.go` `PullModel`).
| `KNOWN_TEAM_ID` | `3MU9H2V9Y9` | Ollama's Apple Team ID, read from the signature of the official v0.40.21 `Ollama-darwin.zip` (app, CLI and MLX library all carry it). Used when nothing else is set |
| `TEAM_ID_FILE` | `~/.config/ollama-gemma4/team-id` | the ID the installer saved after verifying the app. Order of precedence: `--team-id`, `OLLAMA_EXPECTED_TEAM_ID`, this file, `KNOWN_TEAM_ID` |

## `install-ollama-macos.sh`

```bash
chmod +x llm/scripts/install-ollama-macos.sh
llm/scripts/install-ollama-macos.sh            # install 0.40.21 if Ollama.app is missing or older than 0.40.0
llm/scripts/install-ollama-macos.sh --force    # install 0.40.21 even if a newer-than-minimum Ollama is there
```

Options: `--version X.Y.Z` (must be 0.40.0 or later; default is the latest GitHub release, read from `github.com/ollama/ollama/releases/latest`, or 0.40.21 if GitHub cannot be reached), `--force`, `--debug` (print every command with its line number to stderr; both scripts take it), `--team-id ID` (expected signer; default `KNOWN_TEAM_ID`), `--dir PATH` (default `/Applications`).

What it does:
1. Checks macOS 27+, Apple silicon (not under Rosetta), built-in tools, that the install folder is writable, and free disk. It reads the version of `Ollama.app` in the install folder. An `ollama` elsewhere on PATH (Homebrew, a copied binary) is reported but never counts as installed, because it cannot be checked as Ollama's notarized app.
2. If the `Ollama.app` in the install folder is already 0.40.0 or later (its version is read from `Info.plist`; an `ollama` elsewhere on PATH never counts), it does not reinstall. It verifies that app and saves its Team ID.
3. Otherwise it downloads `Ollama-darwin.zip` and `sha256sum.txt` from the GitHub release and compares the SHA-256.
4. It unpacks the zip and checks the app: intact code signature, Developer ID, bundle identifier `com.electron.ollama`, Gatekeeper notarization, the expected Team ID, and the version in `Info.plist` matching the one asked for.
5. It quits a running Ollama and moves the old app aside, to `Ollama.app.previous-<time>` in the install folder, then copies the new one in. It then moves the old app to the Trash. Nothing is deleted with `rm` before the new copy is in place. If the copy or its signature check fails, the old app is put back. If macOS refuses the move, the script stops before changing anything and names the fix (App Management permission for Terminal, or dragging the app to the Trash yourself).
6. It opens Ollama, waits up to 30 s for the server, and writes the Team ID to `~/.config/ollama-gemma4/team-id` (mode 600).

To see the Team ID on your Mac: `cat ~/.config/ollama-gemma4/team-id`, or `codesign -dv /Applications/Ollama.app 2>&1 | grep TeamIdentifier`.

Any failure before step 5 stops with "Nothing was installed." Exit status: `0` done, `1` failure, `2` bad usage.

## `verify-ollama-gemma4-macos.sh`

Checks that a Mac is ready to run Gemma 4 (default `gemma4:e2b-mlx`) in Ollama, and verifies where Ollama and the model came from. It only reads by default: `--pull` downloads the model and `--test` loads it. It runs on the bash 3.2 that ships with macOS and needs no extra tools.

```bash
chmod +x llm/scripts/verify-ollama-gemma4-macos.sh

# Optional: check a release file you downloaded yourself
llm/scripts/verify-ollama-gemma4-macos.sh --verify-file ~/Downloads/Ollama.dmg

# After install-ollama-macos.sh: check everything, download the MLX build of
# gemma4:e2b-mlx if it is missing (or if you only have the GGUF copy), then run a speed test.
# The Team ID the installer saved is checked automatically.
llm/scripts/verify-ollama-gemma4-macos.sh --pull --test

# Later runs: skip re-hashing the model files
llm/scripts/verify-ollama-gemma4-macos.sh --quick
```

| Section | What it checks | How |
| --- | --- | --- |
| 1. System | macOS 27+, Apple silicon (not Rosetta), RAM, GPU memory limit, free disk, Low Power Mode | `sw_vers`, `sysctl`, `df`, `pmset` |
| 2. Tools | Built-in commands, the `ollama` CLI, that macOS JavaScript works | `command -v`, `osascript` |
| 3. Ollama | Install origin (app, Homebrew or unknown), intact code signature, Apple Developer ID, bundle identifier, hardened runtime, Team ID (pinned or shown), Gatekeeper notarization, stapled ticket, version ≥ 0.40.0 required (fails below, pointing to the installer), 0.40.21 recommended, the MLX engine library (`libmlxc.dylib`), latest release | `codesign`, `spctl`, `stapler`, GitHub API |
| 4. Server | Running, same version as the CLI, `OLLAMA_HOST` not open to the network | `/api/version` |
| 5. Model | **The MLX build of the model (default `gemma4:e2b-mlx`)**, pulled (with `--pull`: downloaded MLX-only), family is gemma4, **which engine variant you have (MLX or llama.cpp) and whether the tag offers MLX**, local copy matches the Ollama registry, every model file re-hashed against its SHA-256 file name (a missing file fails), disk space before a pull | `/api/tags` (`runner`), `/api/show` (`manifests`), registry manifest, `ollama pull --runner mlx`, `shasum -a 256` |
| 6. Test (`--test`) | Generates 64 tokens, reports tokens/s, share of the model on the GPU, and which engine served it (`runner` from `/api/ps`, falling back to the server log) | `/api/generate`, `/api/ps`, `server.log` |

Exit status: `0` no failures (warnings allowed), `1` at least one failure, `2` bad usage. Every WARN and FAIL line comes with a `fix:` line.

**Running Gemma 4 on MLX (your M3 Pro)**
- From **Ollama 0.40.0**, models whose architecture the MLX runtime supports run on MLX automatically on Apple silicon, and the release notes list gemma4 ([v0.40.0 release](https://github.com/ollama/ollama/releases/tag/v0.40.0)). An MLX-capable tag is a *manifest list* with one variant per engine. On Apple silicon Ollama prefers `mlx`, then `llamacpp`, then `ggml`, and `ollama pull` downloads only the chosen variant.
- **What the script pulls** (when you do not pass `--model`), judged by the lower of the CLI and server versions:

  | Ollama | Tag | Pull command |
  | --- | --- | --- |
  | 0.40.0 and later | `gemma4:e2b-mlx` | `ollama pull --runner mlx gemma4:e2b-mlx` (`--runner mlx` makes the pull fail instead of fetching a GGUF build) |
  | 0.40.0 and later, `--model gemma4:26b` | `gemma4:26b` | `ollama pull --runner mlx gemma4:26b` (picks the MLX variant of the manifest list) |
  | older | none | run `install-ollama-macos.sh` first (installs 0.40.21) |

  Before 0.40, MLX needed a separate `gemma4:26b-mlx` tag (0.21.0 to 0.39.x). This setup no longer supports that, because it requires 0.40.0.

- **For `gemma4:26b`: if you pulled it before updating to 0.40, you still have the llama.cpp copy.** 0.40.2 upgraded old models in the background, but 0.40.3 paused that ([v0.40.2](https://github.com/ollama/ollama/releases/tag/v0.40.2), [v0.40.3](https://github.com/ollama/ollama/releases/tag/v0.40.3)). The script flags this, and `--pull` replaces it with the MLX build.
- Check by hand: `ollama ps` shows a **RUNNER** column, and `ollama show gemma4:26b` lists the runner and available runners. Ollama has no minimum memory for MLX in its code, so 36 GB is fine.

**Download the MLX build and validate it**

Easiest: `llm/scripts/verify-ollama-gemma4-macos.sh --pull`. It chooses the tag from the table above, downloads it, and then runs every check below. It stops with a fix if the Ollama server is off, the registry has no MLX build, the MLX engine is missing, or a file fails its hash. Without the script:

1. Make sure Ollama is running (`open -a Ollama`) and check the version: `ollama --version`.
2. Download:
   - 0.40.0 and later: `ollama pull --runner mlx gemma4:e2b-mlx` (the flag is hidden from `--help`). Or call the API: `curl http://127.0.0.1:11434/api/pull -d '{"model":"gemma4:e2b-mlx","runner":"mlx"}'`.
   - Older: run `llm/scripts/install-ollama-macos.sh` first.
3. Confirm the engine: `ollama show gemma4:e2b-mlx` should list runner `mlx`. After a first prompt, `ollama ps` should show `mlx` under RUNNER.
4. Validate the files. Ollama already hashes each file as it downloads and deletes any that do not match. To re-check what is on disk, every file in `~/.ollama/models/blobs` is named after its SHA-256:
   ```bash
   cd ~/.ollama/models/blobs
   for f in sha256-*; do h=$(shasum -a 256 "$f" | cut -d' ' -f1); [ "sha256-$h" = "$f" ] && echo "OK  $f" || echo "BAD $f"; done
   ```
   Files from other models are checked too; a `BAD` for the Gemma files means `ollama rm gemma4:e2b-mlx` and pull again. The script does this only for files the model's manifest names, and also fails if a named file is missing (an incomplete download).
5. Compare the ID in `ollama list` with the tag's ID on [ollama.com/library/gemma4/tags](https://ollama.com/library/gemma4/tags). The script also compares the manifest with `registry.ollama.ai`.

**Where the MLX checks are in the code**

Script, `llm/scripts/verify-ollama-gemma4-macos.sh` (line numbers as committed; `grep -n` the function name if you edit it):

| What | Lines | Function |
| --- | --- | --- |
| Settings: default model, macOS, Ollama minimum/recommended, MLX tag, disk headroom, Team ID (known, saved) | 91-123 | settings |
| RAM and download size per model | 231-240 | `sizes_for` |
| Tag and `--runner` choice by Ollama version | 625-636 | `pick_model` |
| Fix commands per version | 639-654 | `pull_cmd`, `mlx_fix` |
| Version-based messages in section 3 | 504-518 | `check_install` |
| MLX engine library (`libmlxc.dylib`) present, Metal 4 needs macOS 26 | 539-560 | `check_mlx_runtime` |
| CLI/server version used for the decision | 582-583 | `check_server` |
| Registry lists an MLX variant | 612-621, 888-891 | `fetch_registry`, `check_model` |
| MLX-only download and error mapping | 680-725 | `pull_model` |
| Replace a GGUF copy with the MLX build | 914-925 | `check_model` |
| Which engine the stored copy uses | 931-977 | `read_entry`, `probe_engine` |
| MLX pass, or warn/fail with the fix | 981-1010 | `check_engine` |
| Pulled copy is held to MLX (fail, not warn) | 864-876 | `after_pull` |
| Copy matches the registry | 802-825 | `compare_registry` |
| Every file re-hashed, missing or bad file fails | 730-796 | `queue_of`, `verify_blobs` |
| Engine that actually served the prompt (`--test`) | 1052-1081 | `check_test` |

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

History: Gemma 4 arrived in v0.20.0 (`model/models/gemma4`), Gemma 4 on MLX in v0.21.0 (`x/models/gemma4`, safetensors only), and manifest lists, `--runner` and MLX by default in v0.40.0, which is why 0.40.0 is the minimum here.

**What "verified" means here**
- **Ollama app:** Apple's notarization and the Developer ID signature are the independent checks. The Team ID the scripts expect (`3MU9H2V9Y9`) comes from the signature of the official GitHub release, the same source as the download, so it protects against a changed or substituted build after release, not against a compromised release. The certificate names the signer "Infra Technologies, Inc"; the scripts do not check that name, only the Team ID. Any later change of signer fails the check.
- **Downloads:** `--verify-file` compares a `.dmg`, `.zip` or `.tgz` with the `sha256sum.txt` attached to the GitHub release, then checks Apple's signature and notarization. The checksum and the file both come from GitHub, which is why the Apple check matters.
- **Model:** Ollama stores each model file under its own SHA-256 hash, so re-hashing proves no file changed since the pull. Comparing the manifest with `registry.ollama.ai` confirms it is the published `gemma4:26b`. A mismatch usually means the tag was updated, and the script tells you to pull again.

**Testing:** linted with ShellCheck and run on Linux against stand-ins for the macOS commands (`sw_vers`, `sysctl`, `codesign`, `spctl`, `osascript`), a stand-in `ollama` that records its arguments and "downloads" a prepared model store, and a fake Ollama/registry/GitHub server. The model stores are real content-addressed files (a manifest list, its MLX child manifest, a config and tensor files), including a weight file that starts with `{` and names a digest, to prove it is not read as a manifest. Everything ran under **bash 3.2.57 built from Apple's open-source bash** (the shell macOS runs as `/bin/bash`), and the pull scenarios were repeated under bash 5. Scenarios (all on a stand-in macOS 27.1, plus one on 26.2 that fails; the latest runs also used BWK awk and a POSIX-only sed, as on macOS): `gemma4:e2b-mlx` healthy, pulled with `pull --runner mlx gemma4:e2b-mlx`, a corrupted weight file, 8 GB RAM (warn) and 4 GB (fail), and `--test`; `--model gemma4:26b` at 36 GB and 24 GB; MLX copy healthy; Team ID read from the saved file, matching and not matching; a 0.30.1 CLI failing the 0.40.0 minimum and pointing to the installer; 0.40.3 passing with the 0.40.21 recommendation; `--pull` on 0.40.3 (arguments `pull --runner mlx gemma4:26b`) and from an old GGUF copy; the three pull errors (no compatible manifest, MLX runtime missing, digest mismatch); a missing and a corrupted weight file; registry with no MLX build; no MLX library, and a Metal 4-only library on macOS 15 and 26; a pull that stores nothing; the earlier cases (corrupted GGUF, bad or unsigned downloads, wrong Team ID, Ollama missing, `--offline`, bad options). Only the shell matched a Mac in those runs: `sed`, `stat`, `date` and the macOS tools were still Linux versions or stand-ins, and no real download happened. The installer was tested the same way, with a fake GitHub release (a zip and `sha256sum.txt`): 0.33.0 upgraded to 0.40.21 with the Team ID saved (mode 600); 0.40.21 already there, not reinstalled but verified and pinned; nothing installed with only a PATH `ollama`; `--force`; macOS 15.5 refused; Rosetta refused; a pinned Team ID that does not match (old app left in place); a tampered zip (SHA mismatch); an unnotarized and a broken-signature app; `--version 0.39.0` refused. The read-only install folder case could not be tested because the sandbox runs as root. Neither script has been run on a real Mac yet, so treat the first runs on the M3 Pro as the real test.

**Assumptions to recheck as Ollama changes:** the 0.40.0 minimum was read from Ollama's source at the release tag (manifest lists, `--runner` and MLX by default). macOS 27 is this setup's own requirement; Ollama's MLX engine itself needs macOS 26 for Metal 4 libraries. That `gemma4:26b` carries an MLX variant comes from the v0.40.0 release notes and the ollama.com tag pages (`gemma4:26b-mlx` is listed at 18 GB); checked against the live registry on 2026-12-06: `registry.ollama.ai/v2/library/gemma4/manifests/26b` is a manifest list with two variants, `llamacpp` (gguf) and `mlx` (safetensors), and the separate `gemma4:26b-mlx` tag is a plain MLX manifest of 1,072 files, 18.3 GB. The script still checks the registry live on your Mac and says so if the MLX variant disappears. The `--runner` flag is hidden, so it could be renamed. The signing identifiers (`com.electron.ollama`, `ai.ollama.ollama`) and the model store layout (`manifests/` and `manifests-v2/`) come from Ollama's source code.
