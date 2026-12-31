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
# after logout, then `farcall login` prints the code to type on the phone and
# `farcall pair` the code the phone scans (device pairing: signed in is not
# enough, a phone must pair with this computer before it can use it).
# As root it makes a `farcall` user and installs as that user (Claude Code
# refuses Farcall's Skip as root); the commands it then names are run as that
# user: root running the program itself finds no token.
#
# `farcall` as a command (2026-12-04): as root, /usr/local/bin/farcall, a
# small wrapper that runs the farcall user's program (root and sudo through
# runuser; anyone else is told to use sudo); as a user, ~/.local/bin/farcall,
# a link to this copy's bridge/bin/farcall. Neither replaces a file that is
# not Farcall's own. The next steps are then named as `farcall login` and
# `farcall pair`; the long path only where the command could not be set up.

set -euo pipefail
BASE=${FARCALL_BASE:-https://github.com/eamon831/farcall-releases/releases/latest/download}
say()  { printf '[farcall] %s\n' "$*"; }
fail() {
  printf '[farcall] error: %s\n' "$*" >&2
  [ -z "${FARCALL_ZIP_URL:-}" ] || back_to_window "$*" || true
  exit 1
}
# The app's Update closes its window before this script runs, so nobody sees
# what it prints: until 2026-12-30 a download that did not match left no window
# and no word. The copy in place opens again, and the reason is shown as a
# desktop notification and kept in update.log, where install.ps1 has it too.
# The window may send that line as a crash report: no login name, no folder in
# a `fail`.
# Not twice in ten minutes: a window installs a required update by itself at
# its start, so with one that keeps failing the two would start each other
# without end (Security, 2026-12-30). Counted to this script's start, as a slow
# download alone can take that long; and no window when the failure can't be
# written down (a full disk), as the next one would not know of it.
began=$(($(date +%s) - SECONDS))
in_place=""
back_to_window() {
  local window=${FARCALL_DEST:-$HOME/.local/opt/farcall}/Farcall logs=${XDG_STATE_HOME:-$HOME/.local/state}/farcall
  local why=${1%% (got *} last="" opens="" title="Farcall was not updated" then="Open Farcall from the menu to try again."
  mkdir -p "$logs" && printf '%s [farcall] error: %s\n' "$(date +%FT%T)" "$1" >> "$logs/update.log" || true
  last=$(cat "$logs/update-failed-at" 2>/dev/null) || true
  case $last in ''|*[!0-9]*) last=0 ;; esac
  if printf '%s\n' "$(date +%s)" > "$logs/update-failed-at" && [ $((began - 10#$last)) -ge 600 ] && [ -x "$window" ]; then opens=1; fi
  [ "${FARCALL_NO_OPEN:-}" != 1 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || return 0
  [ -z "$opens" ] || then="The version you had opens again."
  if [ -n "$in_place" ]; then title="Farcall was updated, but is not ready"; then=""; fi
  if command -v notify-send >/dev/null; then
    notify-send -a Farcall "$title" "$why.${then:+ $then}" || true
  fi
  [ -z "$opens" ] || nohup "$window" >/dev/null 2>&1 &
}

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
  home=$(getent passwd farcall | cut -d: -f6)
  # How root runs Farcall's commands (login, pair) afterwards: as the farcall
  # user, whose token and local key the bridge checks. Run as root itself they
  # stop at "no farcall-token in the keychain" (tool/server_test, 2026-12-03).
  # So `farcall` on root's PATH is a wrapper that goes through runuser; it is
  # written before the install below (which never returns here) and names a
  # program that install puts in place. Ours carries the marker line; a file
  # without it is someone else's and stays, and the long form is named instead.
  bin=$home/.local/opt/farcall/bridge/bin/farcall
  wrapper=/usr/local/bin/farcall
  mark='# farcall-cli-wrapper'
  cli="runuser -u farcall -- $bin"
  if { [ -e "$wrapper" ] || [ -L "$wrapper" ]; } && { [ -L "$wrapper" ] || [ ! -f "$wrapper" ] || ! grep -qxF "$mark" "$wrapper"; }; then
    say "left $wrapper alone (it is not Farcall's): the commands below use the long form"
  else
    mkdir -p /usr/local/bin && cat > "$wrapper.new" <<EOF || fail "could not write $wrapper"
#!/bin/sh
$mark
# Written by Farcall's installer (install-linux.sh), which replaces only a
# file with the line above. Farcall on this computer runs as the user farcall
# (its token and local key are that user's): root and sudo reach it through
# runuser.
bin='$bin'
me=farcall
[ "\$(command -v farcall 2>/dev/null)" = $wrapper ] || me=$wrapper
if [ "\$(id -u)" = 0 ]; then
  [ -z "\${SUDO_USER:-}" ] || me="sudo \$me"
  FARCALL_CLI=\$me; export FARCALL_CLI
  exec runuser -u farcall -- "\$bin" "\$@"
elif [ "\$(id -un)" = farcall ]; then
  FARCALL_CLI=\$me; export FARCALL_CLI
  exec "\$bin" "\$@"
fi
echo "farcall: Farcall on this computer runs as the user farcall; use sudo: sudo \$me \$*" >&2
exit 1
EOF
    chown root:root "$wrapper.new" && chmod 755 "$wrapper.new" && mv -f "$wrapper.new" "$wrapper" || fail "could not write $wrapper"
    cli=$wrapper
    [ "$(command -v farcall 2>/dev/null)" != "$wrapper" ] || cli=farcall
  fi
  [ -z "${SUDO_USER:-}" ] || cli="sudo $cli"
  exec runuser -u farcall -- env HOME="$home" XDG_RUNTIME_DIR="/run/user/$uid" \
    FARCALL_BASE="$BASE" FARCALL_NO_LOGIN="${FARCALL_NO_LOGIN:-}" FARCALL_CLI="$cli" \
    bash -c '{ curl -fsSL "$FARCALL_BASE/install-linux.sh" 2>/dev/null || wget -qO- "$FARCALL_BASE/install-linux.sh"; } | bash -s -- --server'
fi
if [ "$mode" = server ]; then
  command -v systemctl >/dev/null || fail "no systemd here: server mode needs it (WSL and most containers have none)"
  systemctl --user show-environment >/dev/null 2>&1 || {
    say "no systemd user instance for $(id -un): log in over SSH as that user (not su), or: sudo loginctl enable-linger $(id -un)"
    fail "no systemd user instance for this user"
  }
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
mv "$tmp/x/Farcall" "$dest" || { [ -d "$dest.old" ] && mv "$dest.old" "$dest"; say "the folder is $dest"; fail "could not put the new copy in place"; }
in_place=1
rm -rf "$dest.old"
for name in ${running[@]+"${running[@]}"}; do # empty-safe under set -u (bash < 4.4)
  systemctl --user start "$name" && say "started $name again"
done

# `farcall` as a command for this account: ~/.local/bin/farcall, a link to
# this copy's program. Root's install made /usr/local/bin/farcall instead and
# says how to call it (FARCALL_CLI). A file there that is not this link is
# someone else's: it stays, and the long path is named.
cli=$dest/bridge/bin/farcall
if [ -n "${FARCALL_CLI:-}" ]; then
  cli=$FARCALL_CLI
else
  link=$HOME/.local/bin/farcall
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$dest/bridge/bin/farcall" ]; then
    :
  elif [ -e "$link" ] || [ -L "$link" ]; then
    say "left $link alone (it is not this Farcall's): the command is $cli"
    link=""
  else
    mkdir -p "$HOME/.local/bin" && ln -s "$dest/bridge/bin/farcall" "$link" || link=""
  fi
  if [ -n "$link" ]; then
    if [ "$(command -v farcall 2>/dev/null)" = "$link" ]; then
      cli=farcall
    else
      cli=$link
      say "the farcall command is $link; to type just farcall, add this line to ~/.profile and log in again: export PATH=\"\$HOME/.local/bin:\$PATH\""
    fi
  fi
fi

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
  # Installed again, both files are there from before: wait until this start
  # listens, or the command run next meets "bridge not reachable" (a pair
  # right after a second install, tool/server_test 2026-12-04).
  port=$(cat "$state/port" 2>/dev/null || true)
  if [ -n "$port" ]; then
    for _ in $(seq 1 60); do (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null && break; sleep 0.5; done
  fi
  # $cli: the command as the person at this terminal runs it (set above);
  # `farcall login` names the pairing step with it once signed in.
  if [ -t 1 ] && [ "${FARCALL_NO_LOGIN:-}" != 1 ]; then
    FARCALL_CLI="$cli" "$dest/bridge/bin/farcall" login ||
      say "not signed in yet: run $cli login, and after it $cli pair (the phone scans its code)"
  else
    say "next: $cli login, then type its code on your phone"
    say "then: $cli pair, then scan its code with your phone (a phone must pair with this computer before it can use it)"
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
