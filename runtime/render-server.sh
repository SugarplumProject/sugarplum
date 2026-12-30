#!/usr/bin/env bash
# Sourced: installs the job of the render server in a prefix and waits until it serves. It hosts Apple's CoreAnimation render server,
# which draws the windows of all apps. The program and its wrapper are in the system image. launchd starts it once, as the relay: an app
# connects to it once, so another one would not have the layers of the apps that are open. When it stops, WindowServer ends the
# session, with the exit status 4.
# WindowServer takes no other program for it than the one that --render-server names, so it gets what render_server_program prints.
# render_server_install PREFIX SOCKET LOGFILE   writes the job. SOCKET and LOGFILE are host paths (the job sees them under
#                                               /Volumes/SystemRoot)
# render_server_wait LOGFILE [TRIES]            waits for the line `render server ready` (0.3 s per try)
# render_server_program PREFIX                  the program as the host's kernel names it, for --render-server. The prefix has to be
#                                               there already. The program itself is not there for the host: it is in the
#                                               overlay that only Darling mounts
# render_server_remove PREFIX                   removes the job again. Whoever installed it calls it on every exit path, as with
#                                               relay_remove
# render_server_errlog                          the job's stderr path inside the prefix, with QuartzCore's own messages
# Boot Darling after the compositor is up, as for the relay (relay.sh).
render_server_errlog=/var/log/sugarplum-render-server.stderr
# The job's plist, relative to a prefix.
render_server_plist=System/Library/LaunchDaemons/org.sugarplum.render-server.plist

render_server_install() {
    local prefix=$1 sock=$2 log=$3
    mkdir -p "$prefix/${render_server_plist%/*}" "$prefix/var/log"
    rm -f "$prefix$render_server_errlog" "$log"
    python3 -I - "$prefix/$render_server_plist" "$render_server_errlog" "/Volumes/SystemRoot$sock" "/Volumes/SystemRoot$log" <<'PY'
import plistlib, sys
target, errlog, sock, log = sys.argv[1:]
job = {
    "Label": "org.sugarplum.render-server",
    "ProgramArguments": ["/bin/bash", "/usr/local/libexec/sugarplum-render-server.sh"],
    "RunAtLoad": True,
    "KeepAlive": False,
    "StandardOutPath": errlog,
    "StandardErrorPath": errlog,
    "EnvironmentVariables": {
        "SUGARPLUM_RENDER_SERVER_SOCKET": sock,
        "SUGARPLUM_RENDER_SERVER_LOG_FILE": log,
        "SUGARPLUM_LOG": "info,sugarplum_render_server=debug,sugarplum_presenter=debug",
    },
    # launchd has the name from the start, so an app that is early waits for the server.
    "MachServices": {"com.apple.CARenderServer": True},
}
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
    chmod 644 "$prefix/$render_server_plist"
}

render_server_program() {
    local prefix
    # The kernel's name has no links in it. The path in the prefix has none.
    prefix=$(realpath "$1") || return 1
    printf '%s/usr/local/libexec/sugarplum-render-server\n' "$prefix"
}

render_server_wait() {
    local log=$1 tries=${2:-100} i
    for ((i = 0; i < tries; i++)); do
        if grep -q 'render server ready' "$log" 2>/dev/null; then return 0; fi
        sleep .3
    done
    return 1
}

render_server_remove() {
    rm -f "$1/$render_server_plist"
}
