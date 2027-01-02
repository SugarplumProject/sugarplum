#!/usr/bin/env bash
# Dock on the DRM backend: sugarplum-vm-dock.sh [MODE]. Modelled on sugarplum-vm-finder.sh. The modes:
#  - `lifecycle` and `icons` start and quit Calculator and TextEdit beside it (sugarplum-vm-lifecycle.sh). `icons` also checks the
#    LaunchServices database and the icon services.
#  - `dock-launch` starts Calculator with a click on its Dock tile, and Finder (sugarplum-vm-dock-launch.sh).
#  - `dock`, the default, only starts Dock and waits 45 s for its end (124 = it was still running, as it should be). It is no mode of
#    just vm-test: sugarplum-vm-finder-images.sh uses it to find missing images.
# `icons` and `dock-launch` each have a prefix of their own, prefix-MODE, whose databases tell of that mode alone. The others are in
# prefix-dock.
#
# Dock and every app a mode starts are on Apple's own SkyLight, through the Mach relay, and Apple's render server draws their
# windows. As in sugarplum-vm-finder.sh, a run in which Dock was started ends with the report and the APPLE_SKYLIGHT_* lines. It fails
# unless each app that was started loaded Apple's SkyLight, or if the compositor ended before the end of the run (COMPOSITOR_DIED); a
# degraded result does not change the exit status.
set -euo pipefail
umask 077
work=$HOME/sugarplum-work
stage=$work/stage
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
mode=${1:-dock}
prefix_name=dock
database=0 # 1 in the modes that check what the LaunchServices database did
dock_timeout=540
case $mode in
    dock) dock_timeout=45 ;;
    lifecycle) ;;
    icons)
        prefix_name=$mode
        database=1 ;;
    dock-launch)
        prefix_name=$mode
        database=1
        dock_timeout=300 ;;
    *) echo "no such mode: $mode (dock, lifecycle, icons or dock-launch)" >&2; exit 2 ;;
esac
XDG_RUNTIME_DIR=/run/user/$(id -u)
export XDG_RUNTIME_DIR WAYLAND_DISPLAY=wayland-0 WINIT_UNIX_BACKEND=wayland QT_QPA_PLATFORM=wayland
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
unset DISPLAY
if [[ $mode != dock ]]; then test -x "$stage/apple-lsd/apple-lsd-list"; fi
# shellcheck source=runtime/apps.sh
source "$payload/runtime/apps.sh"
# shellcheck source=harness/tests/sugarplum-vm-binaries.sh
source "$stage/sugarplum-vm-binaries.sh"
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$stage/sugarplum-vm-relay.sh"
# shellcheck source=harness/tests/sugarplum-vm-apple-skylight.sh
source "$stage/sugarplum-vm-apple-skylight.sh"
# shellcheck source=harness/tests/sugarplum-vm-log-since.sh
source "$stage/sugarplum-vm-log-since.sh"
exe=/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock
dsmos_key=$(< "$SUGARPLUM_RUNTIME_KEY")
logs=$(mktemp -d "$work/logs/dock-$(date +%Y%m%d-%H%M%S).XXXXXX")
echo "LOGS=$logs"
exec > >(tee "$logs/harness.log") 2>&1
sock=$logs/ws.sock
export SUDO_ASKPASS=$stage/vm-askpass.sh
# shellcheck source=harness/sugarplum-vm-backend.sh
source "$stage/sugarplum-vm-backend.sh"
echo "SUGARPLUM_HARNESS_BACKEND=$(aqua_backend)"
if [[ $(aqua_backend) != drm ]]; then
    echo 'The Dock diagnostic runs on the drm backend only (set SUGARPLUM_HARNESS_BACKEND=drm)' >&2
    exit 2
fi
if [[ $mode == icons ]]; then
    # What the check of this mode reads are debug-level messages of both icon services (sugarplum-vm-check-icons.sh). In the other
    # modes they stay quiet unless SUGARPLUM_HARNESS_OS_LOG_DEBUG asks for them. The other daemons stay quiet here too: lsd alone would
    # write tens of thousands of lines.
    # shellcheck disable=SC2034 # read by runtime/daemons.sh
    icon_services_debug=1
fi
harness_prefix "$prefix_name"
# Dock has to make its database of desktop pictures again, for check_picture_database.
if [[ $mode == dock-launch ]]; then rm -f "$DPREFIX/Users/$(id -un)/Library/Application Support/Dock/desktoppicture.db"*; fi
app_pids=()
# For the verdict (sugarplum-vm-apple-skylight.sh).
apps=(dock) # each mode adds the ones it starts
windows_up=0 # 1 once every app of the mode has a drawn window
app_end='Dock was not started'
# The routines the apps ask for that the server is known to leave unhandled, as in sugarplum-vm-finder.sh.
apple_skylight_expected_unhandled=(HWCaptureWindowListToIOSurface)
keyboard_layout=${SUGARPLUM_HARNESS_KEYBOARD_LAYOUT:-us}
stock=$SUGARPLUM_RUNTIME_DARLING_ROOT/usr/lib/dyld
prior=$(stat -c %y "$stock")
if ((database)); then
    system_log=$DPREFIX/var/log/system.log
    system_mark=$(log_mark "$system_log")
    trace=$DPREFIX/var/log/libtrace_messages.log
    trace_mark=$(log_mark "$trace")
fi
if [[ $mode == icons ]]; then
    # In a new prefix the icon store has no index, and Dock's lookups miss (sugarplum-vm-check-icons.sh).
    icon_store=cold
    if [[ -s $DPREFIX/var/db/aqua-icon-cache/com.apple.iconservices/store.index ]]; then icon_store=warm; fi
    echo "$icon_store" > "$logs/icon-store.txt"
fi
# shellcheck disable=SC2329 # Invoked by the EXIT trap.
cleanup() {
    rc=$?
    set +e
    aqua_compositor_ran "${ws:-}" "$logs/windowserver.log" || { [[ $rc != 0 ]] || rc=1; }
    how_it_ended() { # APP HOST_PID: adds to $app_end
        if kill -0 "$2" 2>/dev/null; then
            app_end+="$1 was running at the end of the run. "
        else
            wait "$2"
            app_end+="$1 exited rc=$?. "
        fi
    }
    if [[ -n ${app:-} ]]; then
        app_end=
        how_it_ended Dock "$app"
        if [[ -n ${finder_host_pid:-} ]]; then how_it_ended Finder "$finder_host_pid"; fi
        snapshot_processes "$logs/failed-processes.txt"
    fi
    timeout -k 2 10 darling shutdown </dev/null >> "$logs/setup.log" 2>&1
    cp -f "$DPREFIX$relay_errlog" "$logs/relay-launchd.log" 2>/dev/null
    relay_remove "$DPREFIX"
    cp -f "$DPREFIX$render_server_errlog" "$logs/render-server-launchd.log" 2>/dev/null
    render_server_remove "$DPREFIX"
    for child in "${app_pids[@]}"; do
        kill "$child" 2>/dev/null
        wait "$child"
    done
    aqua_backend_restore || { [[ $rc != 0 ]] || rc=1; }
    if [[ -n ${ws:-} ]]; then
        kill -KILL "$ws" 2>/dev/null
        wait "$ws"
    fi
    cp "$DPREFIX$daemons_errlog" "$logs/launchservicesd.log" 2>/dev/null
    if ((database)); then
        grep -aF '[icons]' "$logs/app.log" > "$logs/icons-client.log"
        log_since "$system_log" "$system_mark" | grep -ai iconservices > "$logs/icons-system.log"
        for file in "$DPREFIX"/var/log/iconservices*.stderr; do
            if [[ -f $file ]]; then cp "$file" "$logs/"; fi
        done
        log_since "$trace" "$trace_mark" | grep -ai iconservices > "$logs/icons.log"
        cp "$DPREFIX/var/log/apple-db.stderr" "$logs/apple-db.stderr" || rc=1
        # launchd makes each when an app first needs the daemon.
        for file in "$DPREFIX/var/log"/apple-{filecoordination,appleeventsd,fontd,fontworker}.stderr; do
            if [[ -f $file ]]; then cp "$file" "$logs/" || rc=1; fi
        done
        log_since "$trace" "$trace_mark" | grep -aE '\[(lsd|Dock|apple-db-query) \(' > "$logs/db-trace.log" || rc=1
        if [[ $mode == dock-launch ]]; then
            log_since "$trace" "$trace_mark" | grep -aiE 'RunningBoard|RBSLaunch|LSOpen|executeLaunch' > "$logs/launch-trace.log" || true
            if [[ -f $DPREFIX/var/log/apple-runningboardd.stderr ]]; then
                cp "$DPREFIX/var/log/apple-runningboardd.stderr" "$logs/runningboardd.stderr" || rc=1
            fi
        fi
        if [[ $rc == 0 ]]; then
            bash "$stage/sugarplum-vm-check-db.sh" "$logs" || rc=1
            if [[ $mode == icons ]]; then
                python3 "$stage/sugarplum-vm-dock-events.py" "$logs" > "$logs/dock-events.log" || rc=1
                bash "$stage/sugarplum-vm-check-icons.sh" "$logs" || rc=1
            fi
        fi
    fi
    rm -f "$sock"
    if [[ -f $logs/app.log ]]; then apple_skylight_report; fi
    after=$(stat -c %y "$stock")
    echo "Stock dyld mtime before=$prior after=$after"
    [[ $prior == "$after" ]] || rc=1
    # Dock's output, and that of each app the mode started, which is in a directory of its own.
    for app_log in "$logs/app.log" "$logs"/*/app.log; do
        [[ -f $app_log ]] || continue
        name=dock
        if [[ $app_log != "$logs/app.log" ]]; then name=$(basename "${app_log%/app.log}"); fi
        apple_skylight_image_line "$name" "$app_log" || { [[ $rc != 0 ]] || rc=1; }
    done
    if [[ -f $logs/app.log ]]; then apple_skylight_verdict "$logs/windowserver.log"; fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
sample_host() {
    local sample state
    local states=(nominal fair serious critical)
    if [[ ${SUGARPLUM_HARNESS_THERMAL_STREAM:-0} == 1 ]]; then
        while IFS= read -r -t 0.01 -u 3 sample; do
            case $sample in
                [0-3]) state=${states[sample]} ;;
                *) state=unknown ;;
            esac
            echo "elapsed_s=$SECONDS host_thermal=$state"
        done
    fi
}
sample_host
if [[ $mode == dock-launch ]]; then
    dock_magnify=${SUGARPLUM_HARNESS_DOCK_SWEEP:-}
    # shellcheck source=runtime/dock-setup.sh
    source "$payload/runtime/dock-setup.sh"
fi
apple_skylight_forget_windows com.apple.calculator com.apple.finder com.apple.TextEdit
apple_skylight_keyboard_layout "$keyboard_layout"
relay_install "$DPREFIX" "$sock" "$logs/mach-relay.log"
render_server_install "$DPREFIX" "$sock" "$logs/render-server.log"
render_program=$(render_server_program "$DPREFIX")
aqua_backend_enter "$logs/compositor.pid"
SUGARPLUM_WINDOWSERVER_LOG_FILE="$logs/windowserver.log" \
    SUGARPLUM_LOG=info,sugarplum_windowserver=debug,sugarplum_windowserver_base=debug \
    aqua_backend_exec "$SUGARPLUM_HARNESS_WINDOWSERVER_BIN" --socket "$sock" --width 1280 --height 800 --render-server "$render_program" > "$logs/wayland.log" 2>&1 &
ws=$!
echo "$ws" > "$logs/compositor.pid"
for ((i=0; i<75; i++)); do
    grep -q "$(aqua_backend_started_pattern)" "$logs/wayland.log" && break
    sleep .2
done
test -S "$sock"
grep -q "$(aqua_backend_started_pattern)" "$logs/wayland.log"
# The relay and the render server connect to the compositor as launchd loads their jobs, so Darling boots after the compositor.
timeout -k 3 25 darling shell uname -a </dev/null >> "$logs/setup.log" 2>&1
# Darling resets the system version on boot. Restore the same identity as the controls.
version=/System/Library/CoreServices/SystemVersion.plist
timeout -k 2 10 darling shell /bin/cp -f "/Volumes/SystemRoot$payload/overlays$version" "$version" </dev/null >> "$logs/setup.log" 2>&1
timeout -k 2 10 darling shell sw_vers </dev/null >> "$logs/setup.log" 2>&1
grep -Eq '^ProductVersion:[[:space:]]+11\.7\.11$' "$logs/setup.log"
grep -Eq '^BuildVersion:[[:space:]]+20G1443$' "$logs/setup.log"
relay_wait "$logs/mach-relay.log" || { echo 'the relay did not start (see relay-launchd.log)' >&2; exit 1; }
render_server_wait "$logs/render-server.log" || { echo 'the render server did not start (see render-server-launchd.log)' >&2; exit 1; }
aqua_check_binaries "$ws" "$DPREFIX"
images=$selection
cp "$payload/images/finder-images.txt" "$logs/"
images+=:$(paste -sd: "$logs/finder-images.txt")
cp "$payload/images/dock-images.txt" "$logs/"
images+=:$(paste -sd: "$logs/dock-images.txt"):$apple_skylight
icon_library=
prefs_library=
if ((database)); then icon_library=:/usr/local/libexec/libapple-icons-cache.dylib; fi
if [[ $mode == dock-launch ]]; then
    prefs_library=:/usr/local/libexec/libapple-dock-prefs-shim.dylib
fi
trace_setup "$logs/trace"
# The database check counts Dock's debug-level "Loaded LS database" message, so a database run turns debug os_log on
# for the Dock process alone, whatever SUGARPLUM_HARNESS_OS_LOG_DEBUG says (launchservicesd, lsd and
# the other apps stay quiet).
dock_os_log_env=("${os_log_env[@]}")
if ((database)); then dock_os_log_env=(OS_ACTIVITY_MODE=debug); fi
timeout -k 3 "$dock_timeout" darling shell /usr/bin/env STUB_VERBOSE=1 \
    DYLD_PRINT_LIBRARIES=1 "${dock_os_log_env[@]}" DYLD_SHARED_REGION=private \
    "DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
    "DARLING_DYLD_CACHE_PROBE_IMAGE=$images" OBJC_DISABLE_PREOPTIMIZATION=YES \
    "DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/lib/libaqua-app-metadata-test.dylib$db_inserts$icon_library$prefs_library$trace_inserts$app_inserts" \
    ${trace_env[@]+"${trace_env[@]}"} \
    "DARLING_DSMOS_KEY=$dsmos_key" \
    "$exe" -NSUseRemoteSavePanel NO -ApplePersistenceIgnoreState YES </dev/null > "$logs/app.log" 2>&1 &
app=$!
if [[ $mode != dock ]]; then app_pids=("$app"); fi
if [[ $mode == dock-launch ]]; then
    # shellcheck source=harness/sugarplum-vm-dock-launch.sh
    source "$stage/sugarplum-vm-dock-launch.sh"
    run_dock_launch
    exit 0
fi
if [[ $mode == lifecycle || $mode == icons ]]; then
    # shellcheck source=harness/sugarplum-vm-lifecycle.sh
    source "$stage/sugarplum-vm-lifecycle.sh"
    run_lifecycle "$mode"
    if ((database)); then
        # Query from a new client with neither app running in the process list.
        timeout -k 2 15 darling shell /usr/bin/env DYLD_SHARED_REGION=private \
            "DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
            "DARLING_DYLD_CACHE_PROBE_IMAGE=$images" OBJC_DISABLE_PREOPTIMIZATION=YES \
            "DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib$db_inserts" \
            "/Volumes/SystemRoot$stage/apple-lsd/apple-db-query" </dev/null \
            > "$logs/db-query.log" 2> "$logs/db-query.stderr"
        cat "$logs/db-query.log"
        session_alive
    fi
    exit 0
fi
while kill -0 "$app" 2>/dev/null; do
    sample_host
    if ((!windows_up)) && grep -q 'window flushed' "$logs/wayland.log"; then
        windows_up=1
        aqua_snap "$sock" dock 8 || true
        apple_skylight_window_list "$sock" dock || true
    fi
    sleep .5
done
rc=0
wait "$app" || rc=$?
echo "Dock status=$rc"
tail -15 "$logs/app.log" | cut -c1-240
exit "$rc"
