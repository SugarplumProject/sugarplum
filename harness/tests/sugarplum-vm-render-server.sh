#!/usr/bin/env bash
# `just vm-test render-server`: whether the CoreAnimation render server in Big Sur's QuartzCore runs in Darling and draws what
# another process commits, on the CPU, into memory of ours (#252). Runs stage/render-server-probe
# (harness/probes/render_server_probe.m) with the Big Sur cache and images, in the prefix of the memory-entry mode. The probe
# draws into plain memory and into a sealed memfd from sugarplum-vm-render-server.py on Linux, which checks the pixels too.
# Needs no compositor and no Mach relay: the probe registers com.apple.CARenderServer itself, and its app connects to that
# without asking WindowServer. Prints both ends' lines and a SUMMARY, and exits with 0 only if both passed and the dyld of the
# image is unchanged. Logs: ~/sugarplum-work/logs/render-server-<timestamp>/ (probe-stderr.log has QuartzCore's own messages).
set -Eeuo pipefail
work=$HOME/sugarplum-work; stage=$work/stage; probe=$stage/render-server-probe
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
# shellcheck source=harness/tests/sugarplum-vm-thermal.sh
source "$stage/sugarplum-vm-thermal.sh"
# shellcheck source=harness/tests/sugarplum-vm-binaries.sh
source "$stage/sugarplum-vm-binaries.sh"
# shellcheck source=runtime/skylight.sh
source "$payload/runtime/skylight.sh"
run=$work/logs/render-server-$(date +%Y%m%d-%H%M%S); mkdir -p "$run"
exec > >(tee "$run/harness.log") 2>&1
thermal_note start
fail() { echo "SUMMARY FAIL $* logs=$run"; exit 1; }
harness_prefix memory || fail "the prefix is not ready"
stock=$SUGARPLUM_RUNTIME_DARLING_ROOT/usr/lib/dyld; prior=$(stat -c '%y' "$stock")
socket_dir=$(mktemp -d /tmp/sugarplum-render-server.XXXXXX)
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
if ! timeout -k 3 30 darling shell uname -a </dev/null > "$run/darling-boot.log" 2>&1; then
  tail -n 10 "$run/darling-boot.log" || true
  fail "darling did not boot (darling-boot.log)"
fi
python3 -I "$stage/sugarplum-vm-render-server.py" "$socket_dir/socket" > "$run/host.log" 2>&1 &
host_pid=$!
for _ in $(seq 50); do [[ -S $socket_dir/socket ]] && break; sleep 0.1; done
images=$(paste -sd: "$payload/images/calculator-boundary-selection.txt"):$apple_skylight
probe_rc=0; host_rc=0
# The probe gives up by itself after 50 seconds and says in which step.
timeout -k 3 60 darling shell /usr/bin/env DYLD_SHARED_REGION=private "DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
  "DARLING_DYLD_CACHE_PROBE_IMAGE=$images" OBJC_DISABLE_PREOPTIMIZATION=YES DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib \
  "/Volumes/SystemRoot$probe" --socket "/Volumes/SystemRoot$socket_dir/socket" \
  </dev/null > "$run/probe.log" 2> "$run/probe-stderr.log" || probe_rc=$?
# The Linux end stops when the probe hangs up, but still waits if the probe never got as far as connecting.
for _ in $(seq 20); do kill -0 "$host_pid" 2>/dev/null || break; sleep 0.1; done
kill "$host_pid" 2>/dev/null || true
wait "$host_pid" || host_rc=$?
host_pid=
cat "$run/probe.log" "$run/host.log"
echo "--- probe-stderr.log, last lines"
tail -n 40 "$run/probe-stderr.log"
after=$(stat -c '%y' "$stock")
dyld=unchanged; [[ $prior == "$after" ]] || dyld=CHANGED
echo "Stock dyld mtime: $dyld ($after)"
ok=PASS
if [[ $probe_rc != 0 || $host_rc != 0 || $dyld != unchanged ]] || ! grep -q '^RESULT PASS' "$run/probe.log"; then ok=FAIL; fi
thermal_note end
echo "SUMMARY $ok probe-rc=$probe_rc host-rc=$host_rc dyld=$dyld host_thermal=$thermal_state logs=$run"
[[ $ok == PASS ]]
