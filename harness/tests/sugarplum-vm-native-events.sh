#!/usr/bin/env bash
# TextEdit and Calculator on Apple's own SkyLight against our compositor, in prefix-apple-skylight. That has the finder
# layer, because the save and open panels are FinderKit's, which needs its files. The Mach relay job (sugarplum-vm-relay.sh)
# carries the apps' messages, the readback library presents their pixels, and SkyLight, WatchdogClient and login are in their
# image lists. Run it through sugarplum-vm-apple-lsd.sh (just vm-test MODE), which prepares the prefix and its launchservicesd.
#
# SUGARPLUM_HARNESS_MODE:
#   paired (default)  both apps: typing, a held Shift and Caps Lock across the apps, resize, close, and back to Calculator.
#     Once both are ready it prints `SIDES calculator=mach textedit=mach`, or fails the run. It prints
#     `PASS|FAIL front LABEL expected=calculator|textedit pid=... wid=...` for the front window at level 0 after each switch
#     (lists aw-<label>.json). Before the Caps Lock step, with Calculator raised from behind TextEdit, it types 4 + 5 = there
#     (calculator-typed.png) and opens its View menu and dismisses it with a click in TextEdit, with an APPLE_SKYLIGHT_MENU and
#     a `PASS|FAIL menu LABEL` line each. A FAIL does not stop the sequence, but the run then exits nonzero.
#   calculator  Calculator alone. It clicks 2, +, 3 and = and takes apple-skylight-result.png (5), then types Escape, 4, Shift+=
#     (plus), 5 and = and takes apple-skylight-typed.png (9). Then it clicks View in the menu bar and the menu's Scientific item
#     (labels menu-open and menu-chosen), then View again and Basic (menu-reopened and menu-basic), which opens the menu a
#     second time in the window it already has and brings Calculator back to 232x321. After each click it takes
#     apple-skylight-<label>.png with the window list and prints
#     `APPLE_SKYLIGHT_MENU label=<label> onscreen=yes|no|unknown wid=... size=...`: whether a window of Calculator's at level
#     101, a menu, is on screen, which must be yes, no, yes, no. A click, key or menu that fails shows in the result line and
#     the screenshots but does not change the exit status; a Calculator that does not start or is gone at the end does.
#     SUGARPLUM_HARNESS_CALCULATOR_CLICKS=0 skips all of it, and the menus are then not required.
#     SUGARPLUM_HARNESS_COMPOSITOR_EXIT=1 (opt-in) then stops the compositor once the window is drawn, waits 3 s and prints
#     `APPLE_SKYLIGHT_APP_SURVIVES_COMPOSITOR_EXIT=yes|no` from whether the app is still running: what a write to the gone
#     compositor's socket does under Darling (SO_NOSIGPIPE), seen from outside. (`skipped` if the window never got drawn.)
#   layout-de  TextEdit alone with the de layout: types the keys q w e r t y space z shift+2 space. It fails unless TextEdit has
#     the German layout (the APPLE_SKYLIGHT_LAYOUT line) and shows the text qwertz y" (`PASS|FAIL text layout-de`), by the
#     pixels of layout-de-typed.png, which is the compositor's own screenshot on either backend. A wrong text does not stop the
#     run, but it then exits nonzero, also with SUGARPLUM_HARNESS_PIXEL_REPORT=1.
#   textedit-windows  TextEdit alone, checked through the compositor's window list: Shift+Cmd+T (Make Plain Text) on the bold
#     document shows its confirmation alert on it, and Escape closes that (#105). Cmd+T shows the Fonts panel (level 3) and a
#     second Cmd+T hides it (#99). Then Cmd+W on the edited document shows the save panel on it. The iCloud alert that
#     may come over it, because Apple's bird does not run, is dismissed with Escape (a KNOWN line); any other window is a FAIL.
#     Delete closes the panel and the document; Cmd+O shows the open panel, and Escape closes it (#104). Then Cmd+S saves a new
#     document through the save panel as $HOME/zsugarplumtest<time>.rtf, and after Cmd+W it is opened through the open panel.
#     Text added there must reach the same file with another Cmd+S. Cmd+W then shows Apple's notice that the volume does not
#     support permanent version storage, and a click on OK closes it and the document. The run stops if that file is there
#     before it saves, and cleanup() moves the one it saved to $logs.
#     This mode alone also runs Big Sur's lsd: the open panel needs its database. Cmd+M is skipped (see the SKIP line). It
#     prints PASS or FAIL per step and fails on the first FAIL. On winit it stops KDE from taking the shortcuts meanwhile.
#   scroll  both apps: types 60 numbered lines in TextEdit and scrolls them. A wheel turned down moves towards the start of the
#     document and one turned up towards its end, and so do two fingers on a touchpad. Then Calculator is in front, beside the
#     numbers and not over them, and a wheel over TextEdit still scrolls it and leaves Calculator in front. Each scroll prints
#     `PASS|FAIL scroll LABEL text direction=down|up moved=ROWS`, from two of the compositor's own pictures of the numbers
#     (scroll-LABEL-before.png and scroll-LABEL.png), and `PASS|FAIL scroll LABEL delivered direction=... events=N points=X,Y
#     phases=... expected=...`, from the compositor's log: an event for each notch of the wheel, one gesture that began, changed
#     and ended for the fingers, about as far as they should scroll, and all for TextEdit's window. A FAIL does not stop the
#     sequence, but the run then exits nonzero. Only an app that dies stops it, with one line `FAIL scroll LABEL: APP died`.
# The other modes use the keyboard layout of SUGARPLUM_HARNESS_KEYBOARD_LAYOUT (default us). The runner writes it to the
# prefix's HIToolbox preferences before Darling starts, where the apps get theirs from.
#
# Each app gets one start: a failed one fails the run (SUGARPLUM_HARNESS_ATTEMPTS allows more). Before Darling starts, the
# runner removes the apps' saved window state from the prefix: a run ends by killing them, and AppKit would open the next
# Calculator in the mode and size the last run left it in, and TextEdit with no window at all.
#
# Every run writes $logs/apple-skylight-report.txt (connections and bundle ids, every routine in first-use order with counts and
# outcome, how the apps ended with the crash-trace backtrace, the last 30 relay lines) and ends with lines from
# sugarplum-vm-apple-skylight.py. For each app of the mode:
# `APPLE_SKYLIGHT_WINDOW app=... visible=... drawn=yes|no frames=N wid=... size=... ordered_in=... onscreen=...` (in the report;
# `drawn=yes` needs a frame the server accepted for that window in this run and the compositor's texture upload of it), and two
# informational ones: `APPLE_SKYLIGHT_EVENTS app=... wakes=N fetches=N records=N`, how many wakeups, event fetches and records
# the server had for it, and `APPLE_SKYLIGHT_BACKING app=... windows=N frames=N opaque=yes|no`, how many frames the server
# published from its Mach window backings and whether any had a visible pixel. `APPLE_SKYLIGHT_LAYOUT app=... pid=...
# letters=... expected=...` says what the keys Q to P type in the keyboard layout the first app has. In the modes with one app,
# `APPLE_SKYLIGHT_LATENCY pid=P presses=N answered=N median_ms=N max_ms=N slow=N no_frame=N` (informational, from
# sugarplum-vm-input-latency.py) says how long the app took to draw after each key and left button press. The very last line is
# `APPLE_SKYLIGHT_RESULT ok|degraded reasons=...`: `ok` only if every app's window came up in time (else `startup`), its
# connection was made, its window is visible and drawn (TextEdit's in paired as it was when both were ready, and in
# textedit-windows as it was before Cmd+W, since the run closes it), every menu step of calculator gave the state it should
# (else `menu:<label>`), the first app has the layout de or us if that was chosen (else `layout:<letters>`), and every routine
# the server logged as unhandled is in apple_skylight_expected_unhandled below. It does not change the exit status, but a wrong layout fails layout-de.
#
# Backs up the prior launchservicesd and compositor once, and copies the new launchservicesd log lines to
# $logs/launchservicesd.log. Runs on the VM from ~/sugarplum-work/stage.
set -Eeuo pipefail
umask 077
# The routines the apps ask for that the server still answers as unhandled. Any other `unhandled routine=` makes
# APPLE_SKYLIGHT_RESULT degraded. Shorten it as routines get handled.
apple_skylight_expected_unhandled=(HWCaptureWindowListToIOSurface)
work=$HOME/sugarplum-work
stage=$work/stage
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
media=$stage/media/20G1443
mode=${SUGARPLUM_HARNESS_MODE:-paired}
case $mode in
    # TextEdit's window is closed before the end, so it is judged by the list of when both were ready.
    paired) apps=(calculator textedit@both-ready) ;;
    calculator) apps=(calculator) ;;
    layout-de) apps=(textedit) ;;
    # The same: by the list from right before Cmd+W.
    textedit-windows) apps=(textedit@fonts-closed) ;;
    scroll) apps=(calculator textedit) ;;
    *) echo "ERROR: no such mode: $mode (paired, calculator, layout-de, textedit-windows or scroll)" >&2; exit 2 ;;
esac
export DPREFIX=${DPREFIX:-$work/prefix-apple-skylight}
# shellcheck source=runtime/prefix.sh
source "$payload/runtime/prefix.sh"
aqua_prefix_ensure finder "$DPREFIX"
system=$(image_system "$DPREFIX")
# The helpers are installed by sugarplum-vm-apple-lsd.sh (just vm-test $mode runs it). Do not launch
# an app into a prefix that has no launchservicesd job: the app would wait for it forever.
for f in System/Library/LaunchDaemons/com.apple.coreservices.launchservicesd.plist System/Library/CoreServices/launchservicesd \
    usr/local/libexec/apple-launchservicesd.sh System/Library/LaunchDaemons/com.apple.FileCoordination.plist usr/sbin/filecoordinationd \
    usr/local/libexec/{apple-filecoordination.sh,libapple-filecoordination-shim.dylib} \
    usr/lib/libsugarplum-{layer-readback,preference-access,mounted-volumes,software-opencl,system-gaps}.dylib; do
    [[ -s $system/$f ]] || { echo "ERROR: $system/$f is missing: run this mode through sugarplum-vm-apple-lsd.sh (just vm-test $mode)" >&2; exit 1; }
done
# TextEdit's open panel needs the LaunchServices database.
if [[ $mode == textedit-windows && ! -s $DPREFIX/System/Library/LaunchDaemons/com.apple.lsd.plist ]]; then
    echo "ERROR: $DPREFIX has no job for lsd: run this mode through sugarplum-vm-apple-lsd.sh (just vm-test $mode)" >&2
    exit 1
fi
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$stage/sugarplum-vm-relay.sh"
# shellcheck source=harness/tests/sugarplum-vm-apple-skylight.sh
source "$stage/sugarplum-vm-apple-skylight.sh"
# shellcheck source=harness/tests/sugarplum-vm-binaries.sh
source "$stage/sugarplum-vm-binaries.sh"
windowserver=${SUGARPLUM_HARNESS_WINDOWSERVER_BIN:-$work/bin/sugarplum-windowserver}
XDG_RUNTIME_DIR=/run/user/$(id -u)
export XDG_RUNTIME_DIR WAYLAND_DISPLAY=wayland-0 WINIT_UNIX_BACKEND=wayland QT_QPA_PLATFORM=wayland
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
unset DISPLAY
logs=$(mktemp -d "$work/logs/native-events-$(date +%Y%m%d-%H%M%S).XXXXXX")
run=$(mktemp -d /tmp/aqua-paired-vm.XXXXXX)
sock=$run/windowserver.sock
echo "LOGS=$logs"
export SUDO_ASKPASS=$stage/vm-askpass.sh
# shellcheck source=harness/sugarplum-vm-backend.sh
source "$stage/sugarplum-vm-backend.sh"
ws_pid=
app_pids=()
windows_up=0 # 1 once start_ready has seen the window of every app of the mode
failed_checks=0 # paired, layout-de and scroll: the FAIL lines so far; the run exits nonzero if there is one
keyboard_layout=${SUGARPLUM_HARNESS_KEYBOARD_LAYOUT:-us}
if [[ $mode == layout-de ]]; then keyboard_layout=de; fi
apple_skylight_expected_letters=$(apple_skylight_layout_letters "$keyboard_layout")
lsd_candidates=("$DPREFIX/private/var/log/sugarplum-launchservicesd.log" "$DPREFIX/var/log/sugarplum-launchservicesd.log" "$DPREFIX/private/tmp/sugarplum-launchservicesd.log")
declare -A lsd_base=()
for f in "${lsd_candidates[@]}"; do
    if [[ -f $f ]]; then lsd_base[$f]=$(wc -l < "$f"); else lsd_base[$f]=0; fi
done
stock=/usr/local/libexec/darling/usr/lib/dyld
prior=$(stat -c '%y' "$stock")
ws=$logs/wayland.log
saved_file= # textedit-windows: the file that this run saves, once claim_saved_file has found that it is not there yet
claim_saved_file() { # PATH
    if [[ -e $1 || -L $1 ]]; then return 1; fi
    saved_file=$1
}
# Whether the file has all of these texts. A file that is missing or cannot be read has none.
saved_file_has() { # TEXT...
    local text
    [[ -n $saved_file && -f $saved_file ]] || return 1
    for text in "$@"; do grep -qF -- "$text" "$saved_file" || return 1; done
}
# Keep the file as evidence and take it out of the home folder: that one path only, and only if this run claimed it.
remove_saved_file() {
    local status=0
    if [[ -z $saved_file || ! -f $saved_file ]]; then return 0; fi
    cp -- "$saved_file" "$logs/" || status=1
    rm -f -- "$saved_file" || status=1
    return "$status"
}
# Whether a menu of Calculator's is on screen in the window list saved under this label.
apple_skylight_menu_line() {
    python3 -I "$stage/sugarplum-vm-apple-skylight.py" menu "$1" "$logs" --label "$2"
}
cleanup() {
    local rc=$?
    trap - EXIT
    if [[ ${kde_shortcuts_need_restore:-0} == 1 ]]; then restore_kde_shortcuts || rc=1; fi
    if [[ $(aqua_backend) == drm ]]; then
        for pid in "${app_pids[@]}"; do
            kill -TERM "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        done
        aqua_backend_restore || rc=1
        if [[ -n $ws_pid ]]; then
            kill -KILL "$ws_pid" 2>/dev/null || true
            wait "$ws_pid" 2>/dev/null || true
        fi
    else
        for pid in "${app_pids[@]}" "$ws_pid"; do
            if [[ -n $pid ]]; then
                kill -TERM "$pid" 2>/dev/null || true
                wait "$pid" 2>/dev/null || true
            fi
        done
    fi
    timeout -k 2 10 darling shutdown </dev/null >> "$logs/setup.log" 2>&1 || true
    # TextEdit is gone, so it cannot write the file again.
    remove_saved_file || { echo "could not move $saved_file to $logs"; rc=1; }
    for f in "${lsd_candidates[@]}"; do
        if [[ -f $f ]]; then tail -n "+$((lsd_base[$f] + 1))" "$f" >> "$logs/launchservicesd.log" 2>/dev/null || true; fi
    done
    rm -f "$sock"
    rmdir "$run"
    if [[ -f $ws ]]; then
        while read -r owner wid; do
            backing=/tmp/sugarplum/surfaces/$owner-$wid.shm
            if [[ -f $backing && -O $backing ]]; then rm -- "$backing"; fi
        done < <(sed -nE 's/.*window (created|flushed) pid=([0-9]+) wid=([0-9]+).*/\2 \3/p' "$ws" | sort -u)
    fi
    cp -f "$DPREFIX$relay_errlog" "$logs/relay-launchd.log" 2>/dev/null || true
    if [[ $mode == textedit-windows ]]; then cp "$DPREFIX/var/log/apple-db.stderr" "$logs/apple-db.stderr" || rc=1; fi
    # launchd makes it when an app first needs the daemon.
    if [[ -f $DPREFIX/var/log/apple-filecoordination.stderr ]]; then
        cp "$DPREFIX/var/log/apple-filecoordination.stderr" "$logs/" || rc=1
    fi
    # The job's plist does not stay in the prefix: its socket is gone with this run.
    relay_remove "$DPREFIX"
    apple_skylight_report || true
    after=$(stat -c '%y' "$stock")
    printf 'Stock dyld mtime before=%s after=%s\n' "$prior" "$after" | tee -a "$logs/setup.log"
    [[ $prior == "$after" ]] || rc=1
    for name in calculator textedit; do
        for dir in "$logs/$name"-*/; do
            [[ -d $dir ]] || continue
            attempt_path=${dir%/}
            echo "ATTEMPT=${attempt_path##*-}" >> "$logs/$name.log"
            cat "$dir/app.log" >> "$logs/$name.log"
        done
    done
    if ((rc)); then
        tail -n 6 "$logs/setup.log" || true
    fi
    apple_skylight_verdict "$logs/windowserver.log"
    # The other modes are only degraded by a wrong layout, but it is what this one is for.
    if [[ $mode == layout-de ]] && ! apple_skylight_layout_line "$logs/windowserver.log" > /dev/null; then
        [[ $rc != 0 ]] || rc=1
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
exec > >(tee "$logs/harness.log") 2>&1
sudo -A -v
timeout -k 2 10 darling shutdown </dev/null > "$logs/setup.log" 2>&1 || true
echo "SUGARPLUM_HARNESS_MODE=$mode SUGARPLUM_HARNESS_KEYBOARD_LAYOUT=$keyboard_layout SUGARPLUM_HARNESS_BACKEND=$(aqua_backend)"
if [[ $system == "$DPREFIX" ]]; then
    install -m 0755 "$stage/libaqua-app-metadata-test.dylib" "$DPREFIX/usr/lib/libaqua-app-metadata-test.dylib"
    install -m 0755 "$payload/darling/iokitd-patched" "$DPREFIX/usr/sbin/iokitd"
fi
darling_setup() {
    timeout -k 3 25 darling shell uname -a </dev/null
    timeout -k 2 10 darling shell /bin/cp -f "/Volumes/SystemRoot$payload/overlays/System/Library/CoreServices/SystemVersion.plist" /System/Library/CoreServices/SystemVersion.plist </dev/null
    timeout -k 2 10 darling shell sw_vers </dev/null
} >> "$logs/setup.log" 2>&1
apple_skylight_forget_windows com.apple.calculator com.apple.TextEdit
apple_skylight_keyboard_layout "$keyboard_layout"
# The images of launchservicesd, from the same list: the relay tells it which app is in front.
relay_install "$DPREFIX" "$sock" "$logs/mach-relay.log" "$(paste -sd: "$payload/images/calculator-boundary-selection.txt")"
aqua_backend_enter "$logs/compositor.pid"
SUGARPLUM_WINDOWSERVER_LOG_FILE="$logs/windowserver.log" SUGARPLUM_LOG=info,sugarplum_windowserver=debug,sugarplum_windowserver_base=debug aqua_backend_exec "$windowserver" --socket "$sock" --width 1280 --height 800 > "$ws" 2>&1 &
ws_pid=$!
echo "$ws_pid" > "$logs/compositor.pid"
start_checks=50
if [[ $(aqua_backend) == drm ]]; then start_checks=75; fi
for ((i=0; i<start_checks; i++)); do
    grep -q "$(aqua_backend_started_pattern)" "$ws" && break
    kill -0 "$ws_pid"
    sleep .2
done
test -S "$sock"
# The relay connects to the compositor as launchd loads its job, so Darling boots after the compositor.
darling_setup
relay_wait "$logs/mach-relay.log" || { echo "the relay did not start (see relay-launchd.log)"; exit 1; }
aqua_check_binaries "$ws_pid" "$DPREFIX"
# shellcheck source=runtime/apps.sh
source "$payload/runtime/apps.sh"
export SUGARPLUM_RUNTIME_APP_LOG=${SUGARPLUM_HARNESS_APP_LOG:-sugarplum_layer_readback=debug}
# shellcheck source=harness/sugarplum-vm-readiness.sh
source "$stage/sugarplum-vm-readiness.sh"
# shellcheck source=harness/sugarplum-vm-input.sh
source "$stage/sugarplum-vm-input.sh"
# shellcheck source=harness/tests/sugarplum-vm-pixels.sh
source "$stage/sugarplum-vm-pixels.sh"
# The window list as the compositor holds it (written next to the screenshots as
# $logs/aw-<label>.json) and a screenshot ($logs/apple-skylight-<label>.png), so the run shows the windows WindowServer has
# for the app.
snapshot_windows_and_screen() {
    local label=$1
    timeout -k 2 12 "$windowserver" window-list "$sock" "aw-$label.json" --timeout 8 || echo "window list unavailable ($label)"
    aqua_snap "$sock" "apple-skylight-$label" || echo "screenshot unavailable ($label)"
}
# SUGARPLUM_HARNESS_COMPOSITOR_EXIT=1: once the window is drawn, stop the compositor, wait 3 s and say whether the app (the
# `timeout ... darling shell` job that launch() started, which ends with the app) is still running. A write of the readback
# library to the gone compositor's socket must fail with EPIPE, not kill the app with SIGPIPE: SO_NOSIGPIPE under Darling.
apple_skylight_compositor_exit() {
    local line survives=no pid i state
    line=$(apple_skylight_window_line "$logs/windowserver.log" calculator)
    if [[ $line != *' drawn=yes '* ]]; then
        echo 'APPLE_SKYLIGHT_APP_SURVIVES_COMPOSITOR_EXIT=skipped (the window was not drawn)'
        return 0
    fi
    echo "stopping the compositor (pid $ws_pid) to see whether the app survives"
    kill -TERM "$ws_pid" 2>/dev/null || true
    # The compositor is this shell's child: it stays a zombie (kill -0 succeeds) until it is waited for.
    for ((i = 0; i < 20; i++)); do
        state=$(ps -o stat= -p "$ws_pid" 2>/dev/null || true)
        [[ -z $state || $state == Z* ]] && break
        sleep .25
    done
    kill -KILL "$ws_pid" 2>/dev/null || true
    wait "$ws_pid" 2>/dev/null || true
    sleep 3
    for pid in "${app_pids[@]}"; do
        if kill -0 "$pid" 2>/dev/null; then survives=yes; else survives=no; break; fi
    done
    echo "APPLE_SKYLIGHT_APP_SURVIVES_COMPOSITOR_EXIT=$survives"
}
capture_startup() {
    local label=$1 host_pid
    tail -n "+$first_line" "$ws" > "$attempt_dir/$label-wayland.log"
    grep -E 'window (created|shaped|flushed|moved|ordered|released) ' "$attempt_dir/$label-wayland.log" > "$attempt_dir/$label-windows.log" || true
    [[ $label != ready ]] || return 0
    snapshot_processes "$attempt_dir/$label-processes.txt"
    snapshot_windows_and_screen "$label"
    aqua_snap "$sock" "$name-$attempt/$label" || echo "Screenshot unavailable for $name $label"
    [[ $label == failed ]] || return 0
    host_pid=$(ps -eo pid=,comm=,args= | awk -v exe="/Volumes/SystemRoot$executable" '$2=="mldr" && $3==exe {pid=$1} END {print pid}')
    if [[ -n $host_pid ]]; then
        ps -L -p "$host_pid" -o pid,tid,stat,wchan:32 > "$attempt_dir/threads.log" || true
        timeout -k 2 16 sudo -A gdb -q -nx -batch -x "$stage/sugarplum-vm-lock-sample.gdb" -p "$host_pid" > "$attempt_dir/stack.log" 2>&1 || true
    fi
}
start_ready() {
    local name=$1 executable=$2 images=$3 frame=$4 pid attempt first_line attempt_dir app_name owner started elapsed slow deadline next_sample
    app_name=${executable##*/}
    for ((attempt=1; attempt<=${SUGARPLUM_HARNESS_ATTEMPTS:-1}; attempt++)); do
        attempt_dir=$logs/$name-$attempt
        mkdir "$attempt_dir"
        first_line=$(( $(wc -l < "$ws") + 1 ))
        deadline=0
        startup_budget "$name" "$attempt"
        next_sample=1000000
        started=$EPOCHREALTIME
        launch "$name" "$executable" "$images"
        pid=${app_pids[-1]}
        slow=0
        while :; do
            elapsed=$(( ${EPOCHREALTIME/./} - ${started/./} ))
            if owner=$(ready_window "$app_name" "$attempt_dir" "$ws" "$first_line" "$frame"); then
                echo "READY $name attempt=$attempt pid/wid=$owner start=$started end=$EPOCHREALTIME elapsed_us=$elapsed"
                capture_startup ready
                if [[ $name == calculator ]]; then
                    read -r calc_pid calc_wid <<< "$owner"
                else
                    read -r text_pid text_wid <<< "$owner"
                fi
                return 0
            fi
            kill -0 "$pid" 2>/dev/null || break
            kill -0 "$ws_pid" 2>/dev/null || break
            if ((elapsed >= next_sample)); then
                startup_budget "$name" "$attempt"
                next_sample=$((elapsed + 1000000))
            fi
            ((elapsed < deadline * 1000000)) || break
            if ((elapsed >= 12000000 && !slow)); then
                slow=1
                echo "SLOW $name attempt=$attempt at=$EPOCHREALTIME"
                capture_startup slow
            fi
            sleep .25
        done
        echo "FAILED $name attempt=$attempt start=$started end=$EPOCHREALTIME"
        capture_startup failed
        kill -TERM "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
        unset 'app_pids[-1]'
    done
    return 1
}
start_calculator() {
    start_ready calculator "$media/root/System/Applications/Calculator.app/Contents/MacOS/Calculator" "$calc:$apple_skylight" 'window flushed.*size=232x321'
}
# TextEdit first draws its document window at 586x476 and then makes it 601x491, its size on Big Sur.
start_textedit() {
    start_ready textedit "$stage/textedit/TextEdit.app/Contents/MacOS/TextEdit" "$selection:$apple_skylight" 'window flushed.*pos=\(118,54\).*601x491'
}
# Say how the apps are doing at the end of a mode ($app_end, for the report) and fail if one is gone.
check_apps() {
    local pid
    app_end=running
    for pid in "${app_pids[@]}"; do
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid" 2>/dev/null && app_end='exited 0' || app_end="exited rc=$?"
        fi
    done
    echo "Apps: $app_end"
    [[ $app_end == running ]]
}
calculator_position() {
    sed -nE "s/.*window flushed pid=$calc_pid wid=$calc_wid pos=\\(([0-9]+),([0-9]+)\\) size=232x321 .*/\\1 \\2/p" "$ws" | tail -1
}
wait_pattern() {
    local regexp=$1 count=$2
    for ((i=0; i<count; i++)); do
        grep -Eq "$regexp" "$ws" && return 0
        kill -0 "$ws_pid" || return 1
        for pid in "${app_pids[@]}"; do kill -0 "$pid" || return 1; done
        sleep .25
    done
    printf 'Timed out waiting for %s\n' "$regexp"
    return 1
}
mouse() {
    aqua_input 18 mouse "$ws" "$@"
}
keys() {
    aqua_input 10 keys "$@"
}
# Check that the front window at level 0 is the expected app's. Polls fresh window lists ($logs/aw-<label>.json) for about 5 s.
check_front() { # LABEL calculator|textedit
    local label=$1 expected=$2 want=$text_pid front pid=none wid=none i
    if [[ $expected == calculator ]]; then want=$calc_pid; fi
    for ((i = 0; i < 10; i++)); do
        if "$windowserver" window-list "$sock" "aw-$label.json" --timeout 2 > /dev/null \
            && front=$(python3 -I "$stage/sugarplum-vm-window-state.py" front "$logs/aw-$label.json"); then
            read -r pid wid <<< "$front"
            if [[ $pid == "$want" ]]; then
                echo "PASS front $label expected=$expected pid=$pid wid=$wid"
                return 0
            fi
        fi
        sleep .5
    done
    echo "FAIL front $label expected=$expected pid=$pid wid=$wid"
    failed_checks=$((failed_checks + 1))
    aqua_snap "$sock" "front-fail-$label" || echo "screenshot unavailable (front-fail-$label)"
}
# Save the window list and a screenshot under the label, and check whether a menu of Calculator's is on screen.
check_menu() { # LABEL yes|no
    local label=$1 expected=$2 line
    snapshot_windows_and_screen "$label"
    line=$(apple_skylight_menu_line "$logs/windowserver.log" "$label") || true
    echo "$line"
    if [[ $line == *" onscreen=$expected "* ]]; then
        echo "PASS menu $label expected=$expected"
    else
        echo "FAIL menu $label expected=$expected"
        failed_checks=$((failed_checks + 1))
    fi
}
# Click Calculator where TextEdit does not cover it: TextEdit at (118,54), 601x491, leaves only the top 3 points of
# Calculator at (171,51), 232x321, visible, so a click on its buttons would hit TextEdit.
raise_calculator() {
    mouse "$((calc_x+116)),$((calc_y+1))"
}
# layout-de: check that TextEdit shows qwertz y" by the pixels of that text. The references are for 1x and 2x.
layout_de_text=(af1df8acca69785ae83a136b97ecb7a305121f6abbdb49615f33ec05c59a323a
    08338dbabc4f2474b1b51ebdc10ec47d2aa669efca25033fb2ab1c359952ff2b)
check_layout_text() {
    # Report mode would take a wrong text for a right one.
    if aqua_desktop_snap "$sock" layout-de-typed \
        && SUGARPLUM_HARNESS_PIXEL_REPORT='' check_region layout-de-typed 51x16+122+141 "${layout_de_text[@]}"; then
        echo 'PASS text layout-de'
    else
        echo 'FAIL text layout-de'
        failed_checks=$((failed_checks + 1))
    fi
}
if [[ $mode == calculator ]]; then
    start_calculator
    windows_up=1
    # Click 2 + 3 = like the standalone control does (the window is 232x321 points at calculator_position; the centres are
    # the button grid: columns 87, 145, 203, rows 249 and 297, measured on review-fixes/native-events-20261221-215035.996LL6/
    # apple-skylight-deadline.png). A failing click does not fail the run.
    if [[ ${SUGARPLUM_HARNESS_CALCULATOR_CLICKS:-1} != 0 ]]; then
        aqua_backend_maximize || true
        sleep 1
        calc_x= calc_y=
        read -r calc_x calc_y <<< "$(calculator_position)" || true
        if [[ -n $calc_x ]]; then
            for button in 87,249 203,249 145,249 203,297; do
                mouse "$((calc_x + ${button%,*})),$((calc_y + ${button#*,}))" || echo "Calculator click $button failed"
                sleep .4
            done
            sleep 1
            aqua_snap "$sock" apple-skylight-result || true
        else
            echo 'Calculator clicks skipped: no window position in the compositor log'
        fi
        # Escape clears the display, then 4 + 5 = by keyboard. Informational like the clicks.
        if keys 1 -1 5 -5 42 13 -13 -42 6 -6 13 -13; then sleep 1; else echo 'Calculator typing failed'; fi
        aqua_snap "$sock" apple-skylight-typed || true
        # Open the View menu and choose Scientific, then open it again and choose Basic, by the places the titles and items
        # have on a 1280-point desktop. The labels are MENU_STEPS of sugarplum-vm-apple-skylight.py, which has what each must
        # show.
        for step in 245,12:menu-open 266,59:menu-chosen 245,12:menu-reopened 260,36:menu-basic; do
            mouse "${step%:*}" || echo "Calculator menu click ${step%:*} failed"
            sleep 1.5
            snapshot_windows_and_screen "${step#*:}"
            apple_skylight_menu_line "$logs/windowserver.log" "${step#*:}" || true
        done
    fi
    sleep 8
    snapshot_windows_and_screen deadline
    [[ -f $logs/calculator-1/failed-processes.txt ]] || snapshot_processes "$logs/calculator-1/failed-processes.txt"
    check_apps
    if [[ ${SUGARPLUM_HARNESS_COMPOSITOR_EXIT:-0} == 1 ]]; then apple_skylight_compositor_exit; fi
    exit 0
fi
if [[ $mode == layout-de ]]; then
    start_textedit
    windows_up=1
    aqua_backend_maximize
    sleep 1
    mouse 500,185
    # The space at the end moves the blinking caret out of the checked region.
    keys 16 -16 17 -17 18 -18 19 -19 20 -20 21 -21 57 -57 44 -44 42 3 -3 -42 57 -57
    sleep 2 # the first key's frame has taken up to 0.9 s
    check_layout_text
    snapshot_windows_and_screen deadline
    check_apps
    if ((failed_checks)); then
        echo 'layout-de: the typed text is wrong or could not be checked (see the FAIL line and layout-de-typed.png)'
        exit 1
    fi
    echo 'Completed layout-de typing sequence'
    exit 0
fi
if [[ $mode == textedit-windows ]]; then
    start_textedit
    windows_up=1
    aqua_backend_maximize
    sleep 1
    doc_wid=$text_wid
    echo "TextEdit pid=$text_pid document wid=$doc_wid"
    wl_count=0
    wl_file=
    # Write the compositor's window list to $logs/windows-N.json and remember its path.
    fetch_windows() {
        wl_count=$((wl_count + 1))
        wl_file=$logs/windows-$wl_count.json
        "$windowserver" window-list "$sock" "windows-$wl_count.json" --timeout 8 > /dev/null && [[ -s $wl_file ]]
    }
    wstate() {
        python3 -I "$stage/sugarplum-vm-window-state.py" "$@" --pid "$text_pid" "$wl_file"
    }
    # What a failed save or open leaves behind, for its FAIL line: TextEdit's windows and whether the file exists.
    save_state() {
        local all file='does not exist'
        if fetch_windows && all=$(wstate windows); then all=${all//$'\n'/, }; else all='no window list'; fi
        if [[ -f $saved_file ]]; then file="exists ($(stat -c %s "$saved_file") bytes)"; fi
        echo "windows (wid x y w h): ${all:-none}; last document $doc_wid, save panel $sheet_wid, open panel $panel_wid; $saved_file $file"
    }
    step_fail() {
        echo "FAIL $1${saved_file:+; $(save_state)}"
        snapshot_windows_and_screen tw-fail
        exit 1
    }
    # wait_for DESCRIPTION SECONDS COMMAND...: poll fresh window lists until COMMAND (a function here, so it can set
    # variables) succeeds. Prints PASS, or FAIL and exits when the time is up or TextEdit or the compositor died.
    wait_for() {
        local what=$1 limit=$2 end pid
        shift 2
        end=$((SECONDS + limit))
        while :; do
            kill -0 "$ws_pid" 2> /dev/null || step_fail "$what: the compositor died"
            for pid in "${app_pids[@]}"; do kill -0 "$pid" 2> /dev/null || step_fail "$what: TextEdit is not running"; done
            if fetch_windows && "$@"; then
                echo "PASS $what"
                return 0
            fi
            ((SECONDS < end)) || step_fail "$what (timed out after ${limit}s)"
            sleep .5
        done
    }
    doc_on_screen() { wstate present --wid "$doc_wid"; }
    # The Fonts panel: a window that is new since the document. Its level is reported.
    panel_appeared() {
        local line
        line=$(wstate new --known "$doc_wid" | head -n 1) || return 1
        [[ -n $line ]] || return 1
        read -r panel_wid _ <<< "$line"
        echo "Fonts panel window $panel_wid level $(wstate level --wid "$panel_wid") (3 expected, floating)"
    }
    panel_gone() { ! wstate present --wid "$panel_wid"; }
    # An alert of this size on the document, and no other new window. The size tells one alert from another.
    alert_appeared() { # WIDTHxHEIGHT
        local line
        line=$(wstate new --known "$doc_wid") && [[ $line != *$'\n'* ]] || return 1
        wstate new --known "$doc_wid" --size "$1" --on "$doc_wid" > /dev/null || return 1
        read -r _ alert_x alert_y _ <<< "$line"
        echo "Alert window $line"
    }
    # The save panel: a new window on the document, of the size it has on Big Sur (382x379).
    sheet_appeared() {
        local line
        line=$(wstate new --known "$doc_wid" --size 382x379 --on "$doc_wid" | head -n 1) || return 1
        [[ -n $line ]] || return 1
        read -r sheet_wid sheet_x sheet_y _ <<< "$line"
    }
    # Whether the document and its sheet are the only windows of TextEdit's. A list that cannot be read is no yes.
    only_sheet() {
        local others rc=0
        others=$(wstate new --known "$doc_wid $sheet_wid") || rc=$?
        if [[ $rc == 0 ]]; then echo "another window: $others"; fi
        [[ $rc == 1 ]]
    }
    # FinderKit says "iCloud Drive may not work properly" once in each process, because Apple's bird does not run here. Wait
    # about 5 s for that alert (260x284) over the save panel and dismiss it. Any other window, or a second one, is a FAIL.
    # Delete this function and its call once bird runs: the check after the call then covers every window.
    dismiss_icloud_alert() {
        local others='' alert='' alert_wid i
        for ((i = 0; i < 10; i++)); do
            sleep .5
            fetch_windows || continue
            others=$(wstate new --known "$doc_wid $sheet_wid") || others=
            alert=$(wstate new --known "$doc_wid $sheet_wid" --size 260x284) || alert=
            # Anything else gets until the end of the wait to take the alert's size or go away.
            if [[ -n $alert && $alert == "$others" && $alert != *$'\n'* ]]; then break; fi
            alert=
        done
        if [[ -z $alert ]]; then
            if [[ -n $others ]]; then step_fail "a window over the save panel that is not the iCloud alert: $others"; fi
            echo 'The iCloud alert did not appear over the save sheet'
            return 0
        fi
        echo "KNOWN iCloud alert over the save sheet: Apple's bird does not run (window $alert)"
        aqua_snap "$sock" tw-icloud-alert
        alert_wid=${alert%% *}
        alert_gone() { ! wstate present --wid "$alert_wid"; }
        keys 1 -1
        wait_for 'Escape closes the iCloud alert' 25 alert_gone
    }
    document_closed() { ! wstate present --wid "$sheet_wid" && ! doc_on_screen; }
    # The open panel, a window of its own. TextEdit gives it the file extensions of its document types, and AppKit raises an
    # exception, so that no panel comes, if the database knows none of them.
    open_panel_appeared() {
        local line
        if ! line=$(wstate new --known "$doc_wid $sheet_wid" --min-width 400 | head -n 1) || [[ -z $line ]]; then
            if grep -qaF 'returned nil when sent -fileExtensionsFromType:' "$logs"/textedit-*/app.log; then
                step_fail 'Cmd+O: the LaunchServices database has no file extensions for the types of TextEdit, so there is no open panel (see textedit-*/app.log and apple-db.stderr; lsd must have registered CoreTypes.bundle)'
            fi
            return 1
        fi
        read -r panel_wid _ <<< "$line"
        echo "Open panel window $line"
    }
    # The checks of saving and opening a file look at all of TextEdit's windows, so an alert fails them.
    only_window() { # WID
        local all
        all=$(wstate windows) && [[ $all == "$1 "* && $all != *$'\n'* ]]
    }
    no_windows() {
        local all
        all=$(wstate windows) && [[ -z $all ]]
    }
    # The only window is a document, which becomes $doc_wid. An alert (260 points) or a save panel (382) is narrower, and the
    # open panel is known.
    document_appeared() {
        local all wid width
        all=$(wstate windows) || return 1
        [[ -n $all && $all != *$'\n'* ]] || return 1
        read -r wid _ _ width _ <<< "$all"
        if [[ $wid == "$panel_wid" ]] || ((width < 500)); then return 1; fi
        doc_wid=$wid
        echo "Document window $all"
    }
    # The save panel of Cmd+S. It has no Delete button and less text than the one of Cmd+W, so any size will do.
    save_panel_appeared() {
        local line
        line=$(wstate new --known "$doc_wid" --on "$doc_wid" | head -n 1) || return 1
        [[ -n $line ]] || return 1
        read -r sheet_wid _ <<< "$line"
        echo "Save panel window $line"
    }
    type_text() {
        # shellcheck disable=SC2046 # path_keys output is word-split on purpose
        keys $(path_keys "$1")
        sleep .6
    }
    wait_for 'the document window is on screen' 20 doc_on_screen
    mouse 500,185
    keys 30 -30 48 -48 46 -46
    sleep .6
    aqua_snap "$sock" tw-1-typed
    echo 'SKIP Cmd+M: minimizing does not work under Darling yet (CoreDockMinimizeItems fails and nothing orders the window out)'
    if [[ $(aqua_backend) == winit ]]; then
        # KDE takes Meta+T for its tile editor before our window sees it, and leaves the editor open over the next run too.
        # cleanup() restores the shortcuts, also if the request reaches KDE but its reply times out.
        kde_shortcuts_need_restore=1
        block_kde_shortcuts true || step_fail 'KDE keeps its global shortcuts'
    fi
    # Make Plain Text asks first if the text has a format to lose, so make it bold. TextEdit coordinates its files before it
    # asks, so the alert comes only if filecoordinationd answers (#105).
    keys 125 30 -30 48 -48 -125
    sleep .6
    keys 125 42 20 -20 -42 -125
    wait_for 'Shift+Cmd+T shows the plain text alert on the document' 25 alert_appeared 260x262
    sleep 1 # it is on screen before all of it is drawn
    aqua_snap "$sock" tw-3-plain-text
    keys 1 -1
    wait_for 'Escape closes the plain text alert and leaves the document' 25 only_window "$doc_wid"
    # The Fonts panel, ordered in and out with a group order (its level is set in the same transaction).
    keys 125 20 -20 -125
    wait_for 'Cmd+T shows the Fonts panel' 25 panel_appeared
    aqua_snap "$sock" tw-4-fonts-panel
    keys 125 20 -20 -125
    wait_for 'Cmd+T again takes the Fonts panel off screen' 25 panel_gone
    aqua_snap "$sock" tw-5-fonts-closed
    # The document as it was before it is closed, for the verdict.
    snapshot_windows_and_screen fonts-closed
    # The document has unsaved text, so closing it shows the save panel.
    keys 125 17 -17 -125
    wait_for 'Cmd+W shows the save panel on the document' 25 sheet_appeared
    aqua_snap "$sock" tw-6-save-panel
    dismiss_icloud_alert
    # Any other alert would come over it a moment later.
    sleep 3
    if ! fetch_windows || ! only_sheet || ! sheet_appeared; then step_fail 'the save panel stays, with no other window over it'; fi
    echo 'PASS the save panel stays, with no other window over it'
    aqua_snap "$sock" tw-7-save-panel-later
    mouse "$((sheet_x + 56)),$((sheet_y + 349))" # the centre of Delete
    wait_for 'Delete closes the save panel and the document' 25 document_closed
    aqua_snap "$sock" tw-8-document-closed
    keys 125 24 -24 -125
    wait_for 'Cmd+O shows the open panel' 25 open_panel_appeared
    sleep 1 # as above
    aqua_snap "$sock" tw-9-open-panel
    keys 1 -1
    wait_for 'Escape closes the open panel' 25 panel_gone
    aqua_snap "$sock" tw-10-open-panel-closed
    # Save a new document through the save panel. Nothing else in the home folder starts with z, so the open panel selects the
    # file from the first letter on.
    file_name=zsugarplumtest$(date +%H%M%S)
    claim_saved_file "$HOME/$file_name.rtf" || step_fail "$HOME/$file_name.rtf exists already, so this run does not save there"
    first_text=savedtext
    second_text=addedtext
    keys 125 49 -49 -125
    wait_for 'Cmd+N shows a new document' 25 document_appeared
    type_text "$first_text"
    aqua_snap "$sock" tw-11-new-document
    keys 125 31 -31 -125
    wait_for 'Cmd+S shows the save panel on the document' 25 save_panel_appeared
    # The iCloud alert came over the first panel and must not come again, nor any other.
    sleep 3
    if ! fetch_windows || ! save_panel_appeared || ! only_sheet; then step_fail 'the save panel of Cmd+S stays, with no other window over it'; fi
    echo 'PASS the save panel of Cmd+S stays, with no other window over it'
    aqua_snap "$sock" tw-12-save-panel
    # The name field has the focus and its text is selected.
    type_text "$file_name"
    aqua_snap "$sock" tw-13-file-name
    keys 28 -28
    wait_for 'Return closes the save panel and leaves the document' 30 only_window "$doc_wid"
    wait_for "the text is in $saved_file" 20 saved_file_has "$first_text"
    aqua_snap "$sock" tw-14-saved
    keys 125 17 -17 -125
    wait_for 'Cmd+W closes the saved document without a panel' 25 no_windows
    aqua_snap "$sock" tw-15-saved-closed
    keys 125 24 -24 -125
    wait_for 'Cmd+O shows the open panel again' 25 open_panel_appeared
    sleep 1 # as above
    type_text "$file_name"
    # It was saved a moment ago, so it is greyed out in the panel until it is selected, as on Big Sur.
    aqua_snap "$sock" tw-16-file-selected
    keys 28 -28
    wait_for 'Return closes the open panel and shows a document' 30 document_appeared
    sleep 1 # as above
    aqua_snap "$sock" tw-17-file-opened
    # Only a document that was read from the file and belongs to it can put both texts there.
    type_text "$second_text"
    keys 125 31 -31 -125
    wait_for "Cmd+S saves the opened document, with both texts in $saved_file" 30 saved_file_has "$first_text" "$second_text"
    sleep 2 # a panel or an alert would come a moment later
    if ! fetch_windows || ! only_window "$doc_wid"; then step_fail 'the second Cmd+S shows no panel'; fi
    echo 'PASS the second Cmd+S shows no panel'
    aqua_snap "$sock" tw-18-saved-again
    # Saving over the file kept its old version, as every app with versions does. The volume cannot store versions for good, so
    # they are lost when the document closes, and Apple says so first. The notice has the file's name without .rtf, because the
    # save panel hid the extension. With it, some names need another line, and the notice is 16 points taller (#190).
    keys 125 17 -17 -125
    wait_for 'Cmd+W shows the notice about version storage on the document' 25 alert_appeared 260x346
    sleep 1 # as above
    aqua_snap "$sock" tw-19-version-notice
    mouse "$((alert_x + 130)),$((alert_y + 249))" # the centre of OK
    wait_for 'OK closes the notice and the document' 25 no_windows
    aqua_snap "$sock" tw-20-opened-closed
    snapshot_windows_and_screen deadline
    check_apps
    echo 'PASS TextEdit is still running'
    echo 'Completed textedit-windows sequence'
    exit 0
fi
# scroll: where the numbers of TextEdit's lines are, in points. It has none of Calculator, which is at (171,51), nor of the
# scroll bars.
scroll_text=26x380+121+146
# Save the compositor's own picture as $logs/NAME.png, and the numbers in it as gray pixels in $logs/NAME.gray. Sets
# $scroll_width, the pixels in a row.
scroll_snap() { # NAME
    local scale region
    aqua_desktop_snap "$sock" "$1" && scale=$(desktop_scale "$logs/$1.png") && region=$(desktop_crop "$scale" "$scroll_text") || return 1
    scroll_width=${region%%x*}
    timeout 5 convert "$logs/$1.png" -crop "$region" +repage -colorspace Gray -depth 8 "gray:$logs/$1.gray"
}
# End the run with one FAIL line if an app is gone. Every check after that would fail for the same reason.
stop_if_app_died() { # LABEL
    local n names=(TextEdit Calculator) # in the order in which the mode starts them
    for n in "${!app_pids[@]}"; do
        kill -0 "${app_pids[n]}" 2>/dev/null && continue
        wait "${app_pids[n]}" 2>/dev/null && app_end='exited 0' || app_end="exited rc=$?"
        echo "FAIL scroll $1: ${names[n]} died ($app_end), so the rest is skipped"
        exit 1
    done
}
# Turn the wheel by so many notches, or move two fingers so many mm, over TextEdit. Then check that the text moved that way and
# came to rest, and that the events reached TextEdit. More than 0 is down.
check_scroll() { # LABEL wheel|touchpad AMOUNT
    local label=$1 device=$2 amount=$3 direction=down name=scroll-$1 first moved=unknown last='' result=FAIL delivered='' i
    local -a did=(--notches "$amount")
    if [[ $amount == -* ]]; then direction=up; fi
    if [[ $device == touchpad ]]; then did=(--fingers "$amount") amount=0,$amount; fi
    first=$(($(wc -l < "$ws") + 1))
    if scroll_snap "$name-before" && aqua_input 18 "$device" "$ws" "$over_text" "$amount"; then
        for ((i = 0; i < 12; i++)); do
            sleep .5
            stop_if_app_died "$label"
            scroll_snap "$name" || continue
            moved=$(python3 -I "$stage/sugarplum-vm-scroll.py" moved "$scroll_width" "$logs/$name-before.gray" "$logs/$name.gray") || moved=unknown
            if [[ $moved == "$last" ]] && { [[ $direction == down && $moved =~ ^[1-9] ]] || [[ $direction == up && $moved == -* ]]; }; then
                result=PASS
                break
            fi
            last=$moved
        done
    fi
    stop_if_app_died "$label"
    if [[ $result == FAIL ]]; then failed_checks=$((failed_checks + 1)); fi
    echo "$result scroll $label text direction=$direction moved=$moved"
    result=PASS
    if ! delivered=$(python3 -I "$stage/sugarplum-vm-scroll.py" delivered --from-line "$first" --pid "$text_pid" --wid "$text_wid" \
        "${did[@]}" "$ws"); then
        result=FAIL
        failed_checks=$((failed_checks + 1))
    fi
    echo "$result scroll $label delivered direction=$direction $delivered"
}
if [[ $mode == scroll ]]; then
    start_textedit
    start_calculator
    windows_up=1
    aqua_backend_maximize
    sleep 1
    read -r calc_x calc_y <<< "$(calculator_position)"
    if ((calc_x < 150)); then
        echo "FAIL Calculator at ($calc_x,$calc_y) covers the numbers that the checks look at"
        exit 1
    fi
    mouse 500,185
    check_front scroll-text textedit
    # No Return after the last number, so that the caret is not where another line would have its number.
    lines=$(path_keys 1)
    for ((n = 2; n <= 60; n++)); do lines+=" 28 -28 $(path_keys "$n")"; done
    # shellcheck disable=SC2086 # the key codes are word-split on purpose
    aqua_input 75 keys $lines
    sleep 2
    # A point in TextEdit's text that Calculator does not cover.
    over_text=560,400
    check_scroll wheel-down wheel 5
    check_scroll wheel-up wheel -5
    check_scroll fingers-down touchpad 15
    check_scroll fingers-up touchpad -15
    raise_calculator
    check_front scroll-raised calculator
    check_scroll behind wheel 5
    check_front scroll-behind calculator
    stop_if_app_died end
    snapshot_windows_and_screen deadline
    check_apps
    if ((failed_checks)); then
        echo "scroll: $failed_checks check(s) failed (see the FAIL lines)"
        exit 1
    fi
    echo 'Completed scroll sequence'
    exit 0
fi
# --- paired
start_textedit
start_calculator
windows_up=1
aqua_backend_maximize
sleep 1
echo "Both windows ready, TextEdit pid=$text_pid wid=$text_wid"
relay_sides "$logs/windowserver.log" "$calc_pid" "$text_pid" || { echo 'FAIL sides: both apps must be on the Mach relay'; exit 1; }
check_front both-ready calculator
calc_pos=$(calculator_position)
read -r calc_x calc_y <<< "$calc_pos"
mouse "$((calc_x+179)),$((calc_y+45))"
keys 2 -2 42 13 -13 -42 2 -2 13 -13
# Hold right Shift in Calculator, switch apps, then type and release in TextEdit.
aqua_input 18 keys --pointer-log "$ws" 54 500,185 30 -30 16 -16 22 -22 30 -30 -54
sleep .6
aqua_snap "$sock" held-shift
check_front held-shift textedit
# The text stays unsaved, so TextEdit saves it by itself when it is deactivated. That must bring up nothing in front (#105).
raise_calculator
check_front strip-click calculator
aqua_snap "$sock" calculator-raised || echo 'screenshot unavailable (calculator-raised)'
# In Calculator, over TextEdit's window: Escape, 4 + 5 =, then open the View menu and dismiss it with a click in
# TextEdit's text. That leaves TextEdit in front, where the typing is undone, so raise Calculator again for Caps Lock.
keys 1 -1 5 -5 42 13 -13 -42 6 -6 13 -13
sleep 3 # after 1 s the display could still be blank
aqua_snap "$sock" calculator-typed || echo 'screenshot unavailable (calculator-typed)'
mouse 245,12
sleep 1.5
check_menu pair-menu-open yes
mouse 600,400
sleep 1.5
check_menu pair-menu-gone no
mouse 500,185
check_front pair-text textedit
# The document must be without changes at the end: with any, its close button shows a save panel. The undo there takes back only
# what is typed after this.
keys 125 44 -44 -125
raise_calculator
# Enable Caps Lock in Calculator, then type in TextEdit without toggling it there.
keys 58 -58
mouse 500,185
check_front caps-lock textedit
keys 30 -30 16 -16 22 -22 30 -30
sleep .6
aqua_snap "$sock" caps-lock
keys 58 -58 14 -14 14 -14 14 -14 14 -14
mouse 500,185
keys 30 -30 16 -16 22 -22 30 -30 57 -57 20 -20 18 -18 45 -45 20 -20
sleep .6
aqua_snap "$sock" typed
mouse 717,543,799,611 # from the corner of the 601x491 window
wait_pattern "window flushed pid=$text_pid wid=$text_wid .*size=6[3-9][0-9]x5[0-9][0-9]" 36
sleep .6
aqua_snap "$sock" resized
keys 125 44 -44 -125
mouse 132,68
wait_pattern "window released pid=$text_pid wid=$text_wid" 36
aqua_snap "$sock" closed
calc_pos=$(calculator_position)
read -r calc_x calc_y <<< "$calc_pos"
mouse "$((calc_x+179)),$((calc_y+45))"
keys 3 -3 42 13 -13 -42 4 -4 13 -13
sleep 3 # as for calculator-typed
aqua_snap "$sock" calculator-return
snapshot_windows_and_screen deadline
check_apps
if ((failed_checks)); then
    echo "paired: $failed_checks check(s) failed (see the FAIL lines)"
    exit 1
fi
echo 'Completed paired input, resize, close, and Calculator return sequence'
