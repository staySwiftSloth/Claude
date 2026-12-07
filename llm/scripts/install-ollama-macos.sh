#!/bin/bash
#
# install-ollama-macos.sh
#
# Installs the Ollama app on an Apple silicon Mac after verifying the download,
# and saves Ollama's Apple Team ID so verify-ollama-gemma4-macos.sh can check
# the signer on every later run:
#
#   1. Checks   macOS MIN_MACOS_MAJOR or later, Apple silicon (not Rosetta),
#               free disk, which Ollama is installed now
#   2. Download Ollama-darwin.zip from the latest GitHub release (or --version),
#               and its sha256sum.txt; the SHA-256 must match
#   3. Verify   intact code signature, Apple Developer ID, bundle identifier,
#               Gatekeeper notarization, Team ID (must match a pinned one)
#   4. Install  quits Ollama, moves the old app aside (never deletes files
#               inside it, which macOS can block), copies the new one in,
#               moves the old one to the Trash, opens Ollama and waits for
#               the server
#   5. Pin      saves the Team ID to ~/.config/ollama-gemma4/team-id
#
# The Team ID is pinned from the first run: KNOWN_TEAM_ID is the one in the
# signature of the official v0.40.21 release (Developer ID Application: Infra
# Technologies, Inc). A saved ID, OLLAMA_EXPECTED_TEAM_ID or --team-id wins.
#
# If the installed Ollama already meets MIN_OLLAMA it is left alone (use
# --force to reinstall); its signature is still checked and its Team ID saved.
# Written for the bash 3.2 that ships with macOS; uses only built-in tools.
#
# Usage: install-ollama-macos.sh [options]
#   --version X.Y.Z   release to install (default: the latest GitHub release;
#                     REC_OLLAMA if GitHub cannot be reached)
#   --force           install even if the installed Ollama meets the minimum
#   --team-id ID      Apple Team ID the download must be signed with
#                     (default: --team-id, OLLAMA_EXPECTED_TEAM_ID, the saved
#                     one, then KNOWN_TEAM_ID)
#   --dir PATH        folder to install Ollama.app into (default: /Applications)
#   --debug           print every command as it runs (to stderr), to see
#                     exactly where and why something failed
#   -h, --help        show this help
#
# Exit status: 0 installed or already fine, 1 a check failed, 2 bad usage.
#
# Sources: release assets and sha256sum.txt from .github/workflows/release.yaml;
# Ollama-darwin.zip is the notarized, stapled Ollama.app (scripts/build_darwin.sh);
# identifiers com.electron.ollama and ai.ollama.ollama from the same script.

# ---------------------------------------------------------------- settings --

MIN_MACOS_MAJOR=27
MIN_OLLAMA="0.40.0"     # ollama pull takes --runner mlx (used for gemma4:e2b-mlx)
REC_OLLAMA="0.40.21"    # the release tested with these scripts; fallback if "latest" cannot be resolved
MIN_FREE_GB=2           # the app is about 1 GB unpacked
TEAM=""
APP_ID="com.electron.ollama"
INSTALL_DIR="/Applications"
VERSION=""
FORCE=0
# Ollama's Apple Team ID, read from the code signature of the official
# Ollama-darwin.zip v0.40.21 (SHA-256 b5e12ce9...509077): app, CLI and MLX
# library are all signed "Developer ID Application: Infra Technologies, Inc
# (3MU9H2V9Y9)".
KNOWN_TEAM_ID="3MU9H2V9Y9"
TEAM_ID_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/ollama-gemma4/team-id"
EXPECTED_TEAM_ID="${OLLAMA_EXPECTED_TEAM_ID:-}"; TEAM_ID_SRC="OLLAMA_EXPECTED_TEAM_ID"
if [ -z "$EXPECTED_TEAM_ID" ] && [ -f "$TEAM_ID_FILE" ]; then
  EXPECTED_TEAM_ID=$(tr -cd 'A-Z0-9' < "$TEAM_ID_FILE"); TEAM_ID_SRC="saved in $TEAM_ID_FILE"
fi
if [ -z "$EXPECTED_TEAM_ID" ]; then EXPECTED_TEAM_ID=$KNOWN_TEAM_ID; TEAM_ID_SRC="Ollama's known Team ID"; fi

# Overridable for mirrors and testing.
GH_DL="${OLLAMA_GITHUB_DOWNLOAD:-https://github.com/ollama/ollama/releases/download}"
GH_LATEST="${OLLAMA_GITHUB_LATEST:-https://github.com/ollama/ollama/releases/latest}"
RAW_HOST=${OLLAMA_HOST:-127.0.0.1:11434}

# ------------------------------------------------------------------ output --

if [ -t 1 ]; then
  C_PASS=$'\033[32m'; C_FAIL=$'\033[31m'; C_INFO=$'\033[36m'; C_BOLD=$'\033[1m'; C_OFF=$'\033[0m'
else
  C_PASS=""; C_FAIL=""; C_INFO=""; C_BOLD=""; C_OFF=""
fi
section() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$1" "$C_OFF"; }
pass()    { printf '  %s[PASS]%s %s\n' "$C_PASS" "$C_OFF" "$1"; }
info()    { printf '  %s[INFO]%s %s\n' "$C_INFO" "$C_OFF" "$1"; }
die() {
  printf '  %s[FAIL]%s %s\n' "$C_FAIL" "$C_OFF" "$1"
  if [ -n "${2:-}" ]; then printf '         fix: %s\n' "$2"; fi
  printf '\nNothing was installed.\n'
  exit 1
}
usage() { sed -n '/^# Usage:/,/^# Exit status/p' "$0" | sed 's/^# \{0,1\}//'; }

# ----------------------------------------------------------------- helpers --

have()   { command -v "$1" >/dev/null 2>&1; }
ver_of() { grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -n 1; }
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
sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }
# app_version APP: CFBundleShortVersionString from Info.plist. Reads a file and
# runs nothing from the app, so it is safe before the app is verified.
app_version() {
  defaults read "$1/Contents/Info" CFBundleShortVersionString 2>/dev/null | ver_of
}
server_url() {
  local h=$RAW_HOST
  h=${h#http://}; h=${h%%/*}
  case $h in 0.0.0.0*|"") h=127.0.0.1:11434 ;; *:*) ;; *) h=$h:11434 ;; esac
  printf 'http://%s\n' "$h"
}

# verify_app PATH: sets TEAM to the app's Team ID, or dies.
verify_app() {
  local app=$1 out ident team auth
  codesign --verify --deep --strict "$app" >/dev/null 2>&1 ||
    die "Code signature check failed for $app (files changed or damaged)"
  out=$(codesign -dv --verbose=4 "$app" 2>&1)
  ident=$(printf '%s\n' "$out" | sed -n 's/^Identifier=//p' | head -n 1)
  team=$(printf '%s\n' "$out" | sed -n 's/^TeamIdentifier=//p' | head -n 1)
  auth=$(printf '%s\n' "$out" | sed -n 's/^Authority=//p' | head -n 1)
  case $auth in
    "Developer ID Application:"*) ;;
    *) die "Not signed with an Apple Developer ID (Authority: ${auth:-none})" ;;
  esac
  [ "$ident" = "$APP_ID" ] || die "Unexpected bundle identifier ${ident:-none} (Ollama's build uses $APP_ID)"
  case $team in ""|"not set") die "No Apple Team ID in the signature" ;; esac
  out=$(spctl --assess --type execute -vv "$app" 2>&1)
  if ! printf '%s\n' "$out" | grep -q ': accepted' ||
     ! printf '%s\n' "$out" | grep -q 'source=Notarized Developer ID'; then
    die "Gatekeeper did not confirm Apple notarization: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  if [ -n "$EXPECTED_TEAM_ID" ] && [ "$team" != "$EXPECTED_TEAM_ID" ]; then
    die "Team ID $team does not match $EXPECTED_TEAM_ID ($TEAM_ID_SRC)" \
      "do not install it. If Ollama announced a new signer, check that first, then pass --team-id $team"
  fi
  TEAM=$team
}

save_team_id() {
  local team=$1
  if [ "$(cat "$TEAM_ID_FILE" 2>/dev/null)" = "$team" ]; then
    pass "Team ID $team already saved in $TEAM_ID_FILE"
    return
  fi
  if ! { mkdir -p "$(dirname "$TEAM_ID_FILE")" &&
         printf '%s\n' "$team" > "$TEAM_ID_FILE" && chmod 600 "$TEAM_ID_FILE"; }; then
    die "Could not write $TEAM_ID_FILE"
  fi
  pass "Team ID $team saved to $TEAM_ID_FILE"
  info "verify-ollama-gemma4-macos.sh reads it; a change of signer will then fail"
}

# -------------------------------------------------------------- arguments --

need_value() {
  if [ -z "${2:-}" ]; then printf '%s needs a value\n\n' "$1" >&2; usage >&2; exit 2; fi
}
while [ $# -gt 0 ]; do
  case $1 in
    --version) need_value "$1" "${2:-}"; VERSION=${2#v}; shift ;;
    --force)   FORCE=1 ;;
    --debug)   DEBUG=1 ;;
    --team-id) need_value "$1" "${2:-}"; EXPECTED_TEAM_ID=$2; TEAM_ID_SRC="--team-id"; shift ;;
    --dir)     need_value "$1" "${2:-}"; INSTALL_DIR=${2%/}; shift ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if [ "${DEBUG:-0}" = "1" ]; then
  PS4='+ ${BASH_SOURCE##*/}:${LINENO}: '
  set -x
fi
VERSION_NOTE=""
if [ -z "$VERSION" ]; then
  # /releases/latest redirects to /releases/tag/vX.Y.Z (pre-releases are skipped).
  latest_url=$(curl -fsSL --max-time 20 -o /dev/null -w '%{url_effective}' "$GH_LATEST" 2>/dev/null) || latest_url=""
  latest=${latest_url##*/}; latest=${latest#v}
  if [[ $latest =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    VERSION=$latest; VERSION_NOTE="latest release from $GH_LATEST"
  else
    VERSION=$REC_OLLAMA; VERSION_NOTE="could not read the latest release from GitHub; using the tested $REC_OLLAMA"
  fi
fi
if ! [[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then printf 'Invalid version: %s\n' "$VERSION" >&2; exit 2; fi
if ! [[ $EXPECTED_TEAM_ID =~ ^[A-Z0-9]*$ ]]; then printf 'Invalid Team ID: %s\n' "$EXPECTED_TEAM_ID" >&2; exit 2; fi
if [ "$(uname -s)" != "Darwin" ]; then printf 'This script is for macOS.\n' >&2; exit 2; fi
if ! ver_ge "$VERSION" "$MIN_OLLAMA"; then
  printf 'Version %s is below the minimum %s for Gemma 4 on MLX.\n' "$VERSION" "$MIN_OLLAMA" >&2; exit 2
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/install-ollama.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT
APP="$INSTALL_DIR/Ollama.app"

printf '%sInstall Ollama %s for macOS%s (%s)\n' "$C_BOLD" "$VERSION" "$C_OFF" "$(date '+%Y-%m-%d %H:%M')"

# ------------------------------------------------------------- 1. Checks --

section "1. Checks"
[ -z "$VERSION_NOTE" ] || info "Version $VERSION: $VERSION_NOTE"
os_ver=$(sw_vers -productVersion 2>/dev/null)
if [ "${os_ver%%.*}" -ge "$MIN_MACOS_MAJOR" ] 2>/dev/null; then
  pass "macOS $os_ver (this setup expects macOS $MIN_MACOS_MAJOR or later)"
else
  die "macOS ${os_ver:-unknown} is older than macOS $MIN_MACOS_MAJOR" "update macOS in System Settings > General > Software Update"
fi
if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = "1" ]; then
  die "This shell runs under Rosetta" "turn off 'Open using Rosetta' for Terminal and run again"
fi
[ "$(uname -m)" = "arm64" ] || die "Not an Apple silicon Mac ($(uname -m))"
pass "Apple silicon: $(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
for t in curl shasum codesign spctl ditto defaults; do have "$t" || die "Missing built-in tool: $t"; done
if ! { [ -d "$INSTALL_DIR" ] && [ -w "$INSTALL_DIR" ]; }; then
  die "Cannot write to $INSTALL_DIR" "run as an administrator account, or pass --dir"
fi
free_gb=$(df -Pk "$INSTALL_DIR" | awk 'NR == 2 { printf "%d", $4 / 1048576 }')
[ "${free_gb:-0}" -ge "$MIN_FREE_GB" ] || die "Only ${free_gb:-0} GB free on the volume holding $INSTALL_DIR"

# Only the app in INSTALL_DIR counts: an ollama on PATH (Homebrew, a copied
# binary) cannot be verified as Ollama's notarized build, so it never skips the install.
installed=""
if [ -d "$APP" ]; then installed=$(app_version "$APP"); fi
if [ -n "$installed" ]; then
  info "Installed now: Ollama $installed ($APP)"
else
  info "Ollama.app is not in $INSTALL_DIR"
  if have ollama; then
    info "An ollama on PATH ($(command -v ollama)) is not the app; it is left alone. Quit it if it runs a server"
  fi
fi
info "Expected Team ID: $EXPECTED_TEAM_ID ($TEAM_ID_SRC)"

if [ -n "$installed" ] && ver_ge "$installed" "$MIN_OLLAMA" && [ "$FORCE" = "0" ]; then
  pass "Ollama $installed meets the minimum $MIN_OLLAMA: not reinstalling (use --force to install $VERSION)"
  section "Pin the installed app's Team ID"
  verify_app "$APP"; team=$TEAM
  pass "Installed app is intact, Developer ID signed and notarized (Team ID $team)"
  save_team_id "$team"
  if ! ver_ge "$installed" "$REC_OLLAMA"; then
    info "Recommended: $REC_OLLAMA. Run with --force to install it"
  fi
  printf '\nDone. Next: llm/scripts/verify-ollama-gemma4-macos.sh --pull\n'
  exit 0
fi

# ----------------------------------------------------------- 2. Download --

section "2. Download Ollama $VERSION"
zip="$TMP/Ollama-darwin.zip"
info "From $GH_DL/v$VERSION/"
curl -fL --progress-bar --max-time 1800 -o "$zip" "$GH_DL/v$VERSION/Ollama-darwin.zip" ||
  die "Download of Ollama-darwin.zip failed" "check the version exists on github.com/ollama/ollama/releases"
sums=$(curl -fsSL --max-time 60 "$GH_DL/v$VERSION/sha256sum.txt") ||
  die "Could not download sha256sum.txt for v$VERSION"
h=$(sha256_of "$zip")
want=$(printf '%s\n' "$sums" | awk '$2 ~ /(^|\/)Ollama-darwin\.zip$/ { print $1; exit }')
[ -n "$want" ] || die "sha256sum.txt for v$VERSION does not list Ollama-darwin.zip"
[ "$h" = "$want" ] || die "SHA-256 of the download ($h) does not match sha256sum.txt ($want)" "download again"
pass "SHA-256 matches the v$VERSION sha256sum.txt ($h)"
info "Both came from GitHub; Apple's notarization below is the independent check"

# ------------------------------------------------------------- 3. Verify --

section "3. Verify the app"
mkdir -p "$TMP/x"
if ! { ditto -x -k "$zip" "$TMP/x" 2>/dev/null && [ -d "$TMP/x/Ollama.app" ]; }; then
  die "Could not find Ollama.app inside the zip"
fi
verify_app "$TMP/x/Ollama.app"; team=$TEAM
pass "Signature intact, Developer ID signed, notarized by Apple, Team ID $team ($TEAM_ID_SRC)"
newver=$(app_version "$TMP/x/Ollama.app")
[ "$newver" = "$VERSION" ] || die "The app's Info.plist says version ${newver:-unknown}, not $VERSION"
pass "App version $newver"

# ------------------------------------------------------------ 4. Install --

section "4. Install to $APP"
if pgrep -x Ollama >/dev/null 2>&1; then
  info "Quitting the running Ollama app"
  osascript -e 'quit app "Ollama"' >/dev/null 2>&1
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Ollama >/dev/null 2>&1 || break; sleep 1; done
  if pgrep -x Ollama >/dev/null 2>&1; then
    die "Ollama is still running" "quit it from the menu bar icon (Quit Ollama), then run this again"
  fi
fi
# Replace the app without deleting the old one first. Changing files inside an
# app bundle is what macOS blocks for other programs (the Apple forum threads
# 779326 and 761436); whether moving the whole bundle is allowed is NOT confirmed
# by those threads, so the move is checked and the script stops with a fix if it fails.
old=""
if [ -d "$APP" ]; then
  old="$INSTALL_DIR/Ollama.app.previous-$(date +%Y%m%d-%H%M%S)"
  if ! err=$(mv "$APP" "$old" 2>&1); then
    die "macOS did not let this script move the old $APP aside: ${err:-no reason given}" \
      "System Settings > Privacy & Security > App Management: turn on Terminal, then run this again (or drag Ollama.app to the Trash yourself first)"
  fi
fi
restore() {
  rm -rf "$APP"
  if [ -n "$old" ]; then mv "$old" "$APP"; fi
}
if ! err=$(ditto "$TMP/x/Ollama.app" "$APP" 2>&1); then
  restore
  die "Copying the app failed (${err:-no reason given}); the previous version was put back"
fi
if ! codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  restore
  die "The installed copy failed its signature check; the previous version was put back"
fi
pass "Installed Ollama $VERSION to $APP"
if [ -n "$old" ]; then
  if [ -d "$HOME/.Trash" ] && mv "$old" "$HOME/.Trash/Ollama $installed $(date +%H.%M.%S).app" 2>/dev/null; then
    info "The previous version ($installed) is in the Trash"
  else
    info "The previous version ($installed) is at $old: drag it to the Trash"
  fi
fi

open -a "$APP" 2>/dev/null || info "Open Ollama yourself: open -a Ollama"
url=$(server_url); srv=""
for _ in $(seq 1 30); do
  srv=$(curl -fsS --max-time 2 "$url/api/version" 2>/dev/null | ver_of)
  [ -n "$srv" ] && break
  sleep 1
done
if [ "$srv" = "$VERSION" ]; then
  pass "Server answering at $url with version $srv"
elif [ -n "$srv" ]; then
  info "Server at $url still reports $srv: an older server is still running. Quit it (pkill -x ollama), then: open -a Ollama"
else
  info "Server not answering yet at $url; it starts when the app finishes opening"
fi
if ! have ollama; then
  info "The ollama command is not on your PATH yet: the app offers to link it the first time it opens"
fi

# ---------------------------------------------------------------- 5. Pin --

section "5. Pin the Team ID"
save_team_id "$team"

printf '\nDone. Next: llm/scripts/verify-ollama-gemma4-macos.sh --pull\n'
exit 0
