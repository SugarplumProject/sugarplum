#!/usr/bin/env bash
# The clients of the desktop session: desktop.sh LOGDIR SOCKET COMPOSITOR_PID KEYBOARD_LAYOUT. The launcher stops this supervisor
# before shutting down Darling, and then removes the Mach relay and the render server that are installed here. Dock, Finder,
# ControlCenter, SystemUIServer, and Calculator, which RunningBoard starts, are on Apple's own SkyLight.
# The render server draws the windows of all of them. A relay or a render server that does not start ends the session.
# ControlCenter and SystemUIServer make up the right side of the menu bar. If one of them ends, it is started again, and nothing about
# them ends the session. Dock and Finder are not started again.
# shellcheck disable=SC2154 # selection comes from apps.sh
set -Eeuo pipefail
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
export DPREFIX=$SUGARPLUM_RUNTIME_PREFIX
logs=$1 sock=$2 ws=$3 keyboard_layout=$4
images=$SUGARPLUM_RUNTIME_PAYLOAD/images
[[ ! -L $DPREFIX ]]
trap 'kill -TERM "$ws" 2>/dev/null || true' ERR
# An app that was only just started must not go on after this, or `darling` could boot Darling again after the launcher has shut it down.
# shellcheck disable=SC2329 # run by the trap
stop() {
    local pids
    # The ones that start an app again have to be gone first. They are in the list of jobs as soon as they are there, and no longer once they
    # have ended. More than once, because a signal can get lost right after the fork.
    while pids=$(jobs -lr | awk '/ keep_running / { print $2 }'); [[ -n $pids ]]; do
        # shellcheck disable=SC2086 # pids
        kill -TERM $pids 2>/dev/null || true
        sleep .1
    done
    # shellcheck disable=SC2046 # pids
    kill -TERM $(jobs -pr) 2>/dev/null || true
    exit 0
}
trap stop TERM HUP INT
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
render_server_wait "$logs/render-server.log" || { echo 'the render server did not start (see render-server-launchd.log): ending the session' >&2; false; }

finder_images="$selection:$(paste -sd: "$images/finder-images.txt")"
start_desktop_client Dock "$finder_images:$(paste -sd: "$images/dock-images.txt"):$apple_skylight" \
    :/usr/local/libexec/libapple-icons-cache.dylib:/usr/local/libexec/libapple-dock-prefs-shim.dylib
start_desktop_client Finder "$finder_images:$apple_skylight" '' -QuitMenuItem YES

# An app that ends is started again after restart_pause seconds, but not more than restart_limit times in a row. One that ran for long_run
# seconds starts that count anew.
restart_pause=2 restart_limit=3 long_run=60
# Runs in the background, once for each app, until the session ends or it gives up. The newest start of the app has its logs in
# $logs/NAME, and those before it in $logs/NAME-1, $logs/NAME-2 and so on.
keep_running() { # NAME LISTS [ARGUMENT...]: LISTS are the lists of images that it needs beside Finder's, with a space between them
    local name=$1 lists=$2 starts=0 restarts=0 began ran status list app_images=$finder_images
    shift 2
    # Nothing that goes wrong here may end the session.
    trap - ERR
    set +e
    # The job is the app or the pause.
    # shellcheck disable=SC2046 # pids
    trap 'kill -TERM $(jobs -pr) 2>/dev/null; exit 0' TERM
    for list in $lists; do app_images+=:$(paste -sd: "$images/$list-images.txt"); done
    while :; do
        if ((starts)); then mv "$logs/$name" "$logs/$name-$starts"; fi
        starts=$((starts + 1)) began=$SECONDS
        start_desktop_client "$name" "$app_images:$apple_skylight" '' "$@" && wait "$!"
        status=$? ran=$((SECONDS - began))
        # At a logout the compositor goes first. The apps lose their connection and can end before the launcher has told this script, and
        # another start would boot Darling again. So give the compositor time to end, and look for it only then. It is a zombie until the
        # launcher has its status.
        sleep "$restart_pause" &
        wait "$!"
        [[ $(ps -o stat= -p "$ws") == [!Z]* ]] || return 0
        if ((ran >= long_run)); then restarts=0; fi
        if ((restarts == restart_limit)); then
            echo "$name ended with status $status after $restarts restarts in a row: giving up" >&2
            return 0
        fi
        restarts=$((restarts + 1))
        echo "$name ended with status $status: starting it again ($restarts of $restart_limit)" >&2
    done
}

extras=()
read_menu_extras() { # FILE
    local name paths=
    while read -r name || [[ -n $name ]]; do
        if [[ $name =~ ^[A-Za-z]+$ ]]; then
            paths+="${paths:+,}\"/System/Library/CoreServices/Menu Extras/$name.menu\""
        else
            echo "no menu extra has the name '$name', which is in $1" >&2
        fi
    done < "$1"
    if [[ -n $paths ]]; then extras=(-menuExtras "($paths)"); fi
}
extras_file=$SUGARPLUM_RUNTIME_STATE/session/menu-extras
if [[ -e $extras_file ]]; then read_menu_extras "$extras_file" || true; fi
keep_running ControlCenter 'dock systemuiserver controlcenter' &
keep_running SystemUIServer 'dock systemuiserver' "${extras[@]}" &
wait
