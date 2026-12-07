#!/bin/sh
# Run from the source checkout after make. This is a manual test helper.
set -eu

die() { printf '%s\n' "$*" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || die "Run as your desktop user, not root"
[ -n "${DISPLAY:-}" ] || die "Run from an existing X11 desktop"
[ -f bin/pxde-session ] && [ -d blib/lib ] || die "Run from the built PXDE::Session source folder"

number=${1:-100}
screen=${2:-1280x800}
case "$number" in ''|*[!0-9]*) die "Display number must be numeric";; esac
case "$screen" in ''|*[!0-9x]*) die "Use a screen size such as 1280x800";; esac
[ "$#" -le 2 ] || die "Usage: sh tools/nested-session.sh [display-number] [WIDTHxHEIGHT]"
case "$DISPLAY" in ":$number"|":$number."*|"unix:$number"|"unix:$number."*) die "Choose a display other than your host display";; esac
[ ! -e "/tmp/.X$number-lock" ] && [ ! -e "/tmp/.X11-unix/X$number" ] ||
    die "Display :$number is already in use; choose another number"

for program in Xephyr xauth xdpyinfo dbus-run-session mcookie timeout perl xfwm4 pxde-service pxde-panel xterm; do
    command -v "$program" >/dev/null 2>&1 || die "Missing program: $program"
done

# Keep the host DISPLAY, HOME and XAUTHORITY for Xephyr itself.
# Only clients inside the nested display get the isolated environment.
base=$(mktemp -d /tmp/pxde-nested.XXXXXXXX)
xephyr=
cleanup() {
    if [ -n "$xephyr" ]; then
        kill "$xephyr" 2>/dev/null || :
        wait "$xephyr" 2>/dev/null || :
    fi
    rm -rf -- "$base"
}
trap cleanup 0
trap 'exit 130' INT
trap 'exit 143' TERM HUP
umask 077
mkdir "$base/home" "$base/config" "$base/cache" "$base/data" "$base/runtime" \
    "$base/system" "$base/config/autostart"
touch "$base/authority"
xauth -f "$base/authority" add ":$number" MIT-MAGIC-COOKIE-1 "$(mcookie)"
Xephyr ":$number" -screen "$screen" -nolisten tcp -noreset \
    -auth "$base/authority" >"$base/xephyr.log" 2>&1 &
xephyr=$!
ready=0
# Bounded readiness check for this test helper only.
attempt=0
while [ "$attempt" -lt 100 ]; do
    attempt=$((attempt + 1))
    kill -0 "$xephyr" 2>/dev/null || { cat "$base/xephyr.log" >&2; die "Xephyr stopped"; }
    if DISPLAY=":$number" XAUTHORITY="$base/authority" timeout 1 xdpyinfo >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 0.1
done
[ "$ready" -eq 1 ] || { cat "$base/xephyr.log" >&2; die "Xephyr did not become ready"; }

cat >"$base/session.json" <<'JSON'
{
  "window_manager": ["xfwm4", "--compositor=off"],
  "service_command": ["pxde-service", "--icon-theme", "Tango"],
  "autostart": 1
}
JSON
cat >"$base/config/autostart/test-terminal.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=PXDE test terminal
Exec=xterm -title "PXDE test terminal"
OnlyShowIn=PXDE;
DESKTOP

printf '\nNested PXDE display: :%s\nPrivate runtime: %s/runtime\n' "$number" "$base"
printf 'To log out from another terminal in this source folder:\n'
printf '  XDG_RUNTIME_DIR=%s/runtime perl -Mblib bin/pxde-session --logout\n\n' "$base"

# Use the current Perlbrew PATH, but do not inherit the host desktop bus,
# authentication cookie, config folders, Wayland display or session manager.
# This is isolation for development, not a security sandbox.
env -u DBUS_SESSION_BUS_ADDRESS -u DBUS_SESSION_BUS_PID -u DBUS_STARTER_ADDRESS \
    -u DBUS_STARTER_BUS_TYPE -u SESSION_MANAGER -u WAYLAND_DISPLAY \
    -u XDG_ACTIVATION_TOKEN -u DESKTOP_STARTUP_ID \
    HOME="$base/home" XDG_CONFIG_HOME="$base/config" XDG_CONFIG_DIRS="$base/system" \
    XDG_CACHE_HOME="$base/cache" XDG_DATA_HOME="$base/data" XDG_RUNTIME_DIR="$base/runtime" \
    DISPLAY=":$number" XAUTHORITY="$base/authority" SDL_VIDEODRIVER=x11 LIBGL_ALWAYS_SOFTWARE=1 \
    dbus-run-session -- perl -Mblib bin/pxde-session --session --config "$base/session.json"
