# Scripts

## `verify-ollama-gemma4-macos.sh`

Checks that a Mac is ready to run Gemma 4 26B-A4B (`gemma4:26b`) in Ollama, and verifies where Ollama and the model came from. It only reads by default: `--pull` downloads the model and `--test` loads it. It runs on the bash 3.2 that ships with macOS and needs no extra tools.

```bash
chmod +x llm/scripts/verify-ollama-gemma4-macos.sh

# 1. Before installing: check a downloaded release file
llm/scripts/verify-ollama-gemma4-macos.sh --verify-file ~/Downloads/Ollama.dmg

# 2. After installing: check everything, pull the model if missing, run a speed test
llm/scripts/verify-ollama-gemma4-macos.sh --pull --test

# Later runs: pin the Team ID it printed the first time, and skip re-hashing
llm/scripts/verify-ollama-gemma4-macos.sh --team-id <ID> --quick
```

| Section | What it checks | How |
| --- | --- | --- |
| 1. System | macOS 14+, Apple silicon (not Rosetta), RAM, GPU memory limit, free disk, Low Power Mode | `sw_vers`, `sysctl`, `df`, `pmset` |
| 2. Tools | Built-in commands, the `ollama` CLI, that macOS JavaScript works | `command -v`, `osascript` |
| 3. Ollama | Install origin (app, Homebrew or unknown), intact code signature, Apple Developer ID, bundle identifier, hardened runtime, Team ID (pinned or shown), Gatekeeper notarization, stapled ticket, version ≥ 0.20.0 (Gemma 4) and ≥ 0.30.0 (MLX), latest release | `codesign`, `spctl`, `stapler`, GitHub API |
| 4. Server | Running, same version as the CLI, `OLLAMA_HOST` not open to the network | `/api/version` |
| 5. Model | Pulled, family is gemma4, local manifest matches the Ollama registry, every model file re-hashed against its SHA-256 file name, disk space before a pull | `/api/tags`, registry manifest, `shasum -a 256` |
| 6. Test (`--test`) | Generates 64 tokens, reports tokens/s, share of the model on the GPU, and which engine (MLX or llama.cpp) the server log shows | `/api/generate`, `/api/ps`, `server.log` |

Exit status: `0` no failures (warnings allowed), `1` at least one failure, `2` bad usage. Every WARN and FAIL line comes with a `fix:` line.

**What "verified" means here**
- **Ollama app:** Apple's notarization and the Developer ID signature are the independent checks. Ollama's Team ID is not published in its public build files, so the script shows the ID on the first run and you pin it with `--team-id` from then on. Any later change to the signer then fails.
- **Downloads:** `--verify-file` compares a `.dmg`, `.zip` or `.tgz` with the `sha256sum.txt` attached to the GitHub release, then checks Apple's signature and notarization. The checksum and the file both come from GitHub, which is why the Apple check matters.
- **Model:** Ollama stores each model file under its own SHA-256 hash, so re-hashing proves no file changed since the pull. Comparing the manifest with `registry.ollama.ai` confirms it is the published `gemma4:26b`. A mismatch usually means the tag was updated, and the script tells you to pull again.

**Testing:** linted with ShellCheck and run on Linux against stand-ins for the macOS commands (`sw_vers`, `sysctl`, `codesign`, `spctl`, `osascript`) and a fake Ollama/registry/GitHub server. That covered 22 scenarios, including a corrupted model file, an unsigned or un-notarized app, a wrong Team ID, an old Ollama, Rosetta and a tampered download. The main scenarios (healthy setup, `--test`, `--pull` succeeding and failing, model not pulled, corrupted model file, good and tampered `.dmg`, `.zip`, wrong Team ID, Ollama missing, `--offline`, bad options, `--help`) were also run under **bash 3.2.57 built from Apple's open-source bash** (the shell macOS runs as `/bin/bash`), with the same results as under bash 5. Only the shell matched a Mac in that run: `sed`, `stat`, `date` and the macOS tools were still Linux versions or stand-ins. It has not been run on a real Mac yet, so treat the first run on the M3 Pro as the real test.

**Assumptions to recheck as Ollama changes:** the version minimums (0.20.0 for Gemma 4, 0.30.0 for MLX) come from release write-ups. The signing identifiers (`com.electron.ollama`, `ai.ollama.ollama`) and the model store layout (`manifests/` and `manifests-v2/`) come from Ollama's source code.
