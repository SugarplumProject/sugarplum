#!/bin/bash
# Mac side: runs scenario.sh in the Big Sur reference VM and brings the output back. The normal way to run scenarios.
#
#   harness/macos-probe/remote-scenario.sh [--name NAME] [scenario.sh options] SCENARIO...
#
# 1. harness/vm/vm-input.sh --vm bigsur unlock (a no-op when the screen is not locked).
# 2. ssh into the guest and run ~/sugarplum-probe/scenario.sh --out ~/sugarplum-probe/scenarios/<NAME or time> with the
#    given options. The sudo password (SUGARPLUM_HARNESS_BIGSUR_VM_PASSWORD from the environment or .env) goes over
#    ssh's stdin into a `read`, not onto any command line. When scenario.sh exits 3 (screen locked, from reset.sh) it
#    unlocks and retries once.
#    While it runs, each line `HOST-INPUT wheel X,Y TURN...` or `HOST-INPUT pointer STEP...` of its output is a request
#    (scenarios scroll-wheel, minimize, tile-window and drag-window): run
#    harness/vm/vm-input.sh --vm bigsur with those arguments and write `done` and its output, or `failed`, to
#    host-input-reply in the output directory. Any other request is refused, which fails the scenario.
# 3. scp -r the output directory to logs/vm/bigsur/scenarios-<date>/<NAME>/ (also after a failure) and print that path.
# Exit status: scenario.sh's (or the unlock's). Deploy the probe first (harness/macos-probe/deploy.sh --vm bigsur).
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
project_root=$(cd "$here/../.." && pwd)
vmdir="$project_root/harness/vm"
name=""
if [[ ${1:-} == --name ]]; then
    name=${2:?--name needs a value}
    shift 2
fi
[[ $# -gt 0 ]] || { echo "usage: remote-scenario.sh [--name NAME] [scenario.sh options] SCENARIO..." >&2; exit 2; }
name=${name:-$(date +%Y%m%d-%H%M%S)}
[[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "remote-scenario.sh: --name may only contain letters, digits, . _ -" >&2; exit 2; }

here_vm=$vmdir
# shellcheck disable=SC1091
here=$here_vm . "$vmdir/vm-env.sh"
vm_select bigsur
vm_load
password=$VM_PASSWORD

quoted=""
for a in "$@"; do quoted+=" $(printf '%q' "$a")"; done
remote_out="sugarplum-probe/scenarios/$name"
# the password arrives on stdin (first line); stdin is then closed for the scenario's own processes
remote_cmd="bash -c 'IFS= read -r SUGARPLUM_HARNESS_SUDO_PASSWORD; export SUGARPLUM_HARNESS_SUDO_PASSWORD; exec </dev/null; cd ~/sugarplum-probe && ./scenario.sh --out \"\$HOME/$remote_out\" \"\$@\"' _$quoted"

# host_input REQUEST: does one HOST-INPUT request and answers it in the guest. Never reads stdin (the scenario's output).
host_input_pattern='^wheel [0-9]{1,4},[0-9]{1,4}( (up|down|left|right)(\*[1-9][0-9]?)?(@[0-9]{1,4})?)+$'
host_pointer_pattern='^pointer( ([0-9]{1,4},[0-9]{1,4}(@[0-9]{1,5})?|down|up|wait@[0-9]{1,5}|[+-][a-z0-9_]{1,16}))+$'
host_input() {
    local request=$1 answer=failed output="" args
    if [[ $request =~ $host_input_pattern || $request =~ $host_pointer_pattern ]]; then
        read -r -a args <<<"$request"
        if output=$("$vmdir/vm-input.sh" --vm bigsur "${args[@]}" </dev/null); then answer="done"; fi
        [[ -z $output ]] || printf '%s\n' "$output"
    else
        echo "remote-scenario.sh: refused HOST-INPUT request: $request" >&2
    fi
    # renamed into place, so that the scenario never reads half an answer
    printf '%s\n' "$answer" ${output:+"$output"} |
        "$vmdir/vm-ssh.sh" --vm bigsur "cat >$remote_out/host-input-reply.new && mv $remote_out/host-input-reply.new $remote_out/host-input-reply" ||
        echo "remote-scenario.sh: could not answer the HOST-INPUT request" >&2
}
relay_output() {   # prints the scenario's output line by line and acts on its HOST-INPUT lines
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        printf '%s\n' "$line"
        if [[ $line == "HOST-INPUT "* ]]; then host_input "${line#HOST-INPUT }"; fi
    done
}
run_remote() {   # returns the status of ssh, which is scenario.sh's
    printf '%s\n' "$password" | "$vmdir/vm-ssh.sh" --vm bigsur "$remote_cmd" | relay_output
    return "${PIPESTATUS[1]}"
}

echo "remote-scenario.sh: unlock"
"$vmdir/vm-input.sh" --vm bigsur unlock
rc=0
run_remote || rc=$?
if [[ $rc -eq 3 ]]; then
    echo "remote-scenario.sh: the screen was locked; unlocking and retrying once"
    "$vmdir/vm-input.sh" --vm bigsur unlock
    rc=0
    run_remote || rc=$?
fi

dest="$project_root/logs/vm/bigsur/scenarios-$(date +%Y%m%d)"
mkdir -p "$dest"
echo "remote-scenario.sh: copying the output"
if "$vmdir/vm-scp.sh" --vm bigsur -r "vm:$remote_out" "$dest/"; then
    echo "remote-scenario.sh: output in $dest/$name"
else
    echo "remote-scenario.sh: could not copy vm:$remote_out" >&2
    [[ $rc -ne 0 ]] || rc=1
fi
exit "$rc"
