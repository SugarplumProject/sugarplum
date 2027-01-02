#!/usr/bin/env bash
# What a Mach message costs on Darling, without AppKit. Runs stage/mach-latency-probe (harness/probes/mach_latency_probe.c) in
# prefix-memory with a compositor that has no windows, and prints its LATENCY lines: messages between two processes, which use neither
# our relay nor our server, then a question to our server through the relay. The question is asked once with the server's log at
# debug, as in the other runs, and once at info. perf-<level>.txt has the system calls of the relay and the server during 200 more.
# It judges no times. Exit 0 if every run ended with `RESULT ok` and the mtime of the image's dyld did not change. Runs on the VM
# from ~/sugarplum-work/stage (`just vm-test mach-latency`). Logs: ~/sugarplum-work/logs/mach-latency-<timestamp>/.
set -Eeuo pipefail
work=$HOME/sugarplum-work; stage=$work/stage; probe=$stage/mach-latency-probe
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
# shellcheck source=harness/tests/sugarplum-vm-thermal.sh
source "$stage/sugarplum-vm-thermal.sh"
# shellcheck source=harness/tests/sugarplum-vm-binaries.sh
source "$stage/sugarplum-vm-binaries.sh"
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$stage/sugarplum-vm-relay.sh"
XDG_RUNTIME_DIR=/run/user/$(id -u)
export XDG_RUNTIME_DIR WAYLAND_DISPLAY=wayland-0 WINIT_UNIX_BACKEND=wayland SUDO_ASKPASS=$stage/vm-askpass.sh
unset DISPLAY
logs=$work/logs/mach-latency-$(date +%Y%m%d-%H%M%S); mkdir -p "$logs"
exec > >(tee "$logs/harness.log") 2>&1
# shellcheck source=harness/tests/sugarplum-vm-backend.sh
source "$stage/sugarplum-vm-backend.sh"
thermal_note start
fail() { echo "SUMMARY FAIL $* logs=$logs"; exit 1; }
harness_prefix memory || fail "the prefix is not ready"
stock=$SUGARPLUM_RUNTIME_DARLING_ROOT/usr/lib/dyld; prior=$(stat -c '%y' "$stock")
sock=$(mktemp -d /tmp/aqua-latency-vm.XXXXXX)/windowserver.sock
ws_pid=
stop_session() {
  timeout -k 2 10 darling shutdown </dev/null >/dev/null 2>&1 || true
  if [[ -n $ws_pid ]]; then
    aqua_backend_restore || true
    kill -TERM "$ws_pid" 2>/dev/null || true
    wait "$ws_pid" 2>/dev/null || true
  fi
  ws_pid=
}
cleanup() {
  stop_session
  relay_remove "$DPREFIX"
  rm -f "$sock"
  rmdir "${sock%/*}"
}
trap cleanup EXIT
stop_session
[[ -x $probe ]] || fail "missing $probe (run it through just vm-test)"

start() { # LEVEL: the server with this log level, then Darling with the relay
  relay_install "$DPREFIX" "$sock" "$logs/mach-relay-$1.log"
  relay_program=$(relay_program "$DPREFIX")
  aqua_backend_enter "$logs/compositor.pid"
  SUGARPLUM_WINDOWSERVER_LOG_FILE="$logs/windowserver-$1.log" \
    SUGARPLUM_LOG="info,sugarplum_windowserver=$1,sugarplum_windowserver_base=$1" \
    aqua_backend_exec "$SUGARPLUM_HARNESS_WINDOWSERVER_BIN" --socket "$sock" --width 1280 --height 800 --mach-relay "$relay_program" > "$logs/wayland-$1.log" 2>&1 &
  ws_pid=$!
  echo "$ws_pid" > "$logs/compositor.pid"
  for ((i = 0; i < 75; i++)); do
    if grep -q "$(aqua_backend_started_pattern)" "$logs/wayland-$1.log"; then break; fi
    sleep .2
  done
  [[ -S $sock ]] || fail "the compositor did not start (wayland-$1.log)"
  timeout -k 3 30 darling shell uname -a </dev/null > "$logs/darling-boot-$1.log" 2>&1 || fail "darling did not boot (darling-boot-$1.log)"
  relay_wait "$logs/mach-relay-$1.log" || fail "the relay did not start (mach-relay-$1.log)"
  sleep 3 # launchd starts its other jobs
}
run_probe() { # LOG [ARGUMENT...]
  local log=$logs/$1
  shift
  timeout -k 3 90 darling shell "/Volumes/SystemRoot$probe" "$@" </dev/null 2>&1 | tee "$log" || true
  grep -q '^RESULT ok' "$log" || fail "a run did not finish (${log##*/})"
}

for level in debug info; do
  start "$level"
  if [[ $level == debug ]]; then
    aqua_check_binaries "$ws_pid" "$DPREFIX" || fail "stale binaries (binaries.txt)"
    run_probe bare.log
    echo "WITH A PAUSE OF 1 ms"
    run_probe bare-pause.log --pause 1000 1000
  fi
  echo "SERVER LOG $level load=$(cut -d' ' -f1 /proc/loadavg)"
  for i in 1 2 3; do run_probe "ask-$level-$i.log" --ask 3000; done
  echo "WITH A PAUSE OF 1 ms"
  for i in 1 2; do run_probe "ask-$level-pause-$i.log" --pause 1000 --ask 1500; done
  relay_pid=$(pgrep -u "$(id -u)" -f '^[^ ]*sugarplum-mach-relay( |$)' | tail -1 || true)
  if [[ -n $relay_pid ]]; then
    sudo -A timeout -s INT 6 perf trace -T -p "$ws_pid,$relay_pid" -o "$logs/perf-$level.txt" </dev/null >/dev/null 2>&1 &
    tracing=$!
    sleep 2
    run_probe "ask-$level-traced.log" --ask 200 > /dev/null
    wait "$tracing" || true
  else
    echo "no process of the relay to trace"
  fi
  stop_session
done
after=$(stat -c '%y' "$stock")
echo "Stock dyld mtime before=$prior after=$after"
[[ $prior == "$after" ]] || fail "the image's dyld changed"
thermal_note end
echo "SUMMARY PASS host_thermal=$thermal_state logs=$logs"
