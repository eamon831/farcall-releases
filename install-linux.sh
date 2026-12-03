#!/bin/bash
# Farcall installer for Linux (x64), published with each release as
# install-linux.sh (tool/publish_release.sh); the twin of install/install.sh.
# From the README:
#
#   curl -fsSL https://github.com/eamon831/farcall-releases/releases/latest/download/install-linux.sh | bash
#
# Downloads farcall-linux.tar.gz from the newest release, checks its SHA-256
# against that release's linux.json, installs into ~/.local/opt/farcall (this
# account only, no sudo), adds a menu entry and opens it when there is a
# desktop; the app's setup takes over. The app's Update runs this same script
# (app/lib/presentation/features/desktop/pages/desktop_update.dart). A bridge this copy runs under systemd --user
# (app/lib/data/sources/platform/linux_service.dart) is stopped for the copy and started again.
# FARCALL_DEST (a folder): the app's Update passes its own; tests too.
# FARCALL_ZIP_URL, FARCALL_ZIP_SHA256 (and FARCALL_VERSION, FARCALL_BUILD for
# the messages): the app's Update passes the tarball's address and checksum
# from the feed it has VERIFIED (signed with the owner's key), after checking
# this script's own hash against that feed. Set, they are used and linux.json
# is not read again, so a feed swapped in between changes nothing. Unset (the
# README's curl one-liner, a first install) the feed is read as before.
# Tests only: FARCALL_BASE (a URL), FARCALL_NO_OPEN=1, FARCALL_NO_LOGIN=1.
#
# Server or desktop (plans/server-mode-assessment.md, 2026-11-29): decided
# once, here, and kept in <state>/mode, so a rerun (the app's Update) or a
# window opened later keeps it. `bash -s -- --server` or `--desktop` wins;
# else the mode kept from before; else this MACHINE is looked at, not this
# shell (an SSH login into a desktop PC has no DISPLAY): a desktop if it has
# a graphical session, a display manager or desktop session files; else a
# server. A server gets a systemd user service with `--server`, lingering
# after logout, then `farcall login` prints the code to type on the phone.
# As root it makes a `farcall` user and installs as that user (Claude Code
# refuses Farcall's Skip as root).

set -euo pipefail
BASE=${FARCALL_BASE:-https://github.com/eamon831/farcall-releases/releases/latest/download}
say()  { printf '[farcall] %s\n' "$*"; }
fail() { printf '[farcall] error: %s\n' "$*" >&2; exit 1; }

mode=""
for a in "$@"; do
  case $a in
    --server) mode=server ;;
    --desktop) mode=desktop ;;
    *) fail "unknown option $a (use --server or --desktop)" ;;
  esac
done
state=${XDG_DATA_HOME:-$HOME/.local/share}/farcall
# This machine runs a desktop: a graphical login session now, or the parts
# that start one (a display manager, desktop session files).
has_desktop() {
  if command -v loginctl >/dev/null; then
    for s in $(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}'); do
      case $(loginctl show-session "$s" -p Type --value 2>/dev/null) in x11|wayland) return 0 ;; esac
    done
  fi
  [ -e /etc/systemd/system/display-manager.service ] && return 0
  for d in /usr/share/xsessions /usr/share/wayland-sessions; do
    [ -d "$d" ] && [ -n "$(ls -A "$d" 2>/dev/null)" ] && return 0
  done
  return 1
}
how="as asked"
if [ -z "$mode" ] && [ -f "$state/mode" ]; then
  mode=$(cat "$state/mode")
  how="kept from the last install"
  case $mode in server|desktop) ;; *) mode="" ;; esac
fi
if [ -z "$mode" ]; then
  if has_desktop; then mode=desktop; how="this machine has a desktop"; else mode=server; how="no desktop on this machine"; fi
fi
other=desktop; [ "$mode" = desktop ] && other=server

[ "$(uname -s)" = Linux ] || fail "this installer is for Linux"
[ "$(uname -m)" = x86_64 ] || fail "Farcall for Linux is x64 only for now (this is $(uname -m))"
for t in tar sha256sum; do command -v $t >/dev/null || fail "needs $t"; done
# A fresh Ubuntu 24.04 desktop has wget and no curl (seen 2026-12-01 in a
# first-run VM): use whichever is here.
if command -v curl >/dev/null; then
  fetch() { curl -fsSL "$1" -o "$2"; }
  fetch_big() { curl -fL --progress-bar "$1" -o "$2"; }
elif command -v wget >/dev/null; then
  fetch() { wget -qO "$2" "$1"; }
  fetch_big() { wget -q --show-progress -O "$2" "$1"; }
else
  fail "needs curl or wget (sudo apt install curl)"
fi
# Built on Ubuntu 22.04 (.github/workflows/linux.yml): needs GLIBC 2.35 or
# newer. Older, it installed and then silently would not start (2026-10-12).
glibc=$(ldd --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+$' || true)
if [ -n "$glibc" ] && [ "$(printf '%s\n2.35\n' "$glibc" | sort -V | head -1)" != "2.35" ]; then
  fail "Farcall needs Ubuntu 22.04 or newer (GLIBC 2.35+); this system has GLIBC $glibc"
fi

say "installing for $mode use ($how; to change: rerun with --$other)"
if [ "$(id -u)" = 0 ]; then
  [ "$mode" = server ] || fail "run this as your own user, not root (the Farcall window is per user)"
  # Root: Claude Code will not skip its questions as root, and an agent driven
  # from a phone should not have root. A user of its own, lingering so its
  # services run without a login; then this same installer, as that user.
  command -v loginctl >/dev/null || fail "no systemd here: server mode needs systemd"
  if ! id farcall >/dev/null 2>&1; then
    useradd -m -s /bin/bash farcall || fail "could not create the user farcall"
    say "created the user farcall (no password, no sudo; if its agents need sudo: usermod -aG sudo farcall)"
  fi
  loginctl enable-linger farcall || fail "could not turn on lingering for farcall"
  uid=$(id -u farcall)
  for _ in $(seq 1 20); do [ -d "/run/user/$uid" ] && break; sleep 0.5; done
  say "installing as the user farcall"
  exec runuser -u farcall -- env HOME="$(getent passwd farcall | cut -d: -f6)" XDG_RUNTIME_DIR="/run/user/$uid" \
    FARCALL_BASE="$BASE" FARCALL_NO_LOGIN="${FARCALL_NO_LOGIN:-}" \
    bash -c '{ curl -fsSL "$FARCALL_BASE/install-linux.sh" 2>/dev/null || wget -qO- "$FARCALL_BASE/install-linux.sh"; } | bash -s -- --server'
fi
if [ "$mode" = server ]; then
  command -v systemctl >/dev/null || fail "no systemd here: server mode needs it (WSL and most containers have none)"
  systemctl --user show-environment >/dev/null 2>&1 ||
    fail "no systemd user instance for $(id -un): log in over SSH as that user (not su), or: sudo loginctl enable-linger $(id -un)"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [ -n "${FARCALL_ZIP_URL:-}" ] && [ -n "${FARCALL_ZIP_SHA256:-}" ]; then
  say "using the release the app has verified"
  version=${FARCALL_VERSION:-}; build=${FARCALL_BUILD:-}; url=$FARCALL_ZIP_URL; sha=$FARCALL_ZIP_SHA256
else
  say "checking the newest release"
  fetch "$BASE/linux.json" "$tmp/linux.json" || fail "could not read $BASE/linux.json"
  json=$(tr -d '\n' < "$tmp/linux.json")
  version=$(printf '%s' "$json" | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p')
  build=$(printf '%s' "$json" | sed -n 's/.*"build": *\([0-9]*\).*/\1/p')
  url=$(printf '%s' "$json" | sed -n 's/.*"url": *"\([^"]*\)".*/\1/p')
  sha=$(printf '%s' "$json" | sed -n 's/.*"sha256": *"\([0-9a-f]*\)".*/\1/p')
fi
[ -n "$url" ] && [ ${#sha} -eq 64 ] || fail "linux.json is not what was expected"

say "downloading Farcall $version ($build)"
fetch_big "$url" "$tmp/farcall-linux.tar.gz" || fail "download failed"
got=$(sha256sum "$tmp/farcall-linux.tar.gz" | cut -d' ' -f1)
[ "$got" = "$sha" ] || fail "the download does not match its checksum (got $got)"
say "checksum ok (SHA-256 ${sha:0:12}…)"
mkdir "$tmp/x" && tar -xzf "$tmp/farcall-linux.tar.gz" -C "$tmp/x" || fail "could not unpack"
[ -x "$tmp/x/Farcall/Farcall" ] || fail "no Farcall/Farcall in the download"

dest=${FARCALL_DEST:-$HOME/.local/opt/farcall}
units=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
# This copy's bridge services (their ExecStart is under $dest): stopped for
# the copy, started again after. Then this copy's other processes (the
# window), by path, only this account's.
running=()
if command -v systemctl >/dev/null; then
  for u in "$units"/farcall*-bridge.service; do
    [ -f "$u" ] && grep -q -- "$dest/bridge/bin/farcall" "$u" || continue
    name=$(basename "$u")
    if systemctl --user is-active --quiet "$name"; then
      say "stopping $name"
      systemctl --user stop "$name" && running+=("$name")
    fi
  done
fi
# By exact program path, as install.sh does: "$dest/" as a substring matched
# any process with the folder in its arguments, an editor or a shell included
# (review 2026-10-19). The three programs the package runs.
exes="^($dest/Farcall|$dest/bridge/bin/farcall|$dest/tailscale/tailscaled)( |$)"
if pgrep -u "$(id -u)" -f -- "$exes" >/dev/null; then
  say "quitting the running Farcall in $dest"
  pkill -u "$(id -u)" -f -- "$exes" || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -u "$(id -u)" -f -- "$exes" >/dev/null || break; sleep 0.5; done
fi
mkdir -p "$(dirname "$dest")"
rm -rf "$dest.old"
[ -d "$dest" ] && mv "$dest" "$dest.old"
mv "$tmp/x/Farcall" "$dest" || { [ -d "$dest.old" ] && mv "$dest.old" "$dest"; fail "could not install into $dest"; }
rm -rf "$dest.old"
for name in ${running[@]+"${running[@]}"}; do # empty-safe under set -u (bash < 4.4)
  systemctl --user start "$name" && say "started $name again"
done

mkdir -p "$state" && printf '%s\n' "$mode" > "$state/mode"
channel=prod
unit=$units/farcall-bridge.service
# The same unit the window writes (app linux_service.dart linuxExecStart):
# either one's reads as registered to the other.
write_unit() {
  mkdir -p "$units"
  printf '%s\n' \
    '[Unit]' \
    'Description=Farcall bridge (lib/desktop/linux_service.dart)' \
    'After=network-online.target' \
    '' \
    '[Service]' \
    "ExecStart=\"$dest/bridge/bin/farcall\" --log-file --channel $channel$1" \
    'Restart=always' \
    'RestartSec=5' \
    '' \
    '[Install]' \
    'WantedBy=default.target' > "$unit"
}
if [ "$mode" = server ]; then
  # A projects folder of its own (sessions and the folder browser are fenced
  # to it), unless one was chosen before.
  [ -f "$state/projects_root" ] || { mkdir -p "$HOME/projects" && printf %s "$HOME/projects" > "$state/projects_root"; }
  write_unit " --server"
  systemctl --user daemon-reload
  systemctl --user enable farcall-bridge.service >/dev/null 2>&1 || fail "could not enable farcall-bridge.service"
  systemctl --user restart farcall-bridge.service || fail "could not start farcall-bridge.service"
  if ! loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null | grep -q yes; then
    loginctl enable-linger "$(id -un)" 2>/dev/null ||
      say "to keep Farcall running after you log out: sudo loginctl enable-linger $(id -un)"
  fi
  say "installed $dest as a service (farcall-bridge.service)"
  for _ in $(seq 1 60); do [ -f "$state/local-key" ] && [ -f "$state/port" ] && break; sleep 0.5; done
  [ -f "$state/local-key" ] || fail "the bridge did not start: journalctl --user -u farcall-bridge.service"
  if [ -t 1 ] && [ "${FARCALL_NO_LOGIN:-}" != 1 ]; then
    "$dest/bridge/bin/farcall" login || say "not signed in yet: run $dest/bridge/bin/farcall login"
  else
    say "next: $dest/bridge/bin/farcall login, then type its code on your phone"
  fi
  exit 0
fi
# A desktop that was a server before: its unit loses --server (the window
# would rewrite it anyway when it opens).
if [ -f "$unit" ] && grep -q -- ' --server' "$unit"; then
  write_unit ""
  systemctl --user daemon-reload 2>/dev/null || true
fi

apps=${XDG_DATA_HOME:-$HOME/.local/share}/applications
mkdir -p "$apps"
# The icon, where desktops look for one (the bundle's data/farcall.png, from
# linux/CMakeLists.txt); older bundles have none and keep the generic one.
icons=${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps
if [ -f "$dest/data/farcall.png" ]; then
  mkdir -p "$icons" && cp "$dest/data/farcall.png" "$icons/com.eamon831.farcall.png"
  command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t "${icons%/256x256/apps}" 2>/dev/null || true
fi
cat > "$apps/farcall.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Farcall
Comment=Drive the AI coding agents on this computer from your phone
Exec="$dest/Farcall"
Icon=com.eamon831.farcall
StartupWMClass=com.eamon831.farcall
Terminal=false
Categories=Development;
EOF
say "installed $dest (menu: Farcall)"
# The window's system libraries. A desktop without libsecret (a minimal
# Xfce image, 2026-11-25) got "opening it" and then nothing: the window died
# on "libsecret-1.so.0: cannot open shared object file", out of sight under
# nohup. Named here with the package to install; the bridge alone (a server)
# does not need them, so the install stands.
missing=$(ldd "$dest/Farcall" 2>/dev/null | awk '/not found/ {print $1}' | sort -u | tr '\n' ' ' || true)
if [ -n "$missing" ]; then
  pkgs=""
  for lib in $missing; do
    case $lib in
      libsecret-1.so.*) pkgs="$pkgs libsecret-1-0 gnome-keyring" ;;
      libgtk-3.so.*) pkgs="$pkgs libgtk-3-0" ;;
    esac
  done
  say "the Farcall window needs libraries this system lacks: $missing"
  [ -n "$pkgs" ] && say "on Ubuntu or Debian: sudo apt install$pkgs"
  say "then open Farcall from the menu"
  exit 0
fi
if [ "${FARCALL_NO_OPEN:-}" != 1 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
  say "opening it: follow the setup in its window"
  nohup "$dest/Farcall" >/dev/null 2>&1 &
elif [ "${FARCALL_NO_OPEN:-}" != 1 ]; then
  say "no desktop session here: open Farcall from a desktop to run its setup"
fi
