#!/usr/bin/env bash
# VM side: launch an app into the running sugarplum SDDM session (sugarplum-session.sh). Usage:
#   sugarplum-vm-session-app.sh calculator
# It uses what is installed, and the places of the user's session (runtime/paths.sh): it writes app.log/layer-readback.log into
# session/current/<app>/ there. Once the desktop is there it saves the window list
# aw-desktop.json, starts the app on Apple's own SkyLight and leaves it running, waits (bounded, host-thermal-aware like the
# native runner) for its full window and prints machine-readable lines:
#   APP=calculator HOST_PID=<timeout pid> PID=<darwin pid> WID=<window id> POS=<x,y> ELAPSED_US=<n>
# Exits 1 when no session windowserver is live or the window never appears. Nothing is installed again.
# Run from ~/sugarplum-work/stage on the VM, or from a copy of it (SUGARPLUM_HARNESS_WORK).
# shellcheck disable=SC2031,SC2034,SC2154 # shared with runtime/apps.sh and sugarplum-vm-apple-skylight.sh
set -Eeuo pipefail
umask 077
work=${SUGARPLUM_HARNESS_WORK:-$HOME/sugarplum-work}
stage=$work/stage
runtime_session=1
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
session=$SUGARPLUM_RUNTIME_STATE/session
sock=$session/windowserver.sock
# shellcheck source=runtime/apps.sh
source "$payload/runtime/apps.sh"
# shellcheck source=harness/tests/sugarplum-vm-apple-skylight.sh
source "$stage/sugarplum-vm-apple-skylight.sh"
app=${1:-}

die() { echo "sugarplum-vm-session-app: $*" >&2; exit 1; }
[[ -n $app ]] || die 'usage: sugarplum-vm-session-app.sh calculator'
pid=$(cat "$session/windowserver.pid" 2>/dev/null || true)
if [[ -z $pid ]] || ! kill -0 "$pid" 2>/dev/null; then die "no live session windowserver (pid file $session/windowserver.pid)"; fi
[[ -S $sock ]] || die "no session socket $sock"
logs=$(readlink -f "$session/current") || die 'no session/current'
ws=$logs/wayland.log
[[ -f $ws ]] || die "missing $ws"

export DPREFIX=$SUGARPLUM_RUNTIME_PREFIX
for ((i=0; i<180; i++)); do
    if grep -q 'window flushed .*size=260x284' "$ws" && grep -q 'window level set .*level=20' "$ws"; then break; fi
    kill -0 "$pid" 2>/dev/null || die 'compositor stopped'
    sleep .25
done
((i < 180)) || die "desktop not ready"
echo "DPREFIX=$DPREFIX"
apple_skylight_window_list "$sock" desktop || true

executable='' images='' frame=''
app_config() {
    case $app in
        calculator)
            executable=$SUGARPLUM_RUNTIME_APPLE/apps/Calculator.app/Contents/MacOS/Calculator
            images=$calc:$apple_skylight
            frame='window flushed.*size=232x321' ;;
        *) die "unknown app '$app' (supported: calculator)" ;;
    esac
}
app_config
attempt_dir=$logs/$app
mkdir -p "$attempt_dir"
first_line=$(( $(wc -l < "$ws") + 1 ))
app_pids=()
SUGARPLUM_RUNTIME_APP_LOG=${SUGARPLUM_HARNESS_APP_LOG:-sugarplum_layer_readback=debug,sugarplum_presenter=debug}
launch "$app" "$executable" "$images" -ApplePersistenceIgnoreState YES
host_pid=${app_pids[0]}

# shellcheck source=harness/sugarplum-vm-readiness.sh
source "$stage/sugarplum-vm-readiness.sh"
app_name=${executable##*/}
deadline=0
startup_budget "$app" 1
started=$EPOCHREALTIME
next_sample=1000000
while :; do
    elapsed=$(( ${EPOCHREALTIME/./} - ${started/./} ))
    if owner=$(ready_window "$app_name" "$attempt_dir" "$ws" "$first_line" "$frame"); then
        read -r app_pid app_wid <<< "$owner"
        pos=$(sed -nE "s/.*window flushed pid=$app_pid wid=$app_wid pos=\\(([0-9]+),([0-9]+)\\) size=232x321 .*/\\1,\\2/p" "$ws" | tail -1)
        echo "READY $app pid/wid=$owner elapsed_us=$elapsed"
        echo "APP=$app HOST_PID=$host_pid PID=$app_pid WID=$app_wid POS=$pos ELAPSED_US=$elapsed"
        exit 0
    fi
    kill -0 "$host_pid" 2>/dev/null || { echo "FAILED $app: process exited"; tail -n 20 "$attempt_dir/app.log" || true; exit 1; }
    kill -0 "$pid" 2>/dev/null || { echo "FAILED $app: session windowserver exited"; exit 1; }
    if ((elapsed >= next_sample)); then
        startup_budget "$app" 1
        next_sample=$((elapsed + 1000000))
    fi
    if ((elapsed >= deadline * 1000000)); then
        echo "FAILED $app: no window within ${deadline}s"
        kill -TERM "$host_pid" 2>/dev/null || true
        exit 1
    fi
    sleep .25
done
