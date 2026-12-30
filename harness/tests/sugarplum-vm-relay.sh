#!/usr/bin/env bash
# Sourced by the runners that use the Mach relay: runtime/relay.sh, which installs it in a prefix, and what reads the logs of
# such a run. The caller supplies $payload.
# relay_windows_released WSLOG PID      prints the server's `window released at disconnect` line for the connection of this pid. The
#                                       server logs one when any connection goes, so it must have the cid of the pid's `Mach
#                                       connection` line, come after that, and count at least one window
# relay_sides WSLOG CALCULATOR_PID TEXTEDIT_PID  prints `SIDES calculator=mach|none textedit=mach|none`, and fails unless each
#                                       pid has a `Mach connection` line with its app's bundle id
# shellcheck disable=SC2154
# shellcheck source=runtime/relay.sh
source "$payload/runtime/relay.sh"

# tracing writes the message first and the fields after it, so a field is a whole word: pid=12 does not match pid=123.
relay_windows_released() {
    awk -v pid="pid=$2" '
        function has(field, i) { for (i = 1; i <= NF; i++) if ($i == field) return 1; return 0 }
        !has(pid) { next }
        / Mach connection / && cid == "" { for (i = 1; i <= NF; i++) if ($i ~ /^cid=[0-9]+$/) cid = $i; next }
        / window released at disconnect / && cid != "" && has(cid) && / windows=[1-9]/ { print; found = 1; exit }
        END { exit !found }' "$1" 2>/dev/null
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
