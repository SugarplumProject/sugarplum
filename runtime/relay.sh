#!/usr/bin/env bash
# Sourced: installs the job of the Mach relay in a prefix and waits until it serves. The relay itself and its wrapper are in the
# system image.
# relay_install PREFIX SOCKET LOGFILE   writes the job. SOCKET and LOGFILE are host paths (the job sees them under
#                                       /Volumes/SystemRoot). SUGARPLUM_RUNTIME_RELAY_DEBUG=1 has the relay log each message,
#                                       which makes every message slower
# relay_wait LOGFILE [TRIES]            waits for the relay's `serving a service port` line (0.3 s per try)
# relay_program PREFIX                  the program as the host's kernel names it, for --mach-relay: WindowServer takes the messages of
#                                       the relay from no other. As render_server_program (render-server.sh), it needs the prefix
# relay_remove PREFIX                   removes the job again. Whoever installed it calls it on every exit path, so that no
#                                       later boot of the prefix loads a job that points at a dead socket
# relay_errlog                          the job's stderr path inside the prefix
# Boot Darling (any `darling shell`) after the compositor is up: launchd loads the job then.
relay_errlog=/var/log/sugarplum-mach-relay.stderr
# The job's plist, relative to a prefix.
relay_plist=System/Library/LaunchDaemons/org.sugarplum.mach-relay.plist

relay_install() {
    local prefix=$1 sock=$2 log=$3 filter=info
    if [[ ${SUGARPLUM_RUNTIME_RELAY_DEBUG:-0} == 1 ]]; then filter=info,sugarplum_mach_relay=debug; fi
    mkdir -p "$prefix/${relay_plist%/*}" "$prefix/var/log"
    rm -f "$prefix$relay_errlog" "$log"
    python3 -I - "$prefix/$relay_plist" "$relay_errlog" "/Volumes/SystemRoot$sock" "/Volumes/SystemRoot$log" "$filter" <<'PY'
import plistlib, sys
target, errlog, sock, log, log_filter = sys.argv[1:]
job = {
    "Label": "org.sugarplum.mach-relay",
    "ProgramArguments": ["/bin/bash", "/usr/local/libexec/sugarplum-mach-relay.sh"],
    "RunAtLoad": True,
    "KeepAlive": False,
    "StandardOutPath": errlog,
    "StandardErrorPath": errlog,
    "EnvironmentVariables": {
        "SUGARPLUM_MACH_RELAY_SOCKET": sock,
        "SUGARPLUM_MACH_RELAY_LOG_FILE": log,
        "SUGARPLUM_LOG": log_filter,
    },
    "MachServices": {"com.apple.windowserver.active": True},
}
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
    chmod 644 "$prefix/$relay_plist"
}

relay_program() {
    local prefix
    # The kernel's name has no links in it. The path in the prefix has none.
    prefix=$(realpath "$1") || return 1
    printf '%s/usr/local/libexec/sugarplum-mach-relay\n' "$prefix"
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
