#!/usr/bin/env bash
# `just vm-test window-buffer`: whether a program in Darling can map and write a sealed memfd that a Linux program made and
# sent over a socket, which is how WindowServer hands out window buffers (#229). Starts sugarplum-vm-window-buffer.py on Linux
# and stage/window-buffer-probe (harness/probes/window_buffer_probe.c) in Darling, in the `base` prefix of the memory-entry
# mode, with no cache or dyld overrides. Prints both ends' lines and a SUMMARY, and exits with 0 only if both passed and the
# stock dyld is unchanged. Logs: ~/sugarplum-work/logs/window-buffer-<timestamp>/.
set -Eeuo pipefail
work=$HOME/sugarplum-work; stage=$work/stage; probe=$stage/window-buffer-probe
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
export DPREFIX=$work/prefix-memory-entry
# shellcheck source=runtime/prefix.sh
source "$payload/runtime/prefix.sh"
# shellcheck source=harness/tests/sugarplum-vm-thermal.sh
source "$stage/sugarplum-vm-thermal.sh"
# shellcheck source=harness/tests/sugarplum-vm-binaries.sh
source "$stage/sugarplum-vm-binaries.sh"
run=$work/logs/window-buffer-$(date +%Y%m%d-%H%M%S); mkdir -p "$run"
exec > >(tee "$run/harness.log") 2>&1
thermal_note start
fail() { echo "SUMMARY FAIL $* logs=$run"; exit 1; }
aqua_prefix_ensure base "$DPREFIX" || fail "the prefix could not be assembled"
stock=/usr/local/libexec/darling/usr/lib/dyld; prior=$(stat -c '%y' "$stock")
socket_dir=$(mktemp -d /tmp/sugarplum-window-buffer.XXXXXX)
host_pid=
cleanup() {
  if [[ -n $host_pid ]]; then kill "$host_pid" 2>/dev/null || true; fi
  timeout -k 2 10 darling shutdown </dev/null >/dev/null 2>&1 || true
  rm -f "$socket_dir/socket"
  rmdir "$socket_dir" || true
}
trap cleanup EXIT
logs=$run aqua_check_binaries '' "$DPREFIX" || fail "stale binaries (binaries.txt)"
[[ -x $probe ]] || fail "missing $probe (run it through just vm-test)"
timeout -k 2 10 darling shutdown </dev/null >/dev/null 2>&1 || true
if ! timeout -k 3 30 darling shell uname -a </dev/null > "$run/darling-boot.log" 2>&1; then
  tail -n 10 "$run/darling-boot.log" || true
  fail "darling did not boot (darling-boot.log)"
fi
python3 -I "$stage/sugarplum-vm-window-buffer.py" "$socket_dir/socket" > "$run/host.log" 2>&1 &
host_pid=$!
for _ in $(seq 50); do [[ -S $socket_dir/socket ]] && break; sleep 0.1; done
probe_rc=0; host_rc=0
timeout -k 3 60 darling shell "/Volumes/SystemRoot$probe" "/Volumes/SystemRoot$socket_dir/socket" \
  </dev/null > "$run/probe.log" 2>&1 || probe_rc=$?
wait "$host_pid" || host_rc=$?
host_pid=
cat "$run/probe.log" "$run/host.log"
after=$(stat -c '%y' "$stock")
dyld=unchanged; [[ $prior == "$after" ]] || dyld=CHANGED
ok=PASS
if [[ $probe_rc != 0 || $host_rc != 0 || $dyld != unchanged ]] || ! grep -q '^RESULT PASS' "$run/probe.log"; then ok=FAIL; fi
thermal_note end
echo "SUMMARY $ok probe-rc=$probe_rc host-rc=$host_rc dyld=$dyld host_thermal=$thermal_state logs=$run"
[[ $ok == PASS ]]
