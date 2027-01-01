#!/usr/bin/env bash
# VM side of the lock on the Debian VM. vm-lock.sh sends this file as an ssh command, so it needs nothing on the VM. It takes
# the flock on ~/.sugarplum-vm.lock, prints LOCKED and keeps it until its stdin ends, which is when the script on the Mac ends
# in any way or the connection is cut. If the locked run is still alive then, it ends it before the lock is free. And it goes back to the
# version of Sugarplum that was chosen on the VM, if the run has installed a temporary one.
#   stdin: `TOKEN WAIT KILL_AFTER` (seconds), then a line that says who takes the lock (fields separated by tabs)
#   exit:  75 if the VM is in use (after it said by whom), 1 on another error
# While the lock is held, the lock file has one line: the token, then who has it. The token is `-` once the run may not start
# any more. The run registers its pid and start time in ~/.sugarplum-vm.lock.run.TOKEN (vm_locked_command in vm-lock.sh).
# What `ps` shows of this script must not look like a runner, so keep whole names of VM scripts out of this file.
set -u
trap '' HUP INT TERM PIPE
read -r token wait kill_after && IFS= read -r who || exit 1
umask 077
lock=$HOME/.sugarplum-vm.lock
run=$lock.run.$token
exec 8>>"$lock" || exit 1

# When process $1 started, in clock ticks since boot: pids are reused.
born() {
    local stat
    stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    # shellcheck disable=SC2086 # the fields after the command name, which can have spaces
    set -- ${stat##*) }
    echo "${20}"
}
# What has the lock, from the file. It is empty for a moment while it is rewritten.
holder() {
    local _ line=
    for _ in 1 2 3 4 5; do
        IFS= read -r line < "$lock"
        [[ -z $line ]] || break
        sleep .1
    done
    line=${line#*$'\t'}
    printf 'It is in use by %s' "${line//$'\t'/, }"
}
# Runners started without the lock, or left over. Not the garbage collector, which takes the lock itself when it deletes, and not
# the desktop session, which has scripts of the same names elsewhere.
# shellcheck disable=SC2009 # pgrep has no exclusions
runners() { ps -A -o pid=,args= | grep -E 'sugarplum-vm-[a-z-]+\.(sh|py)|stage/payload/runtime/(prefix|icons)\.sh' | grep -v 'sugarplum-vm-gc\.sh' | cut -c1-160; }

# An ssh command leads a session of its own, and what the run starts is in it, also what `timeout` puts into another process
# group. What has a session of its own (Darling's server, the watchdog) is up to the runner's cleanup.
# working: the pids of the run that are still at work. Not the zombies, and not `tee`: it carries the output of the cleanup, and
# ends by itself when nobody writes to it any more.
working() { ps -s "$pid" -o pid=,stat=,comm= | awk '$2 !~ /^Z/ && $3 != "tee" { print $1 }'; }
# Whether process $1 has the token of this lock in its environment, as everything has that the run started.
marked() { cat "/proc/$1/environ" 2>/dev/null | tr '\0' '\n' | grep -qx "SUGARPLUM_HARNESS_VM_LOCK_TOKEN=$token"; }
# Whether session $pid is the run's, and not one that got the same number later: its first process has the start time that the
# run wrote down, or, if that has ended, one of the others is marked.
ours() {
    local p
    [[ $(born "$pid") != "$start" ]] || return 0
    for p in $(working); do
        if marked "$p"; then return 0; fi
    done
    return 1
}
# Whether a watchdog of the run is still there (`setsid bash -c ... watchdog ...` in the DRM runners).
watched() {
    local p
    # shellcheck disable=SC2009
    for p in $(ps -A -o pid=,args= | grep ' watchdog ' | awk '{ print $1 }'); do
        if marked "$p"; then return 0; fi
    done
    return 1
}

# A test installs a temporary version, and the link `chosen` says which one to go back to. This is done after each run, and before the next
# one if the VM has crashed meanwhile. The staged script does it, if the tree that staged last has it. Whatever it does, the lock
# must be free soon: it gets a time limit, and nothing that it starts has the lock. Its output goes to a file, as the connection can be
# gone.
go_back() {
    local name=sugarplum-vm-back out=$lock.back
    local script=$HOME/sugarplum-work/stage/$name.sh
    if [[ ! -L /opt/sugarplum/chosen || ! -e $script ]]; then return 0; fi
    echo 'Going back to the version of Sugarplum that was chosen on the VM'
    if ! timeout -k 5 75 bash "$script" < /dev/null > "$out" 2>&1 8>&-; then
        cat "$out"
        # The limit ends the script, but not what root runs for it.
        echo 'ERROR: the way back from the temporary version of a test failed or took too long, see above. That version can still be in use, or the'
        echo 'way back is still going on. The next run tries this again. To do it yourself, run'
        echo '  sudo bash /opt/sugarplum/payload/runtime/install.sh back'
    fi
    rm -f "$out"
}

deadline=$((SECONDS + wait)) said=
while :; do
    flock -n 8
    case $? in
        0)
            rm -f "$lock".run.*
            who_now=$who$'\t'started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
            printf '%s\t%s\n' "$token" "$who_now" > "$lock" || exit 1
            busy=$(runners)
            [[ -n $busy ]] || break
            : > "$lock"
            flock -u 8
            busy="It is in use by a script that was started without the lock:"$'\n'$busy ;;
        1) busy=$(holder) ;;
        *) echo 'flock does not work on the VM'; exit 1 ;;
    esac
    if ((wait)) && [[ -z $said ]]; then
        printf 'Waiting up to %s s for the VM. %s\n' "$wait" "$busy"
        said=1
    fi
    if ((SECONDS >= deadline)); then
        printf 'The VM is not free. %s\n' "$busy"
        exit 75
    fi
    # A pause of a second that also notices when the Mac's side is gone.
    read -r -t 1 _
    (($? > 128)) || exit 1
done
go_back
echo LOCKED

while read -r _; do :; done

# The run writes its pid before it looks at the token. So either it is seen here, or it finds the token gone and does not start.
printf -- '-\t%s\tending\n' "$who_now" > "$lock"
pid='' start=''
[[ ! -e $run ]] || read -r pid start < "$run"
if [[ -n $start ]] && ours; then
    # TERM lets the runners' traps clean up.
    # shellcheck disable=SC2046 # a list of pids
    kill -TERM $(working) 2>/dev/null
    deadline=$((SECONDS + kill_after))
    while [[ -n $(working) ]]; do
        if ((SECONDS >= deadline)); then
            echo "The run on the VM did not end within $kill_after s and is killed"
            # shellcheck disable=SC2046
            kill -KILL $(ps -s "$pid" -o pid=) 2>/dev/null
            break
        fi
        sleep .2 8>&-
    done
fi
# A DRM runner that ended without its cleanup leaves that to its watchdog, which gives the screen back to KDE within seconds.
deadline=$((SECONDS + 15))
while watched && ((SECONDS < deadline)); do sleep .2 8>&-; done
go_back
rm -f "$run"
: > "$lock"
