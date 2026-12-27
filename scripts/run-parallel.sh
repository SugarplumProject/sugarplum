#!/usr/bin/env bash
# run-parallel.sh COMMAND...: run these commands, each one argument, at most four at a time. It prints a line for each with its
# seconds, and the output of those that fail. All of them run, and it exits 1 if any failed. Needs Bash 5.1 (the dev shell).
set -euo pipefail
[[ $# -gt 0 ]] || { echo "Usage: $0 COMMAND..." >&2; exit 2; }
dir=$(mktemp -d)
stop() {
    local group
    trap '' HUP INT TERM
    for group in $(jobs -p); do kill -- "-$group" 2>/dev/null || true; done
    wait
    rm -rf "$dir"
}
trap stop EXIT
trap 'exit 130' HUP INT TERM
# Each command gets a process group of its own, so that stop() also reaches the processes it started.
set -m

commands=("$@")
declare -A running=() # process id -> index in commands
started=()
failed=0
finish_one() {
    local pid i status=0 result=ok
    wait -n -p pid "${!running[@]}" || status=$?
    i=${running[$pid]}
    [[ $status -eq 0 ]] || result=FAILED
    printf '%4d s  %-6s  %s\n' $((SECONDS - started[i])) "$result" "${commands[i]}"
    if [[ $status -ne 0 ]]; then
        failed=$((failed + 1))
        cat "$dir/$i"
    fi
    unset "running[$pid]"
}
for i in "${!commands[@]}"; do
    [[ ${#running[@]} -lt 4 ]] || finish_one
    started[i]=$SECONDS
    bash -c "${commands[i]}" > "$dir/$i" 2>&1 < /dev/null &
    running[$!]=$i
done
while [[ ${#running[@]} -gt 0 ]]; do finish_one; done
if [[ $failed -ne 0 ]]; then echo "$failed of $# commands failed" >&2; exit 1; fi
