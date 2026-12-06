#!/bin/bash
#
# verify-ollama-gemma4-macos.sh
#
# Checks that a Mac is ready to run Gemma 4 26B-A4B in Ollama, and verifies
# where Ollama and the model came from:
#
#   1. System   macOS version, Apple silicon (not Rosetta), RAM, GPU memory
#               limit, free disk, Low Power Mode
#   2. Tools    the built-in commands these checks use, and the ollama CLI
#   3. Ollama   install origin, Apple code signature, notarization, Team ID,
#               version (Gemma 4 and MLX minimums) and latest release
#   4. Server   running, same version as the CLI, not exposed to the network
#   5. Model    pulled, which engine variant you have (MLX or llama.cpp),
#               matches the Ollama registry, and every model file re-hashed
#               against the SHA-256 it is named after
#   6. Test     (only with --test) loads the model, measures tokens/second,
#               how much of it runs on the GPU and which engine served it
#
# By default the script only reads: it changes nothing. --pull downloads the
# model and --test loads it into memory. Written for the bash 3.2 that ships
# with macOS; it needs nothing that macOS does not already include.
#
# Usage: verify-ollama-gemma4-macos.sh [options]
#   --model NAME        model to check (default: gemma4:26b)
#   --pull              pull the model if it is missing
#   --test              run a short prompt and report speed and GPU use
#   --quick             skip re-hashing the model files (saves ~30-60 s)
#   --verify-file PATH  verify a downloaded Ollama.dmg, Ollama-darwin.zip or
#                       ollama-darwin.tgz against the release's sha256sum.txt
#                       and Apple's signature and notarization, then exit
#   --release vX.Y.Z    release to check --verify-file against
#                       (default: the installed version, else the latest)
#   --team-id ID        Apple Team ID you expect Ollama to be signed with
#                       (or set OLLAMA_EXPECTED_TEAM_ID)
#   --offline           skip the checks that need the internet
#   -h, --help          show this help
#
# Exit status: 0 no failures, 1 at least one failure, 2 bad usage.
#
# Sources for the thresholds (see llm/ in this repo for details):
#   macOS 14+ ............ ollama/ollama docs/macos.mdx
#   Signing identifiers .. ollama/ollama scripts/build_darwin.sh
#   sha256sum.txt ........ ollama/ollama .github/workflows/release.yaml
#   Model store layout ... ollama/ollama manifest/paths.go
#   MLX by default ....... ollama/ollama release v0.40.0 ("on Apple Silicon,
#                          model architectures supported by the MLX runtime
#                          will automatically run on MLX"; gemma4 is listed)
#   Engine variants ...... a tag can be a manifest list with one variant per
#                          engine; Apple silicon prefers mlx, then llamacpp,
#                          then ggml, and a pull fetches only that one
#                          (manifest/manifest.go runnerPreferences,
#                          server/images.go PullModel). /api/tags, /api/show
#                          and /api/ps report the runner (api/types.go).
#   Old copies ........... v0.40.2 upgraded older local models in the
#                          background; v0.40.3 paused that, so a copy pulled
#                          before 0.40 stays on llama.cpp until pulled again.
#   Ollama 0.20.0 for Gemma 4 and 16-19 GB for gemma4:26b come from release
#   write-ups and the ollama.com tag page.

# ---------------------------------------------------------------- settings --

MODEL="gemma4:26b"
DO_PULL=0
DO_TEST=0
QUICK=0
OFFLINE=0
VERIFY_FILE=""
RELEASE=""
EXPECTED_TEAM_ID="${OLLAMA_EXPECTED_TEAM_ID:-}"

MIN_MACOS_MAJOR=14
MIN_OLLAMA="0.20.0"
REC_OLLAMA="0.40.0"   # Gemma 4 runs on MLX by default from here
MIN_RAM_GB=24
REC_RAM_GB=32
MODEL_GB_DEFAULT=19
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

# -------------------------------------------------------------- arguments --

need_value() {
  if [ -z "${2:-}" ]; then printf '%s needs a value\n\n' "$1" >&2; usage >&2; exit 2; fi
}

while [ $# -gt 0 ]; do
  case $1 in
    --model)       need_value "$1" "${2:-}"; MODEL=$2; shift ;;
    --pull)        DO_PULL=1 ;;
    --test)        DO_TEST=1 ;;
    --quick)       QUICK=1 ;;
    --offline)     OFFLINE=1 ;;
    --verify-file) need_value "$1" "${2:-}"; VERIFY_FILE=$2; shift ;;
    --release)     need_value "$1" "${2:-}"; RELEASE=$2; shift ;;
    --team-id)     need_value "$1" "${2:-}"; EXPECTED_TEAM_ID=$2; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) printf 'Unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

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

case $MODEL in *:*) BASE=${MODEL%%:*}; TAG=${MODEL#*:} ;; *) BASE=$MODEL; TAG=latest ;; esac
case $BASE in */*) NS=${BASE%%/*}; MNAME=${BASE#*/} ;; *) NS=library; MNAME=$BASE ;; esac
FULL="$BASE:$TAG"

RAW_HOST=${OLLAMA_HOST:-$(launchctl_env OLLAMA_HOST)}
MODELS_DIR=${OLLAMA_MODELS:-$(launchctl_env OLLAMA_MODELS)}
MODELS_DIR=${MODELS_DIR:-$HOME/.ollama/models}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/verify-ollama.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT

OLLAMA_BIN=""; CLI_VER=""; APP=""; APP_TEAM=""; SERVER_UP=0; URL=""
RAM_GB=0; FREE_GB=""; MODEL_PRESENT=0; LOCAL_DIGEST=""; IS_ARM=0
ENTRY=""; PULLED_RUNNER=""; PULLED_FMT=""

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
  elif [ -n "$EXPECTED_TEAM_ID" ]; then
    if [ "$1" = "$EXPECTED_TEAM_ID" ]; then
      pass "$2 Team ID $1 matches the one you pinned"
    else
      fail "$2 Team ID $1 does not match the pinned $EXPECTED_TEAM_ID" \
        "do not run it; reinstall from ollama.com or github.com/ollama/ollama/releases"
    fi
  else
    info "$2 Team ID is $1. Pin it on later runs with --team-id $1"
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
    pass "macOS $os_ver (Ollama needs 14 Sonoma or later)"
  else
    fail "macOS ${os_ver:-unknown} is too old for current Ollama" "update to macOS 14 Sonoma or later"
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
    fail "Intel Mac ($arch): Ollama runs CPU-only, far too slow for a 26B model"
  fi

  mem=$(sysctl -n hw.memsize 2>/dev/null)
  RAM_GB=$(( ${mem:-0} / 1073741824 ))
  if ((RAM_GB >= REC_RAM_GB)); then
    pass "$RAM_GB GB unified memory (enough for the model and Ollama's MLX engine)"
  elif ((RAM_GB >= MIN_RAM_GB)); then
    warn "$RAM_GB GB unified memory: the 16-19 GB model fits, with little room for context" \
      "close other apps, or use a smaller Gemma 4 size (E4B or 12B)"
  else
    fail "$RAM_GB GB unified memory is not enough for $MODEL" "use a smaller Gemma 4 size (E4B or 12B)"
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
    pass "Ollama $CLI_VER (runs Gemma 4 on the MLX engine by default from $REC_OLLAMA)"
  elif ver_ge "$CLI_VER" "$MIN_OLLAMA"; then
    warn "Ollama $CLI_VER runs Gemma 4 on llama.cpp; Gemma 4 runs on the faster MLX engine by default only from $REC_OLLAMA" \
      "update Ollama from its menu bar icon (or download the latest release), then run: ollama pull $MODEL"
  else
    fail "Ollama $CLI_VER is too old for Gemma 4 (needs $MIN_OLLAMA or later)" \
      "update Ollama from its menu bar icon, or download the latest release"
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

# ------------------------------------------------------------- 4. Server --

check_server() {
  section "4. Ollama server"
  local resp srv_ver
  URL=$(ollama_url)
  resp=$(curl -fsS --max-time 5 "$URL/api/version" 2>/dev/null)
  srv_ver=$(printf '%s' "$resp" | ver_of)
  if [ -n "$srv_ver" ]; then
    SERVER_UP=1
    pass "Server answering at $URL (version $srv_ver)"
    if [ -n "$CLI_VER" ] && [ "$srv_ver" != "$CLI_VER" ]; then
      warn "Server version $srv_ver differs from the CLI ($CLI_VER)" \
        "quit Ollama from the menu bar and open it again, or stop old 'ollama serve' processes"
    fi
  else
    warn "No Ollama server answering at $URL" "open the Ollama app (open -a Ollama) or run 'ollama serve'"
  fi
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

# Re-hash every content-addressed file the manifest leads to. Small JSON files
# (configs, manifest lists, referenced manifests) are followed in turn.
verify_blobs() {
  local manifest=$1 queue seen="" d blob size actual
  local ok=0 bad=0 missing=0 bytes=0 badlist=""
  queue=$(digests_in "$manifest")
  while [ -n "$queue" ]; do
    d=${queue%%"$NL"*}
    if [[ $queue == *"$NL"* ]]; then queue=${queue#*"$NL"}; else queue=""; fi
    case $seen in *"$d"*) continue ;; esac
    seen="$seen $d"
    blob="$MODELS_DIR/blobs/sha256-$d"
    if [ ! -f "$blob" ]; then missing=$((missing + 1)); continue; fi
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
    fi
    if ((size < 1048576)) && [ "$(head -c 1 "$blob")" = "{" ]; then
      queue="$queue$NL$(digests_in "$blob")"
      queue=${queue#"$NL"}
    fi
  done

  if ((bad > 0)); then
    fail "$bad model file(s) do not match their SHA-256 name:$badlist" \
      "ollama rm $MODEL && ollama pull $MODEL"
  elif ((ok == 0)); then
    fail "None of the model's files were found in $MODELS_DIR/blobs" "ollama pull $MODEL"
  elif [ "$QUICK" = "1" ]; then
    pass "All $ok model files present ($(gib "$bytes") GB); hashing skipped (--quick)"
  else
    pass "All $ok model files re-hashed ($(gib "$bytes") GB): each matches its SHA-256 name"
  fi
  if ((missing > 0)) && ((bad == 0)); then
    info "$missing referenced file(s) not stored locally (normal for manifests that list several variants)"
  fi
}

check_model() {
  section "5. Model $MODEL"
  local entry name size digest fmt family params quant runners manifest reg need_gb reg_bytes

  manifest=$(find_manifest)
  read_entry
  entry=$ENTRY
  if [ -n "$entry" ] || [ -n "$manifest" ]; then MODEL_PRESENT=1; fi

  # Registry manifest: used for the size before a pull, and for provenance after.
  reg="$TMP/registry-manifest.json"
  if [ "$OFFLINE" = "1" ]; then
    reg=""
  elif ! fetch_manifest "application/vnd.ollama.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json" "$reg" &&
       ! fetch_manifest "application/vnd.docker.distribution.manifest.v2+json" "$reg"; then
    reg=""
  fi

  if [ "$MODEL_PRESENT" = "0" ]; then
    need_gb=$((MODEL_GB_DEFAULT + DISK_HEADROOM_GB))
    if [ -n "$reg" ]; then
      reg_bytes=$(grep -oE '"size"[[:space:]]*:[[:space:]]*[0-9]+' "$reg" | grep -oE '[0-9]+$' | awk '{ s += $1 } END { printf "%.0f", s }')
      if [ "${reg_bytes:-0}" -gt 1073741824 ] 2>/dev/null; then
        need_gb=$(( reg_bytes / 1073741824 + 1 + DISK_HEADROOM_GB ))
      fi
    fi
    if [ -n "$FREE_GB" ] && ((FREE_GB < need_gb)); then
      fail "Not enough free disk to pull it: ${FREE_GB} GB free, about ${need_gb} GB needed" \
        "free up space, or point OLLAMA_MODELS at a bigger drive"
      return
    fi
    if [ "$DO_PULL" = "1" ]; then
      if [ -z "$OLLAMA_BIN" ]; then fail "Cannot pull: Ollama is not installed"; return; fi
      if [ "$SERVER_UP" = "0" ]; then fail "Cannot pull: the Ollama server is not running"; return; fi
      info "Pulling $MODEL (Ollama checks each file's SHA-256 as it downloads)..."
      if "$OLLAMA_BIN" pull "$MODEL"; then
        pass "Pulled $MODEL"
        check_model_after_pull
        return
      fi
      fail "ollama pull $MODEL failed" "check the error above; Ollama older than $MIN_OLLAMA cannot pull Gemma 4"
      return
    fi
    warn "$MODEL is not pulled yet (about ${need_gb} GB with headroom; ${FREE_GB:-?} GB free)" \
      "ollama pull $MODEL   (or run this script with --pull)"
    return
  fi

  if [ -n "$entry" ]; then
    IFS='|' read -r name size digest fmt family params quant _ runners <<< "$entry"
    LOCAL_DIGEST=$digest
    pass "Pulled: $name, $(gib "${size:-0}") GB, ${params:-?} parameters, ${quant:-?}, format ${fmt:-?}"
    case $MNAME in
      gemma4*)
        case $family in
          gemma4*) pass "Model family reported by Ollama: $family" ;;
          *) warn "Ollama reports family '${family:-unknown}', not gemma4" "check that $MODEL is the model you meant" ;;
        esac ;;
    esac
    case $runners in *,*) info "Variants stored locally: $runners (each takes its own disk space)" ;; esac
    check_engine
  else
    pass "Pulled (manifest found; start the server for size and family details)"
    LOCAL_DIGEST=$(sha256_of "$manifest")
  fi

  # Provenance: the local manifest digest should be the registry's current one,
  # or one of the variants a manifest list names.
  if [ "$OFFLINE" = "1" ]; then
    info "Registry comparison skipped (--offline)"
  elif [ -z "$LOCAL_DIGEST" ]; then
    warn "Could not read the local model ID, so it was not compared with the registry"
  elif [ -z "$reg" ]; then
    info "Could not reach the Ollama registry to compare digests"
  else
    local r1 matched=0
    r1=$(sha256_of "$reg")
    if [ "$LOCAL_DIGEST" = "$r1" ] || grep -q "$LOCAL_DIGEST" "$reg"; then matched=1; fi
    if [ "$matched" = "1" ]; then
      pass "Matches the Ollama registry's current $FULL (ID ${LOCAL_DIGEST:0:12})"
    else
      warn "Local copy (ID ${LOCAL_DIGEST:0:12}) differs from the registry's current $FULL (the tag may have been updated since you pulled)" \
        "ollama pull $MODEL"
    fi
    if [ "$NS" = "library" ]; then
      info "Cross-check by eye: ID ${LOCAL_DIGEST:0:12} should appear on ollama.com/library/$MNAME/tags"
    fi
  fi

  if [ -n "$manifest" ]; then
    verify_blobs "$manifest"
  else
    warn "Manifest file not found under $MODELS_DIR (unfamiliar store layout); file hashing skipped"
  fi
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

# check_engine: which engine the pulled variant runs on. On Apple silicon,
# Ollama 0.40+ prefers the MLX variant of a manifest-list tag.
check_engine() {
  local show avail="" sel=""
  if [ "$IS_ARM" != "1" ]; then return; fi
  show=$(curl -fsS --max-time 10 -H 'Content-Type: application/json' \
    -d "{\"model\":\"$FULL\"}" "$URL/api/show" 2>/dev/null)
  if [ -n "$show" ]; then
    avail=$(jx '(d.manifests || []).map(function (m) { return (m.runner || "").toLowerCase(); }).filter(function (r) { return r; }).join(",")' "$show")
    sel=$(jx '((d.manifests || []).filter(function (m) { return m.selected; })[0] || {}).runner || ""' "$show")
  fi
  local eng=${PULLED_RUNNER:-$(printf '%s' "$sel" | tr '[:upper:]' '[:lower:]')}
  if [ -n "$avail" ]; then info "Engine variants this tag offers: $avail"; fi

  if [ "$eng" = "mlx" ] || { [ -z "$eng" ] && [ "$PULLED_FMT" = "safetensors" ]; }; then
    pass "You have the MLX variant: Ollama runs it on Apple's MLX engine"
    return
  fi
  if [ -z "$eng" ] && [ "$PULLED_FMT" != "gguf" ]; then
    info "Engine not reported by this Ollama version; --test shows it once the model is loaded"
    return
  fi
  case ",$avail," in
    *,mlx,*)
      warn "You have the llama.cpp (GGUF) variant, but this tag also has an MLX variant, which is faster on Apple silicon" \
        "ollama pull $MODEL   (Ollama $REC_OLLAMA+ on Apple silicon fetches the MLX variant; copies pulled before 0.40 are not upgraded automatically)" ;;
    *)
      if [ -n "$CLI_VER" ] && ! ver_ge "$CLI_VER" "$REC_OLLAMA"; then
        warn "You have the llama.cpp (GGUF) variant; Ollama $CLI_VER does not run Gemma 4 on MLX by default" \
          "update Ollama to $REC_OLLAMA or later, then run: ollama pull $MODEL"
      elif [ -n "$avail" ]; then
        warn "This tag offers no MLX variant (only: $avail), so it runs on llama.cpp" \
          "look for an -mlx tag on ollama.com/library/$MNAME/tags (for example ${MNAME}:26b-mlx)"
      else
        warn "You have the llama.cpp (GGUF) variant; this Ollama did not report whether an MLX variant exists" \
          "ollama pull $MODEL with Ollama $REC_OLLAMA+, then run this script again"
      fi ;;
  esac
}

check_model_after_pull() {
  local manifest
  manifest=$(find_manifest)
  MODEL_PRESENT=1
  read_entry
  if [ -n "$ENTRY" ]; then check_engine; fi
  if [ -n "$manifest" ]; then
    LOCAL_DIGEST=$(sha256_of "$manifest")
    verify_blobs "$manifest"
  else
    warn "Pulled, but no manifest file found under $MODELS_DIR (unfamiliar store layout); file hashing skipped"
  fi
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
      warn "Slower than expected (rough estimate for an M3 Pro: 25-35 tokens/s)" \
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
             "update Ollama to $REC_OLLAMA+ and run: ollama pull $MODEL (see section 5)"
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
  else
    printf '  Ready to pull: ollama pull %s (or run this with --pull)\n' "$MODEL"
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
