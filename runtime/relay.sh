#!/usr/bin/env bash
# Sourced: installs the Mach relay as a LaunchDaemon in a prefix and waits until it serves.
# relay_install PREFIX SOCKET LOGFILE [IMAGES]  installs the relay and its job plist. SOCKET and LOGFILE are host paths (the job
#                                       sees them under /Volumes/SystemRoot).
#                                       With IMAGES (colon-separated) the relay gets those from the Big Sur cache, as
#                                       the apps do: it loads LaunchServices to report the front app, which must be the one
#                                       that talks to Apple's launchservicesd. Without IMAGES it would load Darling's own
# relay_wait LOGFILE [TRIES]            waits for the relay's `serving a service port` line (0.3 s per try)
# relay_remove PREFIX                   removes the job plist again. Whoever installed it calls it on every exit path, so that no
#                                       later boot of the prefix loads a job that points at a dead socket
# relay_uninstall PREFIX                relay_remove, and the binary and wrapper too, so that no copy of an older build stays
# relay_errlog                          the job's stderr path inside the prefix
# Boot Darling (any `darling shell`) after the compositor is up: launchd loads the job then.
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
relay_errlog=/var/log/sugarplum-mach-relay.stderr
# The job's plist, relative to a prefix.
relay_plist=System/Library/LaunchDaemons/org.sugarplum.mach-relay.plist

relay_install() {
    local prefix=$1 sock=$2 log=$3 images=${4:-} relay=/usr/local/libexec/sugarplum-mach-relay
    local program=("$relay")
    mkdir -p "$prefix/usr/local/libexec" "$prefix/System/Library/LaunchDaemons" "$prefix/var/log"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/bin/sugarplum-mach-relay" "$prefix$relay"
    rm -f "$prefix$relay_errlog" "$log"
    if [[ -n $images ]]; then
        # launchd drops an image list this long from a job, so a wrapper exports it (as for launchservicesd in
        # daemons.sh).
        printf '%s\n' \
            'export DYLD_SHARED_REGION=private' \
            "export DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
            "export DARLING_DYLD_CACHE_PROBE_IMAGE=$images" \
            'export OBJC_DISABLE_PREOPTIMIZATION=YES' \
            "exec $relay" > "$prefix$relay.sh"
        program=(/bin/bash "$relay.sh")
    fi
    python3 -I - "$prefix/$relay_plist" "$relay_errlog" \
        "/Volumes/SystemRoot$sock" "/Volumes/SystemRoot$log" "${program[@]}" <<'PY'
import plistlib, sys
target, errlog, sock, log, *program = sys.argv[1:]
job = {
    "Label": "org.sugarplum.mach-relay",
    "ProgramArguments": program,
    "RunAtLoad": True,
    "KeepAlive": False,
    "StandardOutPath": errlog,
    "StandardErrorPath": errlog,
    "EnvironmentVariables": {
        "SUGARPLUM_MACH_RELAY_SOCKET": sock,
        "SUGARPLUM_MACH_RELAY_LOG_FILE": log,
        "SUGARPLUM_LOG": "info,sugarplum_mach_relay=debug",
    },
    "MachServices": {"com.apple.windowserver.active": True},
}
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
    chmod 644 "$prefix/$relay_plist"
}

relay_wait() {
    local log=$1 tries=${2:-100} i
    for ((i = 0; i < tries; i++)); do
        if grep -q 'serving a service port' "$log" 2>/dev/null; then return 0; fi
        sleep .3
    done
    return 1
}

relay_remove() {
    rm -f "$1/$relay_plist"
}

relay_uninstall() {
    relay_remove "$1"
    rm -f "$1/usr/local/libexec/sugarplum-mach-relay" "$1/usr/local/libexec/sugarplum-mach-relay.sh"
}
