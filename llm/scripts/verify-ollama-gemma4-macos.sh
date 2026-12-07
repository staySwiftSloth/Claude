#!/bin/bash
#
# verify-ollama-gemma4-macos.sh
#
# Checks that a Mac is ready to run Gemma 4 (default: the small E2B build) in Ollama on Apple's MLX
# engine, downloads the MLX build that the installed Ollama can run (--pull),
# and verifies where Ollama and the model came from:
#
#   1. System   macOS version, Apple silicon (not Rosetta), RAM, GPU memory
#               limit, free disk, Low Power Mode
#   2. Tools    the built-in commands these checks use, and the ollama CLI
#   3. Ollama   install origin, Apple code signature, notarization, Team ID,
#               version (Gemma 4 and MLX minimums), the MLX engine library,
#               latest release
#   4. Server   running, same version as the CLI, not exposed to the network
#   5. Model    which tag gives the MLX build with this Ollama, pulled (or
#               pulls it with --pull), which engine variant you have (MLX or
#               GGUF), matches the Ollama registry, and every model file
#               re-hashed against the SHA-256 it is named after
#   6. Test     (only with --test) loads the model, measures tokens/second,
#               how much of it runs on the GPU and which engine served it
#
# The build it uses on Apple silicon: MLX_GEMMA4_MODEL (gemma4:e2b-mlx, 7.5 GB),
# pulled with --runner mlx so the pull fails rather than fetch a GGUF build.
# --model gemma4:26b (or e4b, 12b, 31b) checks a bigger size, with its own RAM
# and disk figures (see sizes_for).
# That needs Ollama MIN_OLLAMA (0.40.0) or later; below it the script fails and
# points to install-ollama-macos.sh, which installs REC_OLLAMA (0.40.21).
#
# By default the script only reads: it changes nothing. --pull downloads the
# model and --test loads it into memory. Written for the bash 3.2 that ships
# with macOS; it needs nothing that macOS does not already include.
#
# Usage: verify-ollama-gemma4-macos.sh [options]
#   --model NAME        model to check (default: gemma4:e2b-mlx, the small MLX build)
#   --pull              pull the model if it is missing, or if a GGUF copy
#                       is stored where the MLX build was picked
#   --test              run a short prompt and report speed and GPU use
#   --quick             skip re-hashing the model files (saves ~30-60 s)
#   --verify-file PATH  verify a downloaded Ollama.dmg, Ollama-darwin.zip or
#                       ollama-darwin.tgz against the release's sha256sum.txt
#                       and Apple's signature and notarization, then exit
#   --release vX.Y.Z    release to check --verify-file against
#                       (default: the installed version, else the latest)
#   --team-id ID        Apple Team ID you expect Ollama to be signed with
#                       (or set OLLAMA_EXPECTED_TEAM_ID; install-ollama-macos.sh
#                       saves it to ~/.config/ollama-gemma4/team-id, read here)
#   --offline           skip the checks that need the internet
#   --debug             print every command as it runs (to stderr), to see
#                       exactly where and why something failed
#   -h, --help          show this help
#
# Exit status: 0 no failures, 1 at least one failure, 2 bad usage.
#
# Sources (github.com/ollama/ollama at the release tags named; file and line
# references are in llm/scripts/README.md):
#   macOS 14+ ............ docs/macos.mdx
#   Signing identifiers .. scripts/build_darwin.sh
#   sha256sum.txt ........ .github/workflows/release.yaml
#   Model store layout ... manifest/paths.go
#   Gemma 4 .............. v0.20.0 adds model/models/gemma4 (GGUF)
#   Gemma 4 on MLX ....... v0.21.0 adds x/models/gemma4 for the MLX runner,
#                          which runs safetensors models only (IsMLX); this
#                          setup requires 0.40.0, where gemma4:26b has an MLX
#                          variant, and recommends 0.40.21
#   MLX by default ....... v0.40.0: a tag can be a manifest list with one
#                          variant per engine; Apple silicon prefers mlx,
#                          then llamacpp, then ggml, and a pull fetches only
#                          that one (manifest/manifest.go runnerPreferences,
#                          server/images.go PullModel). The pull API's
#                          "runner" field and the hidden --runner flag ask for
#                          one engine. /api/tags, /api/show and /api/ps report
#                          the runner (api/types.go). Release notes: "on
#                          Apple Silicon, model architectures supported by
#                          the MLX runtime will automatically run on MLX".
#   MLX engine library ... libmlxc.dylib, in an mlx_metal_v* folder next to
#                          the ollama binary (the app's Contents/Resources);
#                          Metal 4 builds need macOS 26 (mlx/dynamic.go)
#   Old copies ........... v0.40.2 upgraded older local models in the
#                          background; v0.40.3 paused that, so a copy pulled
#                          before 0.40 stays GGUF until pulled again.
#   Download checks ...... Ollama hashes every file as it downloads and
#                          deletes any that does not match its SHA-256
#                          (server/images.go verifyBlob, transfer/download.go)
#   Model sizes come from the ollama.com tag page and registry manifests:
#   gemma4:e2b-mlx 7.5 GB (2073 files, plain MLX manifest), gemma4:26b 16-19 GB,
#   gemma4:26b-mlx 18 GB.

# ---------------------------------------------------------------- settings --

MODEL="gemma4:e2b-mlx"
MODEL_AUTO=1   # pick the MLX build for the installed Ollama; 0 once --model is given
DO_PULL=0
DO_TEST=0
QUICK=0
OFFLINE=0
VERIFY_FILE=""
RELEASE=""
# Ollama's Apple Team ID (read from the signature of the official v0.40.21
# release; the same value install-ollama-macos.sh uses). Order: --team-id,
# OLLAMA_EXPECTED_TEAM_ID, the ID install-ollama-macos.sh saved, then this one.
KNOWN_TEAM_ID="3MU9H2V9Y9"
TEAM_ID_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/ollama-gemma4/team-id"
EXPECTED_TEAM_ID="${OLLAMA_EXPECTED_TEAM_ID:-}"; TEAM_ID_SRC="OLLAMA_EXPECTED_TEAM_ID"
if [ -z "$EXPECTED_TEAM_ID" ] && [ -f "$TEAM_ID_FILE" ]; then
  EXPECTED_TEAM_ID=$(tr -cd 'A-Z0-9' < "$TEAM_ID_FILE"); TEAM_ID_SRC="saved by install-ollama-macos.sh"
fi
if [ -z "$EXPECTED_TEAM_ID" ]; then EXPECTED_TEAM_ID=$KNOWN_TEAM_ID; TEAM_ID_SRC="Ollama's known Team ID"; fi

MIN_MACOS_MAJOR=27
MIN_OLLAMA="0.40.0"           # required: ollama pull takes --runner mlx
MLX_GEMMA4_OLLAMA="0.40.0"    # Gemma 4 on MLX for this setup (same as the minimum)
MLX_GEMMA4_MODEL="gemma4:e2b-mlx" # the tag pulled with --runner mlx (small build, 7.5 GB)
REC_OLLAMA="0.40.21"          # recommended; what install-ollama-macos.sh installs
# RAM and download size for the default build; sizes_for sets them per model.
MIN_RAM_GB=8
REC_RAM_GB=16
MODEL_GB_DEFAULT=8
SMALLER_HINT="E2B is the smallest Gemma 4 build: close other apps to free memory"
DISK_HEADROOM_GB=5
SLOW_TOKS=10
APP_ID="com.electron.ollama"
CLI_ID="ai.ollama.ollama"

# Overridable for mirrors and testing.
REGISTRY="${OLLAMA_REGISTRY_URL:-https://registry.ollama.ai}"
GH_API="${OLLAMA_GITHUB_API:-https://api.github.com/repos/ollama/ollama}"
GH_DL="${OLLAMA_GITHUB_DOWNLOAD:-https://github.com/ollama/ollama/releases/download}"

# ------------------------------------------------------------------ output --

if [ -t 1 ]; then
  C_PASS=$'\033[32m'; C_WARN=$'\033[33m'; C_FAIL=$'\033[31m'
  C_INFO=$'\033[36m'; C_BOLD=$'\033[1m'; C_OFF=$'\033[0m'
else
  C_PASS=""; C_WARN=""; C_FAIL=""; C_INFO=""; C_BOLD=""; C_OFF=""
fi
N_PASS=0; N_WARN=0; N_FAIL=0

section() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$1" "$C_OFF"; }
pass()    { N_PASS=$((N_PASS + 1)); printf '  %s[PASS]%s %s\n' "$C_PASS" "$C_OFF" "$1"; }
info()    { printf '  %s[INFO]%s %s\n' "$C_INFO" "$C_OFF" "$1"; }
warn() {
  N_WARN=$((N_WARN + 1))
  printf '  %s[WARN]%s %s\n' "$C_WARN" "$C_OFF" "$1"
  if [ -n "${2:-}" ]; then printf '         fix: %s\n' "$2"; fi
}
fail() {
  N_FAIL=$((N_FAIL + 1))
  printf '  %s[FAIL]%s %s\n' "$C_FAIL" "$C_OFF" "$1"
  if [ -n "${2:-}" ]; then printf '         fix: %s\n' "$2"; fi
}

usage() { sed -n '/^# Usage:/,/^# Exit status/p' "$0" | sed 's/^# \{0,1\}//'; }

# ----------------------------------------------------------------- helpers --

NL=$'\n'

have() { command -v "$1" >/dev/null 2>&1; }

# Last x.y.z version number in stdin.
ver_of() { grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -n 1; }

# ver_ge A B: true when version A >= version B.
ver_ge() {
  local a b i x y
  IFS=. read -r -a a <<< "${1%%[-+]*}"
  IFS=. read -r -a b <<< "${2%%[-+]*}"
  for i in 0 1 2; do
    x=${a[$i]:-0}; y=${b[$i]:-0}
    x=${x//[!0-9]/}; y=${y//[!0-9]/}
    x=${x:-0}; y=${y:-0}
    if ((10#$x > 10#$y)); then return 0; fi
    if ((10#$x < 10#$y)); then return 1; fi
  done
  return 0
}

# jx 'JS expression' JSON [A1 [A2]]: evaluates the expression with the parsed
# JSON as d (and extra arguments as a1, a2) using macOS's built-in JavaScript.
jx() {
  osascript -l JavaScript -e "function run(argv) {
    var d, r, a1 = argv[1] || '', a2 = argv[2] || '';
    try { d = JSON.parse(argv[0]); } catch (e) { return ''; }
    try { r = ($1); } catch (e) { r = ''; }
    return (r === undefined || r === null) ? '' : String(r);
  }" "$2" "${3:-}" "${4:-}" 2>/dev/null
}

filesize()  { stat -c %s "$1" 2>/dev/null || stat -f %z "$1"; }
sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }
gib()       { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1073741824 }'; }

resolve() {
  local p=$1 t
  if have realpath; then realpath "$p" 2>/dev/null && return; fi
  while [ -L "$p" ]; do
    t=$(readlink "$p")
    case $t in /*) p=$t ;; *) p=$(dirname "$p")/$t ;; esac
  done
  printf '%s\n' "$p"
}

launchctl_env() { if have launchctl; then launchctl getenv "$1" 2>/dev/null; fi; }

# Free GiB on the volume holding $1 (or its nearest existing parent).
free_gib() {
  local d=$1
  while [ ! -d "$d" ] && [ "$d" != "/" ]; do d=$(dirname "$d"); done
  df -Pk "$d" 2>/dev/null | awk 'NR == 2 { printf "%d", $4 / 1048576 }'
}

digests_in() { grep -oE 'sha256[:-][0-9a-f]{64}' "$1" 2>/dev/null | sed -E 's/^sha256[:-]//' | sort -u; }

# set_model NAME: the model to check, split into BASE (namespace/name), TAG,
# NS, MNAME and FULL (name:tag). MLX_ALT is the MLX-only tag of the same model
# where this script knows one.
set_model() {
  MODEL=$1
  case $MODEL in *:*) BASE=${MODEL%%:*}; TAG=${MODEL#*:} ;; *) BASE=$MODEL; TAG=latest ;; esac
  case $BASE in */*) NS=${BASE%%/*}; MNAME=${BASE#*/} ;; *) NS=library; MNAME=$BASE ;; esac
  FULL="$BASE:$TAG"
  MLX_ALT=""
  if [ "$BASE" = "gemma4" ] && [ "$TAG" = "26b" ]; then MLX_ALT="gemma4:26b-mlx"; fi
  sizes_for
}

# sizes_for: model download size (GB), minimum and recommended RAM (GB) for
# the model being checked. Sizes from the ollama.com gemma4 tag page.
sizes_for() {
  case $BASE:$TAG in
    gemma4:e2b*) MODEL_GB_DEFAULT=8;  MIN_RAM_GB=8;  REC_RAM_GB=16; SMALLER_HINT="E2B is the smallest Gemma 4 build: close other apps to free memory" ;;
    gemma4:e4b*|gemma4:latest)
                 MODEL_GB_DEFAULT=10; MIN_RAM_GB=12; REC_RAM_GB=16; SMALLER_HINT="use gemma4:e2b-mlx" ;;
    gemma4:12b*) MODEL_GB_DEFAULT=8;  MIN_RAM_GB=16; REC_RAM_GB=24; SMALLER_HINT="use gemma4:e4b-mlx or gemma4:e2b-mlx" ;;
    gemma4:26b*) MODEL_GB_DEFAULT=19; MIN_RAM_GB=24; REC_RAM_GB=32; SMALLER_HINT="use a smaller Gemma 4 size (e4b-mlx or 12b-mlx)" ;;
    gemma4:31b*) MODEL_GB_DEFAULT=20; MIN_RAM_GB=32; REC_RAM_GB=48; SMALLER_HINT="use gemma4:26b or a smaller size" ;;
  esac
}

# -------------------------------------------------------------- arguments --

need_value() {
  if [ -z "${2:-}" ]; then printf '%s needs a value\n\n' "$1" >&2; usage >&2; exit 2; fi
}

while [ $# -gt 0 ]; do
  case $1 in
    --model)       need_value "$1" "${2:-}"; MODEL=$2; MODEL_AUTO=0; shift ;;
    --pull)        DO_PULL=1 ;;
    --test)        DO_TEST=1 ;;
    --quick)       QUICK=1 ;;
    --offline)     OFFLINE=1 ;;
    --debug)       DEBUG=1 ;;
    --verify-file) need_value "$1" "${2:-}"; VERIFY_FILE=$2; shift ;;
    --release)     need_value "$1" "${2:-}"; RELEASE=$2; shift ;;
    --team-id)     need_value "$1" "${2:-}"; EXPECTED_TEAM_ID=$2; TEAM_ID_SRC="--team-id"; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) printf 'Unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if [ "${DEBUG:-0}" = "1" ]; then
  PS4='+ ${BASH_SOURCE##*/}:${LINENO}: '
  set -x
fi

name_re='^([A-Za-z0-9][A-Za-z0-9._-]*/)?[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9._-]+)?$'
if ! [[ $MODEL =~ $name_re ]]; then
  printf 'Invalid model name: %s\n' "$MODEL" >&2; exit 2
fi
if [ -n "$RELEASE" ]; then
  case $RELEASE in v*) ;; *) RELEASE="v$RELEASE" ;; esac
fi
if [ "$(uname -s)" != "Darwin" ]; then
  printf 'This script is for macOS.\n' >&2; exit 2
fi

set_model "$MODEL"

RAW_HOST=${OLLAMA_HOST:-$(launchctl_env OLLAMA_HOST)}
MODELS_DIR=${OLLAMA_MODELS:-$(launchctl_env OLLAMA_MODELS)}
MODELS_DIR=${MODELS_DIR:-$HOME/.ollama/models}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/verify-ollama.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT

OLLAMA_BIN=""; CLI_VER=""; SRV_VER=""; OLL_VER=""; APP=""; APP_TEAM=""
SERVER_UP=0; URL=""; RAM_GB=0; FREE_GB=""; NEED_GB=0; IS_ARM=0
MODEL_PRESENT=0; REG=""; ENTRY=""; PULLED_RUNNER=""; PULLED_FMT=""
ENGINE=""; AVAIL=""; REG_RUNNERS=""; PULL_RUNNER=""; PICK_NOTE=""; NO_MLX=0

ollama_url() {
  local h=$RAW_HOST scheme=http host port=11434
  case $h in http://*) h=${h#http://} ;; https://*) scheme=https; h=${h#https://} ;; esac
  h=${h%%/*}
  host=${h%%:*}
  case $h in *:*) port=${h##*:} ;; esac
  case $host in ""|0.0.0.0|"*") host=127.0.0.1 ;; esac
  printf '%s://%s:%s\n' "$scheme" "$host" "$port"
}

check_team() {  # check_team TEAM_ID LABEL
  if [ -z "$1" ] || [ "$1" = "not set" ]; then
    fail "$2 has no Apple Team ID (not Developer ID signed)"
  elif [ "$1" = "$EXPECTED_TEAM_ID" ]; then
    pass "$2 Team ID $1 matches the expected one ($TEAM_ID_SRC)"
  else
    fail "$2 Team ID $1 does not match $EXPECTED_TEAM_ID ($TEAM_ID_SRC)" \
      "do not run it; reinstall from ollama.com or github.com/ollama/ollama/releases. If Ollama announced a new signer, check that first, then pass --team-id $1"
  fi
}

# verify_app PATH: signature, Developer ID, hardened runtime, Team ID,
# Gatekeeper notarization and stapled ticket for an Ollama.app bundle.
verify_app() {
  local app=$1 out ident team auth
  if codesign --verify --deep --strict "$app" >/dev/null 2>&1; then
    pass "Code signature intact: nothing in $app changed since it was signed"
  else
    fail "Code signature check failed for $app (files changed or damaged)" \
      "delete it and reinstall from a verified download (see --verify-file)"
  fi
  out=$(codesign -dv --verbose=4 "$app" 2>&1)
  ident=$(printf '%s\n' "$out" | sed -n 's/^Identifier=//p' | head -n 1)
  team=$(printf '%s\n' "$out" | sed -n 's/^TeamIdentifier=//p' | head -n 1)
  auth=$(printf '%s\n' "$out" | sed -n 's/^Authority=//p' | head -n 1)
  case $auth in
    "Developer ID Application:"*) pass "Signed with an Apple Developer ID: $auth" ;;
    *) fail "Not signed with an Apple Developer ID (Authority: ${auth:-none})" ;;
  esac
  if [ "$ident" = "$APP_ID" ]; then
    pass "Bundle identifier $ident matches Ollama's build script"
  else
    warn "Unexpected bundle identifier ${ident:-none} (Ollama's build uses $APP_ID)"
  fi
  if printf '%s\n' "$out" | grep -q 'flags=.*runtime'; then
    pass "Hardened runtime enabled"
  else
    warn "Hardened runtime flag not found in the signature"
  fi
  APP_TEAM=$team
  check_team "$team" "App"

  if spctl --status 2>/dev/null | grep -q disabled; then
    warn "Gatekeeper is turned off on this Mac, so notarization is not enforced" \
      "sudo spctl --global-enable"
  fi
  out=$(spctl --assess --type execute -vv "$app" 2>&1)
  if printf '%s\n' "$out" | grep -q ': accepted' &&
     printf '%s\n' "$out" | grep -q 'source=Notarized Developer ID'; then
    pass "Gatekeeper accepts it as notarized by Apple"
  else
    fail "Gatekeeper did not confirm Apple notarization: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  # xcrun pops up an installer dialog without the Command Line Tools, so check first.
  if xcode-select -p >/dev/null 2>&1 && xcrun --find stapler >/dev/null 2>&1; then
    if xcrun stapler validate "$app" >/dev/null 2>&1; then
      pass "Notarization ticket is stapled to the app"
    else
      warn "No stapled notarization ticket (Gatekeeper will check online instead)"
    fi
  fi
}

# ------------------------------------------------------------- 1. System --

check_system() {
  section "1. System"
  local os_ver os_major arch translated chip mem wired need_mb
  os_ver=$(sw_vers -productVersion 2>/dev/null)
  os_major=${os_ver%%.*}
  if [ -n "$os_major" ] && [ "$os_major" -ge "$MIN_MACOS_MAJOR" ] 2>/dev/null; then
    pass "macOS $os_ver (this setup expects macOS $MIN_MACOS_MAJOR or later)"
  else
    fail "macOS ${os_ver:-unknown} is older than the macOS $MIN_MACOS_MAJOR this setup expects" "update macOS in System Settings > General > Software Update"
  fi

  arch=$(uname -m)
  translated=$(sysctl -n sysctl.proc_translated 2>/dev/null)
  chip=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
  if [ "$translated" = "1" ]; then
    fail "This shell runs under Rosetta (x86_64), so Ollama would be CPU-only" \
      "turn off 'Open using Rosetta' for Terminal and run again"
  elif [ "$arch" = "arm64" ]; then
    IS_ARM=1
    pass "Apple silicon: ${chip:-arm64}"
  else
    fail "Intel Mac ($arch): Ollama runs CPU-only, and its MLX engine needs Apple silicon"
  fi

  mem=$(sysctl -n hw.memsize 2>/dev/null)
  RAM_GB=$(( ${mem:-0} / 1073741824 ))
  if ((RAM_GB >= REC_RAM_GB)); then
    pass "$RAM_GB GB unified memory (enough for the model and Ollama's MLX engine)"
  elif ((RAM_GB >= MIN_RAM_GB)); then
    warn "$RAM_GB GB unified memory: the ~$MODEL_GB_DEFAULT GB model fits, with little room for context" \
      "$SMALLER_HINT"
  else
    fail "$RAM_GB GB unified memory is not enough for $MODEL (needs $MIN_RAM_GB GB)" "$SMALLER_HINT"
  fi

  wired=$(sysctl -n iogpu.wired_limit_mb 2>/dev/null)
  need_mb=$(( (MODEL_GB_DEFAULT + 3) * 1024 ))
  if [ -z "$wired" ] || [ "$wired" = "0" ]; then
    info "GPU memory limit: macOS default (about 2/3 to 3/4 of RAM)"
  elif ((wired < need_mb)); then
    warn "GPU memory limit is set to $wired MB, below the ~$need_mb MB the model needs with context" \
      "sudo sysctl iogpu.wired_limit_mb=0 (default), or a higher value that leaves ~6 GB for macOS"
  else
    pass "GPU memory limit raised to $wired MB"
  fi

  FREE_GB=$(free_gib "$MODELS_DIR")
  info "Model store: $MODELS_DIR (${FREE_GB:-?} GB free on that volume)"

  if have pmset; then
    if pmset -g 2>/dev/null | grep -Eq 'lowpowermode[[:space:]]+1'; then
      warn "Low Power Mode is on, which slows generation" "turn it off in System Settings > Battery"
    fi
    if pmset -g batt 2>/dev/null | grep -q "Battery Power"; then
      info "Running on battery: plug in for long runs and speed tests"
    fi
  fi
}

# -------------------------------------------------------------- 2. Tools --

check_tools() {
  section "2. Tools"
  local t missing=""
  for t in curl shasum codesign spctl osascript sysctl df awk sed grep; do
    have "$t" || missing="$missing $t"
  done
  if [ -z "$missing" ]; then
    pass "Built-in tools present (curl, shasum, codesign, spctl, osascript)"
  else
    fail "Missing built-in tools:$missing" "these ship with macOS; check your PATH"
  fi
  if [ "$(jx 'd.ok + 1' '{"ok":1}')" != "2" ]; then
    fail "macOS JavaScript (osascript -l JavaScript) is not working; JSON checks below will be incomplete"
  fi

  if have ollama; then
    OLLAMA_BIN=$(command -v ollama)
    pass "ollama CLI found: $OLLAMA_BIN"
  elif [ -x /Applications/Ollama.app/Contents/Resources/ollama ]; then
    OLLAMA_BIN=/Applications/Ollama.app/Contents/Resources/ollama
    warn "Ollama app installed, but the ollama CLI is not on your PATH" \
      "open the Ollama app once and allow it to link the CLI into /usr/local/bin"
  else
    fail "Ollama is not installed" \
      "download it from ollama.com/download or github.com/ollama/ollama/releases, check it with --verify-file, then install"
  fi

  if have brew; then info "Homebrew: $(brew --version 2>/dev/null | head -n 1)"; fi
  if xcode-select -p >/dev/null 2>&1; then
    info "Xcode Command Line Tools present (enables the stapled-ticket check)"
  fi
}

# ------------------------------------------------------------- 3. Ollama --

check_install() {
  section "3. Ollama install, signature and version"
  if [ -z "$OLLAMA_BIN" ]; then info "Skipped: Ollama not found"; return; fi
  local cli_real origin out ident team rel latest

  cli_real=$(resolve "$OLLAMA_BIN")
  case $cli_real in
    */Ollama.app/Contents/Resources/ollama)
      origin=app; APP=${cli_real%/Contents/Resources/ollama} ;;
    */Cellar/ollama/*|/opt/homebrew/*) origin=brew ;;
    *) origin=other ;;
  esac
  if [ -z "$APP" ] && [ -d /Applications/Ollama.app ]; then APP=/Applications/Ollama.app; fi

  case $origin in
    app)  pass "CLI comes from the Ollama app: $APP" ;;
    brew) info "CLI is a Homebrew build ($cli_real). Homebrew checks its SHA-256 when installing; Apple's Developer ID checks below cover the app only" ;;
    *)    warn "CLI at $cli_real comes from neither the Ollama app nor Homebrew" \
            "reinstall from the official app, or find out where this binary came from" ;;
  esac

  if [ -n "$APP" ]; then
    verify_app "$APP"
    if [ "$origin" = "app" ]; then
      if codesign --verify --strict "$cli_real" >/dev/null 2>&1; then
        out=$(codesign -dv --verbose=4 "$cli_real" 2>&1)
        ident=$(printf '%s\n' "$out" | sed -n 's/^Identifier=//p' | head -n 1)
        team=$(printf '%s\n' "$out" | sed -n 's/^TeamIdentifier=//p' | head -n 1)
        if [ "$ident" = "$CLI_ID" ] && [ -n "$team" ] && [ "$team" = "$APP_TEAM" ]; then
          pass "CLI binary signed by the same team as the app ($team, $ident)"
        else
          warn "CLI binary signature differs from the app (identifier ${ident:-none}, team ${team:-none})"
        fi
      else
        fail "CLI binary signature is invalid: $cli_real" "reinstall the Ollama app"
      fi
    fi
  fi

  CLI_VER=$("$OLLAMA_BIN" --version 2>&1 | ver_of)
  if [ -z "$CLI_VER" ]; then
    warn "Could not read the Ollama version"
  elif ver_ge "$CLI_VER" "$REC_OLLAMA"; then
    pass "Ollama $CLI_VER (recommended $REC_OLLAMA or later): $MLX_GEMMA4_MODEL runs on MLX"
  elif ver_ge "$CLI_VER" "$MIN_OLLAMA"; then
    pass "Ollama $CLI_VER meets the minimum $MIN_OLLAMA: $MLX_GEMMA4_MODEL runs on MLX"
    info "The recommended version is $REC_OLLAMA: llm/scripts/install-ollama-macos.sh installs it"
  else
    fail "Ollama $CLI_VER is older than the required $MIN_OLLAMA (Gemma 4 on MLX with --runner)" \
      "llm/scripts/install-ollama-macos.sh   (installs Ollama $REC_OLLAMA after verifying it)"
  fi
  if [ "$IS_ARM" = "1" ] && [ -n "$CLI_VER" ] && ver_ge "$CLI_VER" "$MLX_GEMMA4_OLLAMA"; then
    check_mlx_runtime "$cli_real"
  fi

  if [ "$OFFLINE" = "1" ]; then return; fi
  rel=$(curl -fsSL --max-time 15 -H 'Accept: application/vnd.github+json' "$GH_API/releases/latest" 2>/dev/null)
  latest=$(jx 'd.tag_name' "$rel")
  latest=${latest#v}
  if [ -z "$latest" ]; then
    info "Could not reach GitHub to check for the latest release"
  elif [ -n "$CLI_VER" ] && ver_ge "$CLI_VER" "$latest"; then
    pass "Up to date with the latest release (v$latest)"
  else
    warn "A newer release is available: v$latest (installed: ${CLI_VER:-unknown})" \
      "update from the menu bar icon, or download it and check it with --verify-file"
  fi
}

# check_mlx_runtime BINARY: Ollama loads its MLX engine from libmlxc.dylib. It
# looks in lib/ollama next to the binary, ../lib/ollama and the binary's own
# folder (the app's Contents/Resources), first in mlx_metal_v* folders (newest
# first; Metal 4 builds need macOS 26), then in the folder itself
# (mlx/dynamic.go libOllamaRoots, tryLoadFromMLXSubdirs, isCompatibleMLXVariant).
check_mlx_runtime() {
  local dir root v n os_major found=""
  dir=$(dirname "$1")
  os_major=$(sw_vers -productVersion 2>/dev/null); os_major=${os_major%%.*}
  for root in "$dir/lib/ollama" "$dir/../lib/ollama" "$dir"; do
    for v in "$root"/mlx_metal_v*; do   # sorted, so the newest usable one wins
      n=${v##*_v}
      case $n in ''|*[!0-9]*) continue ;; esac
      if [ ! -f "$v/libmlxc.dylib" ]; then continue; fi
      if [ "$n" -ge 4 ] && [ "${os_major:-0}" -lt 26 ] 2>/dev/null; then continue; fi
      found="$v/libmlxc.dylib"
    done
    if [ -z "$found" ] && [ -f "$root/libmlxc.dylib" ]; then found="$root/libmlxc.dylib"; fi
    if [ -n "$found" ]; then break; fi
  done
  if [ -n "$found" ]; then
    pass "MLX engine library present: $found"
  else
    warn "No MLX engine library (libmlxc.dylib) for this macOS next to $1, so Ollama cannot run MLX models" \
      "install the Ollama app from ollama.com/download; it ships the library in Contents/Resources/mlx_metal_v*"
  fi
}

# ------------------------------------------------------------- 4. Server --

check_server() {
  section "4. Ollama server"
  local resp
  URL=$(ollama_url)
  resp=$(curl -fsS --max-time 5 "$URL/api/version" 2>/dev/null)
  SRV_VER=$(printf '%s' "$resp" | ver_of)
  if [ -n "$SRV_VER" ]; then
    SERVER_UP=1
    pass "Server answering at $URL (version $SRV_VER)"
    if [ -n "$CLI_VER" ] && [ "$SRV_VER" != "$CLI_VER" ]; then
      warn "Server version $SRV_VER differs from the CLI ($CLI_VER)" \
        "quit Ollama from the menu bar and open it again, or stop old 'ollama serve' processes"
    fi
  else
    warn "No Ollama server answering at $URL" "open the Ollama app (open -a Ollama) or run 'ollama serve'"
  fi
  # The server does the pull, and the CLI must know --runner: go by the
  # lower of the two versions.
  OLL_VER=${SRV_VER:-$CLI_VER}
  if [ -n "$SRV_VER" ] && [ -n "$CLI_VER" ] && ! ver_ge "$CLI_VER" "$SRV_VER"; then OLL_VER=$CLI_VER; fi
  case $RAW_HOST in
    *0.0.0.0*|"*"*|*"[::]"*)
      warn "OLLAMA_HOST=$RAW_HOST: the API is open to your whole network with no password" \
        "keep this only on a trusted network, for example to share with your Windows laptop" ;;
  esac
}

# -------------------------------------------------------------- 5. Model --

find_manifest() {
  local d
  for d in manifests-v2/ollama.com manifests-v2/registry.ollama.ai \
           manifests/registry.ollama.ai manifests/ollama.com; do
    if [ -f "$MODELS_DIR/$d/$NS/$MNAME/$TAG" ]; then
      printf '%s\n' "$MODELS_DIR/$d/$NS/$MNAME/$TAG"; return 0
    fi
  done
  return 1
}

fetch_manifest() {  # fetch_manifest ACCEPT OUTFILE
  curl -fsSL --max-time 20 -H "Accept: $1" -o "$2" \
    "$REGISTRY/v2/$NS/$MNAME/manifests/$TAG" 2>/dev/null
}

# fetch_registry: the registry's manifest for the tag (a manifest list when the
# tag has several engine variants). Sets REG to the saved file and REG_RUNNERS
# to the engines it lists; REG is empty when offline or unreachable.
fetch_registry() {
  REG="$TMP/registry-manifest.json"; REG_RUNNERS=""
  if [ "$OFFLINE" = "1" ]; then REG=""; return; fi
  if ! fetch_manifest "application/vnd.ollama.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json" "$REG" &&
     ! fetch_manifest "application/vnd.docker.distribution.manifest.v2+json" "$REG"; then
    REG=""; return
  fi
  REG_RUNNERS=$(grep -oE '"runner"[[:space:]]*:[[:space:]]*"[A-Za-z]+"' "$REG" | sed -E 's/.*"([A-Za-z]+)"$/\1/' |
    tr '[:upper:]' '[:lower:]' | sort -u | tr '\n' ',' | sed 's/,$//')
}

# pick_model: with Ollama MLX_GEMMA4_OLLAMA+ on Apple silicon, pull the MLX
# build only (PULL_RUNNER=mlx); older Ollama sets NO_MLX so --pull refuses.
pick_model() {
  PULL_RUNNER=""; PICK_NOTE=""; NO_MLX=0
  if [ "$IS_ARM" != "1" ] || [ -z "$OLL_VER" ]; then return; fi
  if ver_ge "$OLL_VER" "$MLX_GEMMA4_OLLAMA"; then
    if [ "$MODEL_AUTO" = "1" ]; then set_model "$MLX_GEMMA4_MODEL"; fi
    PULL_RUNNER=mlx
    PICK_NOTE="Ollama $OLL_VER: $MODEL is pulled with --runner mlx, so the pull downloads only an MLX build and fails rather than fetch a GGUF one"
  elif [ "$MODEL_AUTO" = "1" ]; then
    NO_MLX=1
    PICK_NOTE="Ollama $OLL_VER is older than $MLX_GEMMA4_OLLAMA, so it cannot pull the MLX build of $MLX_GEMMA4_MODEL"
  fi
}

# pull_cmd: the command that downloads $MODEL the way this script would.
pull_cmd() {
  if [ -n "$PULL_RUNNER" ]; then
    printf 'ollama pull --runner %s %s' "$PULL_RUNNER" "$MODEL"
  else
    printf 'ollama pull %s' "$MODEL"
  fi
}

# mlx_fix: the command that gets the MLX build of $MODEL with this Ollama.
mlx_fix() {
  if [ -z "$OLL_VER" ] || ver_ge "$OLL_VER" "$MLX_GEMMA4_OLLAMA"; then
    printf 'ollama pull --runner mlx %s' "$MODEL"
  else
    printf 'llm/scripts/install-ollama-macos.sh (Ollama %s), then: ollama pull --runner mlx %s' "$REC_OLLAMA" "$MODEL"
  fi
}

# pull_room: whether the download fits. Sets NEED_GB from the file sizes in the
# registry's manifest when it lists them (a plain manifest does; a manifest list
# does not, so the default size applies).
pull_room() {
  local reg_bytes
  NEED_GB=$((MODEL_GB_DEFAULT + DISK_HEADROOM_GB))
  if [ -n "$REG" ]; then
    reg_bytes=$(grep -oE '"size"[[:space:]]*:[[:space:]]*[0-9]+' "$REG" | grep -oE '[0-9]+$' | awk '{ s += $1 } END { printf "%.0f", s }')
    if [ "${reg_bytes:-0}" -gt 1073741824 ] 2>/dev/null; then
      NEED_GB=$(( reg_bytes / 1073741824 + 1 + DISK_HEADROOM_GB ))
    fi
  fi
  if [ -n "$FREE_GB" ] && ((FREE_GB < NEED_GB)); then
    fail "Not enough free disk to pull it: ${FREE_GB} GB free, about ${NEED_GB} GB needed" \
      "free up space, or point OLLAMA_MODELS at a bigger drive"
    return 1
  fi
  return 0
}

# pull_model: download $MODEL (only its MLX build when PULL_RUNNER is mlx) and
# turn Ollama's error messages into fixes. Ollama hashes every file as it
# downloads and deletes any that does not match its SHA-256 (server/images.go
# verifyBlob, transfer/download.go). Returns 0 when the pull finished.
pull_model() {
  local rc log="$TMP/pull.log" how="" args
  if [ -z "$OLLAMA_BIN" ]; then fail "Cannot pull: Ollama is not installed"; return 1; fi
  if [ "$SERVER_UP" = "0" ]; then
    fail "Cannot pull: the Ollama server is not running" "open the Ollama app (open -a Ollama), then run this again"
    return 1
  fi
  if [ "$NO_MLX" = "1" ]; then
    fail "Not pulling: Ollama $OLL_VER cannot pull the MLX build (needs $MLX_GEMMA4_OLLAMA or later)" \
      "llm/scripts/install-ollama-macos.sh (installs $REC_OLLAMA), then run this again with --pull"
    return 1
  fi
  args=(pull)
  if [ -n "$PULL_RUNNER" ]; then args=(pull --runner "$PULL_RUNNER"); how=" (MLX build only)"; fi
  args=("${args[@]}" "$MODEL")
  info "Pulling $MODEL$how with: ollama ${args[*]}"
  info "Ollama checks the SHA-256 of every file as it downloads; this script re-checks them afterwards"
  "$OLLAMA_BIN" "${args[@]}" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -eq 0 ]; then
    pass "Pulled $MODEL$how"
    return 0
  fi

  if grep -qi 'no compatible manifest' "$log"; then
    fail "The registry has no MLX build of $MODEL that this Ollama can use (\"no compatible manifest found\")" \
      "use a tag that has one (see ollama.com/library/$MNAME/tags${MLX_ALT:+, for example $MLX_ALT}), or run ollama pull $MODEL yourself for the GGUF build"
  elif grep -qiE 'requires MLX support|MLX runtime is not available' "$log"; then
    fail "This Ollama install has no MLX engine, and the MLX build needs it" \
      "reinstall the Ollama app from ollama.com/download (it ships the MLX engine), then run this again"
  elif grep -qi 'digest mismatch' "$log"; then
    fail "A downloaded file did not match its SHA-256 (digest mismatch); Ollama deleted it" \
      "run this again; if it repeats, check your network, VPN or proxy for something that alters downloads"
  elif grep -qi 'unknown flag' "$log"; then
    fail "This ollama command has no --runner option (it arrived with Ollama $MLX_GEMMA4_OLLAMA)" \
      "update Ollama from its menu bar icon or ollama.com/download"
  elif grep -qi 'requires ollama version' "$log"; then
    fail "This model needs a newer Ollama than ${OLL_VER:-the one installed}" \
      "update Ollama from its menu bar icon or ollama.com/download"
  elif grep -qi 'file does not exist' "$log"; then
    fail "The registry has no tag $FULL" "check the name on ollama.com/library/$MNAME/tags"
  else
    fail "ollama pull $MODEL failed (exit $rc)" "read the error above; running it again resumes where it stopped"
  fi
  return 1
}

# queue_of FILE: the files a manifest names, one "k:sha256hex" per line. k is c
# for the child manifests of a manifest list (one per engine variant; only the
# one you pulled is stored) and l for the config and layer files of a manifest.
queue_of() {
  local k=l
  if grep -q '"manifests"[[:space:]]*:' "$1" 2>/dev/null; then k=c; fi
  digests_in "$1" | sed "s/^/$k:/"
}

# verify_blobs MANIFEST: re-hash every content-addressed file the manifest
# leads to. The list leads to its child manifest, which leads to the config and
# the weights. A manifest is recognised by "schemaVersion", which every one
# carries (manifest/manifest.go), so weight files that merely start with "{"
# are not read as JSON.
verify_blobs() {
  local manifest=$1 queue item kind d blob size actual n=0 seen=""
  local ok=0 bad=0 missing=0 absent=0 bytes=0 badlist="" misslist=""
  queue=$(queue_of "$manifest")
  while [ -n "$queue" ]; do
    item=${queue%%"$NL"*}
    if [[ $queue == *"$NL"* ]]; then queue=${queue#*"$NL"}; else queue=""; fi
    kind=${item%%:*}; d=${item#*:}
    case $seen in *"$d"*) continue ;; esac
    seen="$seen $d"
    blob="$MODELS_DIR/blobs/sha256-$d"
    if [ ! -f "$blob" ]; then
      if [ "$kind" = "c" ]; then
        absent=$((absent + 1))
      else
        missing=$((missing + 1)); misslist="$misslist sha256-${d:0:12}"
      fi
      continue
    fi
    size=$(filesize "$blob")
    if [ "$QUICK" = "1" ]; then
      ok=$((ok + 1)); bytes=$((bytes + size))
    else
      if ((size > 104857600)); then printf '         hashing sha256-%s... (%s GB)\n' "${d:0:12}" "$(gib "$size")"; fi
      actual=$(sha256_of "$blob")
      if [ "$actual" = "$d" ]; then
        ok=$((ok + 1)); bytes=$((bytes + size))
      else
        bad=$((bad + 1)); badlist="$badlist sha256-${d:0:12}"
      fi
      n=$((n + 1))
      if ((n % 250 == 0)); then printf '         ...%d files hashed\n' "$n"; fi
    fi
    if ((size < 1048576)) && [ "$(head -c 1 "$blob")" = "{" ] && grep -q '"schemaVersion"' "$blob"; then
      queue="$queue$NL$(queue_of "$blob")"
      queue=${queue#"$NL"}
    fi
  done

  if ((bad > 0)); then
    fail "$bad model file(s) do not match their SHA-256 name:$badlist" \
      "ollama rm $MODEL && $(pull_cmd)"
  elif ((missing > 0)); then
    fail "$missing file(s) the manifest lists are missing, so the download is incomplete:$misslist" \
      "$(pull_cmd)   (it resumes where it stopped)"
  elif ((ok == 0)); then
    fail "None of the model's files were found in $MODELS_DIR/blobs" "$(pull_cmd)"
  elif [ "$QUICK" = "1" ]; then
    pass "All $ok model files present ($(gib "$bytes") GB); hashing skipped (--quick)"
  else
    pass "All $ok model files re-hashed ($(gib "$bytes") GB): each matches its SHA-256 name"
  fi
  if ((absent > 0)) && ((bad == 0)) && ((missing == 0)); then
    info "$absent other engine variant(s) named by the manifest list are not stored here (normal: a pull downloads only one)"
  fi
}

# compare_registry MANIFEST: the local copy should be the registry's current
# one. /api/tags names a manifest-list model by the digest of the variant you
# pulled, which the registry's list names too; a plain manifest is compared by
# its own SHA-256.
compare_registry() {
  local manifest=$1 d1="" d2="" shown r1 matched=0
  if [ -n "$ENTRY" ]; then d1=$(printf '%s' "$ENTRY" | cut -d'|' -f3); fi
  if [ -n "$manifest" ]; then d2=$(sha256_of "$manifest"); fi
  shown=${d1:-$d2}
  if [ "$OFFLINE" = "1" ]; then info "Registry comparison skipped (--offline)"; return; fi
  if [ -z "$shown" ]; then
    warn "Could not read the local model ID, so it was not compared with the registry"; return
  fi
  if [ -z "$REG" ]; then info "Could not reach the Ollama registry to compare digests"; return; fi
  r1=$(sha256_of "$REG")
  if [ "$d1" = "$r1" ] || [ "$d2" = "$r1" ]; then matched=1; fi
  if [ -n "$d1" ] && grep -q "$d1" "$REG"; then matched=1; fi
  if [ -n "$d2" ] && grep -q "$d2" "$REG"; then matched=1; fi
  if [ "$matched" = "1" ]; then
    pass "Matches the Ollama registry's current $FULL (ID ${shown:0:12})"
  else
    warn "Local copy (ID ${shown:0:12}) differs from the registry's current $FULL (the tag may have been updated since you pulled)" \
      "$(pull_cmd)"
  fi
  if [ "$NS" = "library" ]; then
    info "Cross-check by eye: ID ${shown:0:12} is what 'ollama list' shows; compare it with the tag on ollama.com/library/$MNAME/tags"
  fi
}

# report_model MANIFEST [strict]: what is stored and whether it is sound: model
# details, the engine it runs on (strict, used right after an MLX pull, makes a
# non-MLX copy a failure instead of a warning), the registry comparison and
# every file re-hashed.
report_model() {
  local manifest=$1 strict=${2:-} name size fmt family params quant runners
  if [ -n "$ENTRY" ]; then
    IFS='|' read -r name size _ fmt family params quant _ runners <<< "$ENTRY"
    pass "Pulled: $name, $(gib "${size:-0}") GB, ${params:-?} parameters, ${quant:-?}, format ${fmt:-?}"
    case $MNAME in
      gemma4*)
        case $family in
          gemma4*) pass "Model family reported by Ollama: $family" ;;
          *) warn "Ollama reports family '${family:-unknown}', not gemma4" "check that $MODEL is the model you meant" ;;
        esac ;;
    esac
    case $runners in *,*) info "Variants stored locally: $runners (each takes its own disk space)" ;; esac
    probe_engine
    check_engine "$strict"
  elif [ -n "$manifest" ]; then
    if [ "$SERVER_UP" = "1" ]; then
      warn "A manifest for $FULL is stored under $MODELS_DIR, but the running Ollama server does not list it" \
        "the server may use another model folder: set OLLAMA_MODELS to the folder the Ollama app uses, then run this again"
    else
      pass "Pulled (manifest found; start the server for size and family details)"
    fi
  fi
  compare_registry "$manifest"
  if [ -n "$manifest" ]; then
    verify_blobs "$manifest"
  else
    warn "No manifest for $FULL found under $MODELS_DIR (unfamiliar store layout, or the server uses another model folder); file hashing skipped" \
      "set OLLAMA_MODELS to the folder the Ollama app uses, then run this again"
  fi
}

# after_pull: look at what the pull stored, holding it to the MLX target.
after_pull() {
  local manifest strict=""
  manifest=$(find_manifest)
  read_entry
  if [ -z "$ENTRY" ] && [ -z "$manifest" ]; then
    fail "The pull finished, but $FULL is not under $MODELS_DIR and the server does not list it" \
      "the server may use another model folder: set OLLAMA_MODELS to the folder the Ollama app uses, then run this again"
    return
  fi
  MODEL_PRESENT=1
  if [ -n "$PULL_RUNNER" ]; then strict=strict; fi
  report_model "$manifest" "$strict"
}

check_model() {
  local manifest mlx_missing=0
  pick_model
  section "5. Model $MODEL"
  if [ -n "$PICK_NOTE" ]; then info "$PICK_NOTE"; fi

  manifest=$(find_manifest)
  read_entry
  if [ -n "$ENTRY" ] || [ -n "$manifest" ]; then MODEL_PRESENT=1; fi
  fetch_registry
  if [ -n "$REG_RUNNERS" ]; then info "The registry lists these engine variants for $FULL: $REG_RUNNERS"; fi
  if [ "$PULL_RUNNER" = "mlx" ] && [ -n "$REG_RUNNERS" ]; then
    case ",$REG_RUNNERS," in *,mlx,*) ;; *) mlx_missing=1 ;; esac
  fi

  if [ "$MODEL_PRESENT" = "0" ]; then
    if [ "$mlx_missing" = "1" ]; then
      fail "The registry has no MLX build of $FULL (it lists: $REG_RUNNERS)" \
        "use a tag that has one (see ollama.com/library/$MNAME/tags${MLX_ALT:+, for example $MLX_ALT}), or pull the GGUF build yourself: ollama pull $MODEL"
      return
    fi
    pull_room || return
    if [ "$DO_PULL" = "1" ]; then
      if pull_model; then after_pull; fi
      return
    fi
    if [ "$NO_MLX" = "1" ]; then
      warn "$MODEL is not pulled yet, and Ollama $OLL_VER cannot run it on MLX" \
        "llm/scripts/install-ollama-macos.sh (installs $REC_OLLAMA), then run this script with --pull"
    else
      warn "$MODEL is not pulled yet (about ${NEED_GB} GB with headroom; ${FREE_GB:-?} GB free)" \
        "$(pull_cmd)   (or run this script with --pull)"
    fi
    return
  fi

  # Pulled. With --pull and an MLX target, a copy that runs on another engine
  # is replaced by the MLX build.
  if [ -n "$ENTRY" ] && [ "$DO_PULL" = "1" ] && [ -n "$PULL_RUNNER" ] && [ "$mlx_missing" = "0" ]; then
    probe_engine
    if [ -n "$ENGINE" ] && [ "$ENGINE" != "mlx" ]; then
      info "The stored copy of $MODEL runs on $ENGINE, not MLX: pulling the MLX build now (--pull)"
      pull_room || return
      if pull_model; then after_pull; fi
      return
    fi
  fi
  report_model "$manifest"
}

# read_entry: the /api/tags row for the model. A manifest-list model has one
# row per locally stored variant; prefer the MLX one. Sets ENTRY,
# PULLED_RUNNER and PULLED_FMT.
read_entry() {
  ENTRY=""; PULLED_RUNNER=""; PULLED_FMT=""
  if [ "$SERVER_UP" != "1" ]; then return; fi
  local tags
  tags=$(curl -fsS --max-time 10 "$URL/api/tags" 2>/dev/null)
  ENTRY=$(jx '(function () {
    var ms = (d.models || []).filter(function (x) {
      return x.name === a1 || x.model === a1 || x.name === a2 || x.model === a2;
    });
    if (!ms.length) return "";
    var rn = function (x) { return ((x.details || {}).runner || "").toLowerCase(); };
    var m = ms.filter(function (x) { return rn(x) === "mlx"; })[0] || ms[0];
    var t = m.details || {};
    var all = ms.map(rn).filter(function (r) { return r; }).join(",");
    return [m.name, m.size, m.digest, t.format, t.family, t.parameter_size,
            t.quantization_level, rn(m), all].join("|");
  })()' "$tags" "$FULL" "$BASE")
  if [ -n "$ENTRY" ]; then
    PULLED_RUNNER=$(printf '%s' "$ENTRY" | cut -d'|' -f8)
    PULLED_FMT=$(printf '%s' "$ENTRY" | cut -d'|' -f4 | tr '[:upper:]' '[:lower:]')
  fi
}

# probe_engine: the engine the stored copy runs on (ENGINE: mlx, llamacpp,
# ggml, gguf when only the weight format is known, or empty) and the engines
# the tag offers (AVAIL). Ollama 0.40+ reports the runner in /api/tags and
# /api/show; older versions only the weight format, and safetensors runs on
# MLX alone.
probe_engine() {
  local show sel=""
  ENGINE=$PULLED_RUNNER; AVAIL=""
  if [ "$IS_ARM" = "1" ] && [ "$SERVER_UP" = "1" ]; then
    show=$(curl -fsS --max-time 10 -H 'Content-Type: application/json' \
      -d "{\"model\":\"$FULL\"}" "$URL/api/show" 2>/dev/null)
    if [ -n "$show" ]; then
      AVAIL=$(jx '(d.manifests || []).map(function (m) { return (m.runner || "").toLowerCase(); }).filter(function (r) { return r; }).join(",")' "$show")
      sel=$(jx '((d.manifests || []).filter(function (m) { return m.selected; })[0] || {}).runner || ""' "$show")
    fi
  fi
  if [ -z "$ENGINE" ]; then ENGINE=$(printf '%s' "$sel" | tr '[:upper:]' '[:lower:]'); fi
  if [ -z "$ENGINE" ]; then
    case $PULLED_FMT in
      safetensors) ENGINE=mlx ;;
      gguf)        ENGINE=gguf ;;
    esac
  fi
}

# check_engine [strict]: is the stored copy the MLX build? On Apple silicon,
# Ollama 0.40+ prefers the MLX variant of a manifest-list tag.
check_engine() {
  local strict=${1:-} verdict=warn label
  if [ "$IS_ARM" != "1" ]; then return; fi
  if [ "$strict" = "strict" ]; then verdict=fail; fi
  if [ -n "$AVAIL" ]; then info "Engine variants this tag offers: $AVAIL"; fi
  case $ENGINE in
    mlx)
      pass "You have the MLX build: Ollama runs it on Apple's MLX engine"
      return ;;
    "")
      info "Engine not reported by this Ollama version; --test shows it once the model is loaded"
      return ;;
    ggml)         label="ggml (GGUF)" ;;
    llamacpp|gguf) label="llama.cpp (GGUF)" ;;
    *)            label=$ENGINE ;;
  esac
  case ",$AVAIL," in
    *,mlx,*)
      $verdict "You have the $label build, but this tag also has an MLX build, which runs faster on Apple silicon" "$(mlx_fix)" ;;
    *)
      if [ -n "$OLL_VER" ] && ! ver_ge "$OLL_VER" "$MLX_GEMMA4_OLLAMA"; then
        $verdict "You have the $label build; Ollama $OLL_VER does not pull $MODEL as an MLX build by default" "$(mlx_fix)"
      elif [ -n "$AVAIL" ]; then
        $verdict "This tag offers no MLX build (only: $AVAIL), so it runs on $label" \
          "use a tag that has one (see ollama.com/library/$MNAME/tags${MLX_ALT:+, for example $MLX_ALT})"
      else
        $verdict "You have the $label build; this Ollama did not report whether an MLX build exists" "$(mlx_fix)"
      fi ;;
  esac
}

# --------------------------------------------------------------- 6. Test --

check_test() {
  section "6. Test run"
  if [ "$SERVER_UP" = "0" ] || [ "$MODEL_PRESENT" = "0" ]; then
    info "Skipped: needs a running server and the model pulled"; return
  fi
  local body resp out len count dur load err toks ps vram engine log last
  body=$(printf '{"model":"%s","prompt":"%s","stream":false,"keep_alive":"10m","options":{"num_predict":64}}' \
    "$MODEL" "Answer in one short sentence: why is the sky blue?")
  info "Loading $MODEL and generating 64 tokens (the first load can take a minute)..."
  resp=$(curl -sS --max-time 900 -H 'Content-Type: application/json' -d "$body" "$URL/api/generate" 2>&1)
  out=$(jx '[ (d.response || d.thinking || "").length, d.eval_count || 0, d.eval_duration || 0,
              d.load_duration || 0, d.error || "" ].join("|")' "$resp")
  IFS='|' read -r len count dur load err <<< "$out"
  if [ -n "$err" ] || [ -z "$out" ]; then
    fail "Generation failed: ${err:-$resp}" "see ~/.ollama/logs/server.log"
    return
  fi
  if [ "${count:-0}" -gt 0 ] 2>/dev/null && [ "${dur:-0}" -gt 0 ] 2>/dev/null; then
    toks=$(awk -v c="$count" -v d="$dur" 'BEGIN { printf "%.1f", c / (d / 1e9) }')
    pass "Generated $count tokens at $toks tokens/s (load $(awk -v l="${load:-0}" 'BEGIN { printf "%.1f", l / 1e9 }') s)"
    if awk -v t="$toks" -v s="$SLOW_TOKS" 'BEGIN { exit !(t < s) }'; then
      warn "Slower than expected (below $SLOW_TOKS tokens/s)" \
        "check Low Power Mode, close memory-heavy apps, and see GPU use below"
    fi
  elif [ "${len:-0}" -gt 0 ] 2>/dev/null; then
    pass "Model answered (no timing data returned)"
  else
    fail "Model returned an empty answer"
  fi

  ps=$(curl -fsS --max-time 10 "$URL/api/ps" 2>/dev/null)
  out=$(jx '(function () {
    var m = (d.models || []).filter(function (x) {
      return x.name === a1 || x.model === a1 || x.name === a2 || x.model === a2;
    })[0];
    if (!m) return "";
    return [m.size ? Math.round(100 * (m.size_vram || 0) / m.size) : "", (m.runner || "").toLowerCase()].join("|");
  })()' "$ps" "$FULL" "$BASE")
  IFS='|' read -r vram engine <<< "$out"
  if [ -z "$vram" ]; then
    info "Could not read GPU use from /api/ps"
  elif ((vram >= 99)); then
    pass "Runs 100% on the GPU"
  else
    warn "Only ${vram}% of the model is on the GPU; the rest runs on the CPU (much slower)" \
      "free memory, raise iogpu.wired_limit_mb, or use a shorter context"
  fi

  case $engine in
    mlx) pass "Engine: MLX (Ollama reports runner=mlx for the loaded model)" ;;
    "")  ;;
    *)   if [ "$IS_ARM" = "1" ]; then
           warn "Engine: $engine, not MLX" \
             "$(mlx_fix)"
         else
           info "Engine: $engine"
         fi ;;
  esac
  log="$HOME/.ollama/logs/server.log"
  if [ -z "$engine" ] && [ -f "$log" ]; then
    last=$(tail -n 400 "$log" | grep -iE 'mlx|llama-server|starting runner' | tail -n 1)
    case $last in
      *[Mm][Ll][Xx]*) info "Engine: MLX (from server.log)" ;;
      "")             info "Engine: not identified in server.log" ;;
      *)              info "Engine: llama.cpp on Metal (from server.log)" ;;
    esac
  fi
}

# ------------------------------------------------ --verify-file download --

verify_download() {
  section "Verify download: $VERIFY_FILE"
  local tag sums h line asset tmpd out team rel
  if [ ! -f "$VERIFY_FILE" ]; then fail "File not found: $VERIFY_FILE"; return; fi
  if [ "$OFFLINE" = "1" ]; then fail "--verify-file needs the internet to fetch sha256sum.txt"; return; fi

  tag=$RELEASE
  if [ -z "$tag" ] && have ollama; then
    CLI_VER=$(ollama --version 2>&1 | ver_of)
    if [ -n "$CLI_VER" ]; then tag="v$CLI_VER"; fi
  fi
  if [ -z "$tag" ]; then
    rel=$(curl -fsSL --max-time 15 -H 'Accept: application/vnd.github+json' "$GH_API/releases/latest" 2>/dev/null)
    tag=$(jx 'd.tag_name' "$rel")
  fi
  if [ -z "$tag" ]; then fail "Could not work out which release to check against" "pass --release vX.Y.Z"; return; fi

  sums=$(curl -fsSL --max-time 30 "$GH_DL/$tag/sha256sum.txt" 2>/dev/null)
  if [ -z "$sums" ]; then
    fail "Could not download sha256sum.txt for $tag" "check the tag name, or pass --release vX.Y.Z"
    return
  fi
  h=$(sha256_of "$VERIFY_FILE")
  line=$(printf '%s\n' "$sums" | grep -i "^${h}[[:space:]]" | head -n 1)
  if [ -n "$line" ]; then
    asset=${line##* }; asset=${asset#./}
    pass "SHA-256 matches $asset in the $tag sha256sum.txt"
  else
    fail "SHA-256 $h is not listed in the $tag sha256sum.txt" \
      "download again from github.com/ollama/ollama/releases/tag/$tag, or pass the right --release"
  fi
  info "The checksum and the download both come from GitHub; Apple's notarization below is the independent check"

  case $VERIFY_FILE in
    *.dmg)
      if codesign --verify --strict "$VERIFY_FILE" >/dev/null 2>&1; then
        pass "Disk image signature intact"
      else
        fail "Disk image signature check failed"
      fi
      team=$(codesign -dv --verbose=4 "$VERIFY_FILE" 2>&1 | sed -n 's/^TeamIdentifier=//p' | head -n 1)
      check_team "$team" "Disk image"
      out=$(spctl --assess --type open --context context:primary-signature -vv "$VERIFY_FILE" 2>&1)
      if printf '%s\n' "$out" | grep -q ': accepted' &&
         printf '%s\n' "$out" | grep -q 'source=Notarized Developer ID'; then
        pass "Gatekeeper accepts the disk image as notarized by Apple"
      else
        fail "Gatekeeper did not confirm notarization: $(printf '%s' "$out" | tr '\n' ' ')"
      fi
      info "After installing, run this script without --verify-file to check the app itself" ;;
    *.zip)
      tmpd="$TMP/unzipped"; mkdir -p "$tmpd"
      if ditto -x -k "$VERIFY_FILE" "$tmpd" 2>/dev/null && [ -d "$tmpd/Ollama.app" ]; then
        verify_app "$tmpd/Ollama.app"
      else
        fail "Could not find Ollama.app inside the zip"
      fi ;;
    *.tgz|*.tar.gz)
      info "CLI-only archive: the checksum is the check here (the binaries inside are signed; extract and run codesign -dv to inspect)" ;;
    *)
      warn "Not a macOS release file (.dmg, .zip or .tgz); only the checksum was checked" ;;
  esac
}

# ------------------------------------------------------------------- main --

summary() {
  section "Summary"
  printf '  %sPASS %d%s   %sWARN %d%s   %sFAIL %d%s\n' \
    "$C_PASS" "$N_PASS" "$C_OFF" "$C_WARN" "$N_WARN" "$C_OFF" "$C_FAIL" "$N_FAIL" "$C_OFF"
  if [ -n "$VERIFY_FILE" ]; then
    if ((N_FAIL == 0)); then printf '  The download checks out.\n'; else printf '  Do not install this file.\n'; fi
  elif ((N_FAIL > 0)); then
    printf '  Not ready: fix the FAIL items above, then run this again.\n'
  elif [ "$MODEL_PRESENT" = "1" ]; then
    printf '  Ready. Start chatting with: ollama run %s\n' "$MODEL"
    if [ "$DO_TEST" = "0" ]; then printf '  Add --test to measure speed and GPU use.\n'; fi
  elif [ "$NO_MLX" = "1" ]; then
    printf '  Install Ollama %s first (llm/scripts/install-ollama-macos.sh), then run this again with --pull.\n' "$REC_OLLAMA"
  else
    printf '  Ready to pull: %s (or run this with --pull)\n' "$(pull_cmd)"
  fi
}

printf '%sOllama + %s check for macOS%s (%s)\n' "$C_BOLD" "$MODEL" "$C_OFF" "$(date '+%Y-%m-%d %H:%M')"

if [ -n "$VERIFY_FILE" ]; then
  verify_download
else
  check_system
  check_tools
  check_install
  check_server
  check_model
  if [ "$DO_TEST" = "1" ]; then check_test; fi
fi
summary
if ((N_FAIL > 0)); then exit 1; fi
exit 0
