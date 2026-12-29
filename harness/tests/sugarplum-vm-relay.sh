#!/usr/bin/env bash
# Sourced by the runners that use the Mach relay: runtime/relay.sh, which installs it in a prefix, and what reads the logs of
# such a run. The caller supplies $payload.
# relay_probe_ids PROBE_LOG             prints `CID PID` from the client probe's `PROBE cid=` and `PROBE pid ... expected=` lines
# relay_server_connected WSLOG CID PID  prints the server's `Mach connection` line that names both this cid and this pid
# relay_server_disconnected WSLOG CID PID  prints the server's `window released at disconnect` line (logged when any
#                                       connection goes) for this cid and pid that comes after the connection line
# relay_sides WSLOG CALCULATOR_PID TEXTEDIT_PID  prints `SIDES calculator=mach|none textedit=mach|none`, and fails unless each
#                                       pid has a `Mach connection` line with its app's bundle id
# shellcheck disable=SC2154
# shellcheck source=runtime/relay.sh
source "$payload/runtime/relay.sh"

relay_probe_ids() {
    local cid pid
    cid=$(sed -n 's/^PROBE cid=\([0-9][0-9]*\)$/\1/p' "$1" | head -1)
    pid=$(sed -n 's/^PROBE pid rc=.* expected=\([0-9][0-9]*\).*/\1/p' "$1" | head -1)
    [[ -n $cid && -n $pid ]] || return 1
    printf '%s %s\n' "$cid" "$pid"
}

# The first line of LOG, as `LINENO:TEXT`, with the message and the exact tokens cid=CID and pid=PID. (tracing writes the
# message first and the fields after it, so a token is a whole word: pid=12 does not match pid=123.)
relay_server_line() {
    local log=$1 message=$2 cid=$3 pid=$4
    grep -nF -- "$message" "$log" 2>/dev/null | grep -E -- "[ ]cid=$cid([ ]|$)" | grep -E -- "[ ]pid=$pid([ ]|$)" | head -1
}

relay_server_connected() {
    local line
    line=$(relay_server_line "$1" 'Mach connection' "$2" "$3")
    [[ -n $line ]] || return 1
    printf '%s\n' "${line#*:}"
}

relay_server_disconnected() {
    local connected disconnected
    connected=$(relay_server_line "$1" 'Mach connection' "$2" "$3")
    disconnected=$(relay_server_line "$1" 'window released at disconnect' "$2" "$3")
    [[ -n $connected && -n $disconnected ]] || return 1
    ((${disconnected%%:*} > ${connected%%:*})) || return 1
    printf '%s\n' "${disconnected#*:}"
}

relay_sides() {
    local log=$1 lines calculator=none textedit=none
    [[ -n $2 && -n $3 ]] || return 1
    lines=$(grep -F 'Mach connection' "$log" 2>/dev/null) || true
    if grep -E -- "[ ]pid=$2([ ]|$)" <<< "$lines" | grep -E '[ ]bundle=com\.apple\.calculator([ ]|$)' > /dev/null; then calculator=mach; fi
    if grep -E -- "[ ]pid=$3([ ]|$)" <<< "$lines" | grep -E '[ ]bundle=com\.apple\.textedit([ ]|$)' > /dev/null; then textedit=mach; fi
    echo "SIDES calculator=$calculator textedit=$textedit"
    [[ $calculator == mach && $textedit == mach ]]
}
