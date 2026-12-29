#!/usr/bin/env bash
# The clients of the desktop session: desktop.sh LOGDIR SOCKET COMPOSITOR_PID KEYBOARD_LAYOUT. The launcher stops this supervisor
# before shutting down Darling, and then removes the Mach relay and the render server that are installed here. Dock, Finder, and
# Calculator, which RunningBoard starts, are on Apple's own SkyLight.
# The render server runs in every session, but the apps draw their windows themselves (apps.sh), so it has nothing to draw. With
# SUGARPLUM_RUNTIME_RENDER_SERVER=1 it draws those of the apps that RunningBoard starts, and never those of Dock and Finder.
# shellcheck disable=SC2154 # selection comes from apps.sh
set -Eeuo pipefail
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
export DPREFIX=$SUGARPLUM_RUNTIME_PREFIX
logs=$1 sock=$2 ws=$3 keyboard_layout=$4
images=$SUGARPLUM_RUNTIME_PAYLOAD/images
[[ ! -L $DPREFIX ]]
trap 'kill -TERM "$ws" 2>/dev/null || true' ERR
trap 'exit 0' TERM HUP INT
for ((i=0; i<150; i++)); do
    [[ -S $sock ]] && break
    sleep .2
done
test -S "$sock"
test -s "$DPREFIX/System/Library/LaunchDaemons/com.apple.runningboard.plist"
dsmos_key=$(< "$SUGARPLUM_RUNTIME_KEY")
test "${#dsmos_key}" = 64
# shellcheck source=runtime/relay.sh
source "${BASH_SOURCE[0]%/*}/relay.sh"
# shellcheck source=runtime/render-server.sh
source "${BASH_SOURCE[0]%/*}/render-server.sh"
# shellcheck source=runtime/dock-setup.sh
source "${BASH_SOURCE[0]%/*}/dock-setup.sh"
# It counted for what RunningBoard starts, which is written now. Dock and Finder keep the readback library.
render_server_needed=${SUGARPLUM_RUNTIME_RENDER_SERVER:-}
unset SUGARPLUM_RUNTIME_RENDER_SERVER
# The apps' layout, the relay and the render server. launchd loads the two jobs as Darling boots, and they connect to the compositor
# then.
apple_skylight_keyboard_layout "$keyboard_layout"
relay_install "$DPREFIX" "$sock" "$logs/mach-relay.log"
render_server_install "$DPREFIX" "$sock" "$logs/render-server.log"
timeout -k 3 25 darling shell uname -a </dev/null
version=/System/Library/CoreServices/SystemVersion.plist
timeout -k 2 10 darling shell /bin/cp -f "/Volumes/SystemRoot$SUGARPLUM_RUNTIME_PAYLOAD/overlays$version" "$version" </dev/null
timeout -k 2 10 darling shell sw_vers </dev/null | tee "$logs/version.log"
grep -Eq '^BuildVersion:[[:space:]]+20G1443$' "$logs/version.log"
# `false` and not `exit`, for the ERR trap to end the session.
relay_wait "$logs/mach-relay.log" || { echo 'the Mach relay did not start (see relay-launchd.log): ending the session' >&2; false; }
# Nothing needs the render server unless it is to draw apps, so without it the session goes on, for now (#255).
if ! render_server_wait "$logs/render-server.log"; then
    echo 'the render server did not start (see render-server-launchd.log)' >&2
    [[ $render_server_needed != 1 ]] || { echo 'the apps from the Dock need it: ending the session' >&2; false; }
fi

finder_images="$selection:$(paste -sd: "$images/finder-images.txt")"
start_desktop_client Dock "$finder_images:$(paste -sd: "$images/dock-images.txt"):$apple_skylight" \
    :/usr/local/libexec/libapple-icons-cache.dylib:/usr/local/libexec/libapple-dock-prefs-shim.dylib
start_desktop_client Finder "$finder_images:$apple_skylight" '' -QuitMenuItem YES
wait
