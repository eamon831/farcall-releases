#!/bin/bash
# Farcall installer for the Mac, published with each release as install.sh
# (tool/publish_release.sh). Usage, from the README:
#
#   curl -fsSL https://github.com/eamon831/farcall-releases/releases/latest/download/install.sh | bash
#
# Downloads farcall-mac.zip from the newest release, checks its SHA-256
# against that release's update.json, installs Farcall.app into
# /Applications (or ~/Applications when this account cannot write there)
# and opens it; the app's setup takes over. Files fetched with curl carry
# no quarantine flag, so Gatekeeper does not stop the first open.
# bash, not zsh: it runs from a pipe on any Mac. No python (a fresh Mac's
# python3 is a stub that offers to install developer tools).

set -euo pipefail
# Tests only: FARCALL_BASE (e.g. file:///…/stage), FARCALL_DEST (a folder),
# FARCALL_NO_OPEN=1.
BASE=${FARCALL_BASE:-https://github.com/eamon831/farcall-releases/releases/latest/download}
say()  { printf '[farcall] %s\n' "$*"; }
fail() { printf '[farcall] error: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "this installer is for macOS"
[ "$(uname -m)" = arm64 ] || fail "Farcall needs an Apple Silicon Mac (this one is $(uname -m))"
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 13 ] || fail "Farcall needs macOS 13 or later (this is $(sw_vers -productVersion))"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

say "checking the newest release"
curl -fsSL "$BASE/update.json" -o "$tmp/update.json" || fail "could not read $BASE/update.json"
json=$(tr -d '\n' < "$tmp/update.json")
version=$(printf '%s' "$json" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')
build=$(printf '%s' "$json" | sed -n 's/.*"build":\([0-9]*\).*/\1/p')
url=$(printf '%s' "$json" | sed -n 's/.*"url":"\([^"]*\)".*/\1/p')
sha=$(printf '%s' "$json" | sed -n 's/.*"sha256":"\([0-9a-f]*\)".*/\1/p')
[ -n "$url" ] && [ ${#sha} -eq 64 ] || fail "update.json is not what was expected"

say "downloading Farcall $version ($build)"
curl -fL --progress-bar "$url" -o "$tmp/farcall-mac.zip" || fail "download failed"
got=$(shasum -a 256 "$tmp/farcall-mac.zip" | cut -d' ' -f1)
[ "$got" = "$sha" ] || fail "the download does not match its checksum (got $got)"
say "checksum ok (SHA-256 ${sha:0:12}…)"
ditto -x -k "$tmp/farcall-mac.zip" "$tmp/x" || fail "could not unpack"
[ -d "$tmp/x/Farcall.app" ] || fail "no Farcall.app in the download"

dest=${FARCALL_DEST:-/Applications}
[ -w "$dest" ] || dest="$HOME/Applications"
mkdir -p "$dest"
# Only the copy being replaced, and only this account's: matching any
# Farcall made a local test quit another account's and another folder's
# window (2026-10-11). Stopped by path (TERM), not "the app named Farcall".
exe="$dest/Farcall.app/Contents/MacOS/Farcall"
if pgrep -u "$(id -u)" -f -- "$exe" >/dev/null; then
  say "quitting the running Farcall in $dest"
  pkill -u "$(id -u)" -f -- "$exe" || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -u "$(id -u)" -f -- "$exe" >/dev/null || break; sleep 0.5; done
fi
if [ -d "$dest/Farcall.app" ]; then
  # Replace the contents (an account may own the bundle but not its folder).
  rsync -a --delete "$tmp/x/Farcall.app/" "$dest/Farcall.app/" || fail "could not update $dest/Farcall.app"
else
  ditto "$tmp/x/Farcall.app" "$dest/Farcall.app" || fail "could not install into $dest"
fi
say "installed $dest/Farcall.app; opening it: follow the setup in its window"
[ "${FARCALL_NO_OPEN:-}" = 1 ] || open "$dest/Farcall.app"
