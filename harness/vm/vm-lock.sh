#!/usr/bin/env bash
# Sourced by the scripts that change the Debian VM (vm-test.sh, vm-stage.sh, vm-deploy.sh, vm-bootstrap.sh, vm-run.sh,
# vm-stage-dsmos-key.sh and vm-down.sh): the lock that lets only one of them use it at a time, from any worktree.
#   vm_lock WHAT               take it, saying that WHAT (a command) has it. If it is taken: say by whom and return 1, or first
#                              wait up to SUGARPLUM_HARNESS_VM_LOCK_WAIT seconds. Returns 2 if it cannot be locked for another
#                              reason, for example because ssh does not reach the VM.
#                              Does nothing in a script started by one that has it. $vm_lock_waited is 1 if it had to wait.
#   vm_locked_command COMMAND  print the ssh command that runs COMMAND as the run of this lock: it ends with the lock, and does
#                              not start without it
#   vm_run_locked COMMAND      run that. Fails if the lock was lost meanwhile. Not for a pipeline (see below).
#   vm_lock_held               fail, and say so, if the connection that holds the lock is gone
#   vm_unlock                  release it and wait until it is free. The caller runs it in its EXIT trap.
#
# The lock is a flock on the VM, held by vm-lock-holder.sh over an ssh connection of its own. That ends when nobody holds the
# pipe to it (file descriptor 9) open any more, so the lock is free after any end of the caller, SIGKILL included. The copies to
# the VM inherit the pipe on purpose: one that outlives the caller keeps the lock until it is done. What can run for long (the
# test's ssh, the thermal sampler, the builds) must not: start it with `9>&-`.
# Needs $here (harness/vm) and vm-env.sh sourced with the VM selected.
# shellcheck disable=SC2154,SC2034

vm_lock_wait=${SUGARPLUM_HARNESS_VM_LOCK_WAIT:-0}
[[ $vm_lock_wait =~ ^[0-9]{1,8}$ ]] || vm_die "SUGARPLUM_HARNESS_VM_LOCK_WAIT must be a whole number of seconds, not '$vm_lock_wait'"
vm_lock_wait=$((10#$vm_lock_wait))
vm_lock_kill_after=${SUGARPLUM_HARNESS_VM_LOCK_KILL_AFTER:-60}
vm_lock_pid=
vm_lock_waited=0

# The agent that changes this worktree (its own session's entry in .agent-lock, else every live one), or the user.
vm_lock_agent() {
    local agent
    agent=$(cd "$vm_root" && bash scripts/agent-lock.sh check 2>/dev/null |
        sed -nE -e '/^this agent: /{s/^this agent: agent=(.*) id=[^ ]* pid=.*/\1/p;q;}' -e 's/^LIVE: agent=(.*) id=[^ ]* pid=.*/\1/p' |
        paste -sd'/' -) || true
    printf '%s' "${agent:-${USER:-unknown}}"
}

vm_lock() { # WHAT
    local dir line who token status=0
    [[ -z ${SUGARPLUM_HARNESS_VM_LOCK_TOKEN:-} ]] || return 0
    token=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
    who=$(printf 'agent=%s\nbranch=%s\ncommand=%s' "$(vm_lock_agent | LC_ALL=C tr '[:cntrl:]' ' ')" \
        "$(git -C "$vm_root" branch --show-current 2>/dev/null)" "$(printf '%.200s' "$1" | LC_ALL=C tr '[:cntrl:]' ' ')" | tr '\n' '\t')
    dir=$(mktemp -d) && mkfifo "$dir/in" "$dir/out" || return 2
    "$here/vm-ssh.sh" "$(cat "$here/vm-lock-holder.sh")" < "$dir/in" > "$dir/out" &
    vm_lock_pid=$!
    exec 9> "$dir/in" 8< "$dir/out"
    rm -rf "$dir"
    # In a subshell, because ssh may have failed already and SIGPIPE would end the script.
    (printf '%s %s %s\n%s\n' "$token" "$vm_lock_wait" "$vm_lock_kill_after" "$who" >&9) 2>/dev/null || true
    while IFS= read -r line <&8; do
        if [[ $line == LOCKED ]]; then
            export SUGARPLUM_HARNESS_VM_LOCK_TOKEN=$token
            return 0
        fi
        if [[ $line == Waiting* ]]; then vm_lock_waited=1; fi
        printf '%s\n' "$line" >&2
    done
    exec 9>&- 8<&-
    wait "$vm_lock_pid" || status=$?
    vm_lock_pid=
    if ((status == 75)); then
        echo 'Nothing was changed. SUGARPLUM_HARNESS_VM_LOCK_WAIT=SECONDS waits for it.' >&2
        return 1
    fi
    echo "Could not lock the VM over ssh (is it running? just vm-up)" >&2
    return 2
}

# The run's output goes through two `tee`s that outlive the connection. Without them the first line that a cleanup prints after
# the connection is cut would end it (SIGPIPE). -p: read on when nobody takes the output any more.
vm_locked_command() { # COMMAND
    printf 'export SUGARPLUM_HARNESS_VM_LOCK_TOKEN=%s\n' "$SUGARPLUM_HARNESS_VM_LOCK_TOKEN"
    cat <<'SH'
lock=$HOME/.sugarplum-vm.lock
stat=$(cat /proc/$$/stat)
set -- ${stat##*) }
echo "$$ ${20}" > "$lock.run.$SUGARPLUM_HARNESS_VM_LOCK_TOKEN" || exit 1
read -r token _ < "$lock"
if [ "$token" != "$SUGARPLUM_HARNESS_VM_LOCK_TOKEN" ]; then
    rm -f "$lock.run.$SUGARPLUM_HARNESS_VM_LOCK_TOKEN"
    echo 'The lock on the VM is not ours any more, so this does not start' >&2
    exit 1
fi
set --
exec > >(trap '' HUP INT TERM; exec tee -p /dev/null) 2> >(trap '' HUP INT TERM; exec tee -p /dev/null >&2)
SH
    printf '%s\n' "$1"
}

vm_lock_held() {
    [[ -z $vm_lock_pid ]] || kill -0 "$vm_lock_pid" 2>/dev/null ||
        { echo 'The connection that holds the lock on the VM is gone, which ends the run' >&2; return 1; }
}

vm_run_locked() { # COMMAND
    local status=0
    "$here/vm-ssh.sh" "$(vm_locked_command "$1")" 9>&- || status=$?
    vm_lock_held || return 1
    return "$status"
}

vm_unlock() {
    local line
    [[ -n $vm_lock_pid ]] || return 0
    vm_lock_pid=
    exec 9>&-
    # Its output ends when it has released the lock. Normally that is at once, or after some seconds if the VM has to go back to another
    # version. That can take 80 seconds without a word.
    while IFS= read -r -t "$((vm_lock_kill_after + 100))" line <&8; do printf '%s\n' "$line" >&2; done
    exec 8<&-
}
