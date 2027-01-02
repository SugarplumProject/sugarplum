#!/usr/bin/env bash
# Offline test (no VM) of the lock on the Debian VM (harness/vm/vm-lock.sh, vm-lock-holder.sh), through the scripts that take it,
# in two small fake worktrees. vm-ssh.sh is a stub like the real ssh: it runs its command in a session of its own, in a local
# directory that stands for the VM's home, and when it is killed the command goes on until it reads or writes. `ps` shows only the
# processes of such commands, and `flock` takes a real one. The builds are left out; the copying is the real one.
# It runs on macOS, with stand-ins for what the VM has and the Mac does not, and on Linux with the real ones. After a change to
# the holder or to vm_locked_command, run it there too, in a container with bash, git, perl, procps and python3 (--init, because
# somebody has to reap the orphans):
#   docker run --rm --init -v "$PWD:/repo:ro" IMAGE bash /repo/harness/tests/test-vm-lock.sh
# The scenarios are independent, each with worktrees and a VM of its own, and run at the same time. An argument runs only that one.
# shellcheck disable=SC2015,SC2016 # `a && b || fail` is meant so; the stubs expand their own variables
# shellcheck disable=SC2031,SC2154,SC2329 # `start` sets $first and $second, `finished` sets $status, and some functions are arguments
# shellcheck disable=SC2013 # lists of pids
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
if (($# == 0)); then
    trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
    trap 'exit 1' HUP INT TERM
    pids=()
    for scenario in second_run killed connection_cut goes_back hand_and_down names_and_restart; do
        while (($(jobs -rp | wc -l) >= 4)); do sleep .1; done
        "$BASH" "$here/${0##*/}" "$scenario" &
        pids+=($!)
    done
    status=0
    for pid in "${pids[@]}"; do wait "$pid" || status=1; done
    ((status)) || echo 'vm-lock: ok'
    exit "$status"
fi
T=$(mktemp -d)
export T
mkdir "$T/ssh" "$T/remote"
finish() {
    local f
    exec 2> /dev/null # the shell reports each of its jobs that is killed
    # The Mac's side first, so that nothing starts another command.
    for f in "$T"/mac/* "$T"/ssh/*; do kill -KILL "${f##*/}" 2>/dev/null || true; done
    vm_dies
    wait 2>/dev/null || true
    rm -rf "$T"
}
# Every process on the VM. Twice, for what one of them starts meanwhile.
vm_dies() {
    local _ pid
    for _ in 1 2; do
        for pid in $("$T/vmbin/ps" -A -o pid= 2>/dev/null); do kill -KILL "$pid" 2>/dev/null || true; done
    done
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
fail() {
    echo "FAIL: $*" >&2
    for f in "$T"/*.out "$T/events"; do echo "--- ${f##*/}:" >&2; tail -15 "$f" >&2 || true; done
    exit 1
}
unset "${!SUGARPLUM_@}" CLAUDE_CODE_SESSION_ID
export USER=tester
mkdir "$T/mac"

# --- the fake worktrees ---------------------------------------------------------------------------------------------
a=$T/one b=$T/two vm=$T/vm lock=$T/vm/.sugarplum-vm.lock
mkdir -p "$a"/{harness/{vm,tests},scripts/lib,config/cache-allowlists,dist,rust,compat} "$vm" "$T/bin" "$T/vmbin"
cp "$repo"/harness/vm/*.sh "$a/harness/vm/"
cp "$repo"/scripts/{submodule-pin,agent-lock}.sh "$a/scripts/"
cp "$repo"/scripts/lib/{builds,package}.sh "$a/scripts/lib/"
cp "$here/sugarplum-vm-gc.sh" "$a/harness/tests/"
printf '%s\n' SUGARPLUM_HARNESS_DEBIAN_VM_USER=tester SUGARPLUM_HARNESS_DEBIAN_VM_PASSWORD=secret SUGARPLUM_HARNESS_DEBIAN_VM_PORT=1 \
    "SUGARPLUM_HARNESS_DEBIAN_VM_DIR=$T/qemu" "DARLING_DSMOS_KEY=$(printf 'k%.0s' {1..64})" > "$a/.env"
# There are no builds, so no Mac toolchain either.
sed -i.bak 's/^build_mac_toolchain=.*/build_mac_toolchain=none/' "$a/scripts/lib/builds.sh"
# The VM does not have the package, so deploy makes this one, and it can not be installed.
echo 'package_version() { echo 1; }' >> "$a/scripts/lib/package.sh"
printf '#!/bin/sh\nmkdir -p dist/packages\necho deb > dist/packages/sugarplum-desktop_1_amd64.deb\n' > "$a/scripts/build-package.sh"
: > "$a/harness/tests/sugarplum-vm-install.sh"
chmod 755 "$a/scripts/build-package.sh"
# Instead of the lists of builds and files: one log line, and the scripts that the VM runs. None of them is Apple's.
cat >> "$a/harness/vm/vm-current.sh" <<'SH'
media_state() { :; }
build_all() { echo "build $root" >> "$T/events"; }
build_names() { :; }
not_current() { :; }
vm_file_table() {
    local f
    for f in harness/tests/sugarplum-vm-*.sh; do echo "$f|sugarplum-work/stage/${f##*/}|700"; done
    echo "version|sugarplum-work/stage/version|644"
}
SH
# The link to the chosen version, and a shorter time limit for going back to it.
sed -i.bak "s|/opt/sugarplum/chosen |$T/opt/chosen |; s/timeout -k 5 75 /timeout -k 1 3 /" "$a/harness/vm/vm-lock-holder.sh"
printf '#!/bin/sh\necho 0\n' > "$a/harness/vm/host-thermal.sh"
printf '#!/bin/sh\necho Darwin\n' > "$T/bin/uname" # the branch of vm-test.sh with the thermal sampler
# Shorter pauses of the sampler.
printf '#!/bin/sh\ncase $1 in 3) set -- .3 ;; esac\nexec /bin/sleep "$@"\n' > "$T/bin/sleep"
# The runner, which deploy runs as its installation. Like the real ones it writes through a `tee`, prints in its cleanup, waits for a
# program under `timeout`, and leaves a watchdog in a session of its own that acts if the cleanup did not run.
# $T/mode: `silent` prints nothing before its cleanup, `stubborn` ignores TERM.
cat > "$a/harness/tests/sugarplum-vm-native-events.sh" <<'SH'
#!/usr/bin/env bash
mode=$(cat "$T/mode")
export mode
exec > >(tee "$HOME/harness.log") 2>&1
cleanup() {
    echo 'cleanup begins'
    echo 'cleanup begins, on stderr' >&2
    sleep .5
    echo 'cleanup ends'
    echo 'cleanup ends, on stderr' >&2
    kill "$watchdog"
    if flock -n 7 7>>"$HOME/.sugarplum-vm.lock"; then echo "cleaned $$ after the lock was free"; else echo "cleaned $$ under the lock"; fi >> "$T/events"
}
setsid bash -c '
    while kill -0 "$1" 2>/dev/null; do sleep .1; done
    sleep 1
    if flock -n 7 7>>"$HOME/.sugarplum-vm.lock"; then echo "watched after the lock was free"; else echo "watched under the lock"; fi >> "$2/events"
' watchdog "$$" "$T" < /dev/null > /dev/null 2>&1 &
watchdog=$!
trap cleanup EXIT
trap 'exit 143' TERM
if [[ $mode == stubborn ]]; then trap '' TERM; fi
echo "start $$ $(cat "$HOME/sugarplum-work/stage/version")" >> "$T/events"
while [[ ! -e $T/finish ]]; do
    timeout 100 bash -c '
        echo "app $$" >> "$T/events"
        while [[ ! -e $T/finish ]]; do
            if [[ $mode != silent ]]; then echo running; fi
            sleep .1
        done'
done
echo "end $$" >> "$T/events"
echo RAN
SH
# The installation before a test, under the same lock, is over at once.
cat > "$a/harness/tests/sugarplum-vm-install.sh" <<'SH'
#!/usr/bin/env bash
if [[ -z ${SUGARPLUM_HARNESS_MANIFEST:-} ]]; then exec bash "${0%/*}/sugarplum-vm-native-events.sh"; fi
if flock -n 7 7>>"$HOME/.sugarplum-vm.lock"; then echo 'installed without the lock' >> "$T/events"; exit 1; fi
if [[ -e $T/temporary && " $* " == *' --temporary '* ]]; then ln -sfn versions/before "$T/opt/chosen"; echo "installed $*" >> "$T/events"; fi
SH
mkdir "$T/opt"
# $T/back: `fails` and `hangs`.
cat > "$a/harness/tests/sugarplum-vm-back.sh" <<'SH'
#!/usr/bin/env bash
if flock -n 7 7>>"$HOME/.sugarplum-vm.lock"; then state='after the lock was free'; else state='under the lock'; fi
if [[ -e /dev/fd/8 ]]; then state='with a lock of its own'; fi
echo "back $state" >> "$T/events"
case $(cat "$T/back" 2>/dev/null) in
    fails) echo 'install.sh: Darling is running'; exit 1 ;;
    hangs) echo "app $$" >> "$T/events"; sleep 100 ;;
esac
rm "$T/opt/chosen"
SH
cat > "$a/harness/vm/vm-ssh.sh" <<'SH'
#!/usr/bin/env python3
import os, subprocess, sys, threading
T = os.environ["T"]
if os.path.exists(T + "/vm-down"):
    sys.exit(255)
env = {k: v for k, v in os.environ.items() if not k.startswith("SUGARPLUM_")}
env.update(HOME=T + "/vm", PATH=T + "/vmbin:" + env["PATH"])
p = subprocess.Popen(["bash", "-c", " ".join(sys.argv[1:])], cwd=T + "/vm", env=env, start_new_session=True,
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
open(f"{T}/remote/{p.pid}", "w").close()
open(f"{T}/ssh/{os.getpid()}", "w").close()
def relay(source, sink, last):
    try:
        while data := os.read(source, 65536):
            while data:
                data = data[os.write(sink, data):]
    except OSError:
        pass
    if last:
        os.close(sink)
threading.Thread(target=relay, args=(0, os.dup(p.stdin.fileno()), True), daemon=True).start()
p.stdin.close()
outputs = [threading.Thread(target=relay, args=(source.fileno(), sink, False)) for source, sink in ((p.stdout, 1), (p.stderr, 2))]
for t in outputs:
    t.start()
for t in outputs:
    t.join()
status = p.wait()
os._exit(status if status >= 0 else 128 - status)
SH
# `pgrep -f PATTERN`: $T/desktop-session has the command line of a session's launcher.
printf '%s\n' '#!/bin/sh' 'grep -qE -- "$2" "$T/desktop-session" 2>/dev/null && echo 4711' > "$T/vmbin/pgrep"
cat > "$T/vmbin/ps" <<'SH'
#!/usr/bin/env python3
# `ps -s SESSION -o FIELDS` and `ps -A -o FIELDS`, the second only with what runs on this VM: the sessions of the ssh commands, and
# the watchdogs. macOS's ps does not know sessions, and gives another name to a program that is a link.
import os, subprocess, sys
T = os.environ["T"]
option, fields = sys.argv[1], sys.argv[-1].replace("=", "").split(",")
linux = sys.platform == "linux"
if linux and option == "-s":
    os.execv("/usr/bin/ps", sys.argv)
for line in subprocess.run(["/bin/ps", "-A", "-o", "pid=,stat=,args="], capture_output=True, text=True, errors="replace").stdout.splitlines():
    pid, stat, args = (line.split(None, 2) + [""])[:3]
    try:
        session = os.getsid(int(pid))
    except OSError:
        continue
    if option == "-s":
        wanted = session == int(sys.argv[2])
    else:
        wanted = os.path.exists(f"{T}/remote/{session}") or " watchdog " in args and T in args
    if wanted:
        comm = os.path.basename((args.split() or ["-"])[0])
        print(" ".join({"pid": pid, "stat": stat, "comm": comm, "args": args}[f] for f in fields))
SH
if [[ $OSTYPE != linux* ]]; then
    cat > "$T/vmbin/flock" <<'SH'
#!/usr/bin/env python3
import fcntl, os, sys
if sys.argv[1] in ("-n", "-u"):
    try:
        fcntl.flock(int(sys.argv[2]), fcntl.LOCK_UN if sys.argv[1] == "-u" else fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit(1)
else:
    os.execvp(sys.argv[2], sys.argv[2:])
SH
    printf '%s\n' '#!/usr/bin/env python3' 'import os, sys' 'os.setsid()' 'os.execvp(sys.argv[1], sys.argv[1:])' > "$T/vmbin/setsid"
    # /proc/PID/stat, with the start time in field 22, and /proc/PID/environ.
    cat > "$T/vmbin/cat" <<'SH'
#!/usr/bin/env bash
if [[ ${1:-} != /proc/* ]]; then exec /bin/cat "$@"; fi
pid=${1#/proc/} pid=${pid%/*}
if [[ $1 == */environ ]]; then exec /bin/ps -Eww -o command= -p "$pid" | tr ' ' '\0'; fi
start=$(LC_ALL=C /bin/ps -o lstart= -p "$pid" | tr -d ' :')
[[ -n $start ]] || exit 1
echo "$pid (a name) S 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 $start 23"
SH
fi
# QEMU, for vm-down: `shutdown` and QMP's quit end it.
mkdir "$T/qemu"
printf '#!/bin/sh\necho shutdown >> "$T/events"\nrm -f "$T/qemu/qemu.pid"\n' > "$T/vmbin/sudo"
printf '%s\n' 'vm_qmp() { echo "qmp $1" >> "$T/events"; rm -f "$T/qemu/qemu.pid"; }' >> "$a/harness/vm/vm-env.sh"
chmod 755 "$T"/bin/* "$T"/vmbin/* "$a"/harness/{vm,tests}/*.sh
export PATH=$T/bin:$PATH
git init -q -b first "$a"
for d in rust compat; do
    git init -q "$a/$d"
    git -C "$a/$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m one
done
for d in darling darling-dyld; do git -C "$a" update-index --add --cacheinfo "160000,$(printf '1%.0s' {1..40}),$d"; done
echo one > "$a/version"
# The command of the package, which deploy compares.
for f in dist/sugarplum/sugarplum rust/crates/installer/setup/systemd/sugarplum-setup.{service,sysusers.conf}; do
    mkdir -p "$a/${f%/*}"
    echo "$f" > "$a/$f"
done
cp -R "$a" "$b"
git -C "$b" symbolic-ref HEAD refs/heads/second
echo two > "$b/version"

# --- helpers --------------------------------------------------------------------------------------------------------
until_true() { # SECONDS WHAT COMMAND...: poll until COMMAND succeeds
    local end=$((SECONDS + $1)) what=$2
    shift 2
    until "$@"; do
        ((SECONDS < end)) || fail "not in time: $what"
        sleep .05
    done
}
start() { # NAME COMMAND...: in the background, its output in $T/NAME.out, its pid in $NAME
    local name=$1
    shift
    "$@" > "$T/$name.out" 2>&1 < /dev/null &
    printf -v "$name" %s $!
    : > "$T/mac/$!"
}
ended() { ! kill -0 "$1" 2>/dev/null; }
finished() { # NAME: wait for it; its status in $status
    until_true 60 "the end of $1" ended "${!1}"
    status=0
    wait "${!1}" || status=$?
}
run() { start out "$@"; finished out; } # COMMAND...: its output in $T/out.out
said() { grep -qF -- "$2" "$T/$1.out"; }
happened() { grep -q -- "$1" "$T/events"; }
events() { grep -c -- "$1" "$T/events" || true; }
app_gone() { local pid; for pid in $(sed -n 's/^app //p' "$T/events"); do ended "$pid" || return 1; done; } # what `timeout` started
free() { PATH=$T/vmbin:$PATH flock -n 7 7>>"$lock"; }
# What is on the VM, without the log of a runner that is writing it.
tree() { (cd "$vm" && find . -type f ! -name harness.log -exec shasum -a 256 {} + | sort && find . ! -name harness.log | sort); }
# Only for start and run: it replaces the background shell, so that $first is vm-test.sh itself.
vm_test() { exec "$1/harness/vm/vm-test.sh" calculator; }
# After a run was ended from outside: its cleanup ran to its end, under the lock, and nothing of it is left.
cleaned_up() { happened '^cleaned .* under the lock' && ! happened '^watched' && app_gone && grep -q 'ends, on stderr' "$vm/harness.log"; }
connections() { local f; for f in "$T"/ssh/*; do ended "${f##*/}" || echo "${f##*/}"; done; }
reset() { # MODE: nothing runs, and the next runner works like this
    rm -f "$T/finish"
    : > "$T/events"
    echo "$1" > "$T/mode"
    free || fail 'the lock is not free between two tests'
}
begin() { # MODE: reset, and a first run from the worktree `one` is going
    reset "$1"
    start first vm_test "$a"
    until_true 60 'the start of the first run' happened '^start .* one'
}
mkdir -p "$vm/sugarplum-work/logs"

# A second run, waiting, and runs one after the other.
second_run() {
    begin talking
    before=$(tree)
    run vm_test "$b"
    ((status == 1)) && said out 'The VM is not free. It is in use by agent=tester, branch=first, command=just vm-test calculator, started=20' ||
        fail "the second run: status $status"
    said out 'SUGARPLUM_HARNESS_VM_LOCK_WAIT' || fail 'the second run does not say how to wait'
    [[ $(tree) == "$before" ]] || fail 'the second run changed something on the VM'
    happened "^build $b" && [[ $(events '^start') == 1 ]] || fail 'the second run started, or took the lock before its builds'
    for script in vm-stage vm-deploy vm-stage-dsmos-key; do
        run "$b/harness/vm/$script.sh"
        ((status == 1)) && said out 'branch=first' && [[ $(tree) == "$before" ]] || fail "$script during a run: status $status"
    done
    run "$b/harness/vm/vm-run.sh" 'touch ~/by-hand'
    ((status == 1)) && [[ ! -e $vm/by-hand ]] || fail 'vm-run during a run'
    SUGARPLUM_HARNESS_VM_LOCK_WAIT=soon run vm_test "$b"
    ((status == 1)) && said out 'must be a whole number of seconds' || fail 'a wait that is not a number'
    # The garbage collector, started by hand on the VM.
    run "$b/harness/vm/vm-ssh.sh" 'bash ~/sugarplum-work/stage/sugarplum-vm-gc.sh --apply'
    ((status == 3)) && said out 'VM in use by agent=tester, branch=first' || fail "gc --apply during a run: status $status"
    run "$b/harness/vm/vm-ssh.sh" 'bash ~/sugarplum-work/stage/sugarplum-vm-gc.sh'
    ((status == 0)) && said out 'Would delete' || fail 'gc cannot list during a run'
    # The end of the time limit, then a wait that is long enough.
    SUGARPLUM_HARNESS_VM_LOCK_WAIT=1 run vm_test "$b"
    ((status == 1)) && [[ $(grep -c 'Waiting up to 1 s for the VM. It is in use by .*branch=first' "$T/out.out") == 1 ]] &&
        said out 'The VM is not free. It is in use by agent=tester, branch=first' && [[ $(tree) == "$before" ]] || fail 'the wait limit'
    SUGARPLUM_HARNESS_VM_LOCK_WAIT=60 start second vm_test "$b"
    until_true 60 'the second run waits' said second 'Waiting up to 60 s'
    [[ $(events '^start') == 1 ]] || fail 'the second run did not wait'
    touch "$T/finish"
    finished first
    ((status == 0)) && said first RAN && said first 'cleanup ends, on stderr' || fail "the first run: status $status"
    finished second
    ((status == 0)) && said second RAN && happened '^start .* two' || fail "the waiting run: status $status"
    # It built again, because its tree may have changed meanwhile.
    [[ $(events "^build $b") -ge 2 ]] || fail 'the waiting run did not look at its builds again'
    [[ $(events 'after the lock was free') == 0 ]] || fail 'a cleanup after the lock was free'
    # Without a pause.
    for tree in "$a" "$b" "$a"; do
        run "$tree/harness/vm/vm-run.sh" true
        ((status == 0)) || fail 'runs one after the other collide'
    done
    [[ ! -s $lock && -z $(ls "$lock".run.* 2>/dev/null) ]] || fail 'the VM still says who had the lock'
}

# vm-test.sh is killed, and a runner that ignores TERM.
killed() {
    begin silent
    kill -KILL "$first"
    wait "$first" 2>/dev/null || true
    run env SUGARPLUM_HARNESS_VM_LOCK_WAIT=60 "$b/harness/vm/vm-run.sh" 'echo next >> "$T/events"'
    ((status == 0)) && [[ $(tail -2 "$T/events" | cut -d' ' -f1,3-) == $'cleaned under the lock\nnext' ]] && cleaned_up || fail 'the run after a vm-test.sh killed with SIGKILL'
    begin talking
    kill -TERM "$first"
    finished first
    ((status != 0)) && cleaned_up && free || fail 'a vm-test.sh ended with TERM'

    # A runner that ignores TERM is killed after the time limit. The lock is free only after its watchdog has done its work.
    export SUGARPLUM_HARNESS_VM_LOCK_KILL_AFTER=1
    begin stubborn
    kill -TERM "$first"
    finished first
    said first 'did not end within 1 s and is killed' && happened '^watched under the lock' && app_gone && free ||
        fail 'a runner that ignores TERM'
}

# The connections are cut, and what a run leaves behind.
connection_cut() {
    # Every connection cut, with a runner that would go on because it prints nothing, and with one that prints.
    for mode in silent talking; do
        begin "$mode"
        # shellcheck disable=SC2046 # a list of pids
        kill -KILL $(connections)
        finished first
        ((status != 0)) || fail 'vm-test passed without its connection'
        run env SUGARPLUM_HARNESS_VM_LOCK_WAIT=60 "$b/harness/vm/vm-run.sh" 'echo next >> "$T/events"'
        ((status == 0)) && [[ $(tail -2 "$T/events" | cut -d' ' -f1,3-) == $'cleaned under the lock\nnext' ]] && cleaned_up ||
            fail "the run after a cut connection ($mode)"
    done
    # Only the one that holds the lock.
    begin silent
    holder=$(for p in $(connections); do if /bin/ps -o args= -p "$p" | grep -q 'read -r token wait'; then echo "$p"; fi; done)
    kill -KILL "$holder"
    finished first
    ((status != 0)) && said first 'The connection that holds the lock on the VM is gone' && cleaned_up || fail 'a lost lock'
    until_true 60 'the lock is free' free
    # What a command leaves behind in its session, after its first process has ended.
    reset silent
    run "$b/harness/vm/vm-run.sh" 'bash -c "echo app \$\$ >> \"\$T/events\"; while :; do sleep .1; done" < /dev/null > /dev/null 2>&1 & sleep .5'
    ((status == 0)) && happened '^app' && app_gone || fail 'what a command left behind still runs'
}

# A test has installed a temporary version: the VM goes back to the one before, whatever the end of the run.
goes_back() {
    chosen=$T/opt/chosen
    last_events() { tail -n "$1" "$T/events" | sed -E 's/^cleaned [0-9]+/cleaned/'; }
    touch "$T/temporary"
    begin talking
    happened '^installed --name first --temporary$' && [[ -L $chosen ]] && ! happened '^back' || fail "the installation before a test: $(cat "$T/events")"
    touch "$T/finish"
    finished first
    ((status == 0)) && said first RAN && said first 'Going back to the version' && ! said first ERROR && [[ ! -L $chosen && $(last_events 2) == $'cleaned under the lock\nback under the lock' ]] && free ||
        fail "after a run: status $status"
    # Nothing to do after a command that installs nothing.
    : > "$T/events"
    run "$b/harness/vm/vm-run.sh" true
    ((status == 0)) && ! happened '^back' && ! said out 'Going back' || fail 'after a run without a temporary version'

    begin talking
    kill -TERM "$first"
    finished first
    ((status != 0)) && [[ ! -L $chosen && $(last_events 2) == $'cleaned under the lock\nback under the lock' ]] && free || fail "after a run that is stopped: status $status"
    for how in killed cut; do
        begin silent
        if [[ $how == killed ]]; then
            kill -KILL "$first"
        else
            # shellcheck disable=SC2046 # a list of pids
            kill -KILL $(connections)
        fi
        wait "$first" 2>/dev/null || true
        run env SUGARPLUM_HARNESS_VM_LOCK_WAIT=60 "$b/harness/vm/vm-run.sh" 'echo next >> "$T/events"'
        ((status == 0)) && [[ ! -L $chosen && $(last_events 3) == $'cleaned under the lock\nback under the lock\nnext' ]] || fail "after a run that is $how: status $status"
    done
    # The VM crashes. The next one that has the lock does it, before anything else.
    begin silent
    vm_dies
    finished first
    [[ -L $chosen ]] && ! happened '^back' || fail 'a crash left nothing to test with'
    run "$b/harness/vm/vm-run.sh" 'echo next >> "$T/events"'
    ((status == 0)) && said out 'Going back to the version' && [[ ! -L $chosen && $(last_events 2) == $'back under the lock\nnext' ]] || fail "after a crash of the VM: status $status"

    # It does not work, or never ends. That is said, and keeps neither the result nor the lock.
    for how in fails hangs; do
        begin talking
        echo "$how" > "$T/back"
        touch "$T/finish"
        finished first
        ((status == 0)) && said first 'ERROR: the way back from the temporary version' && [[ -L $chosen ]] && app_gone || fail "going back $how: status $status"
        until_true 5 'the lock is free' free
        [[ $how == hangs ]] || said first 'install.sh: Darling is running' || fail 'it does not say why'
        # The next run tries it, and goes on.
        run "$b/harness/vm/vm-run.sh" 'echo next >> "$T/events"'
        ((status == 0)) && said out 'ERROR: the way back from the temporary version' && happened '^next' || fail "a run while going back $how: status $status"
        rm "$T/back"
        run "$b/harness/vm/vm-run.sh" true
        ((status == 0)) && ! said out ERROR && [[ ! -L $chosen ]] || fail "going back after it $how: status $status"
    done
    # What is staged is of an older tree.
    rm "$vm/sugarplum-work/stage/sugarplum-vm-back.sh"
    ln -s versions/before "$chosen"
    run "$b/harness/vm/vm-run.sh" true
    ((status == 0)) && ! said out 'Going back' && [[ -L $chosen ]] || fail "a stage without the script: status $status"
}

# A runner started by hand, and vm-down.
hand_and_down() {
    reset talking
    run "$a/harness/vm/vm-stage.sh"
    start first "$a/harness/vm/vm-ssh.sh" 'bash ~/sugarplum-work/stage/sugarplum-vm-native-events.sh by-hand'
    until_true 60 'the runner started by hand' happened '^start'
    before=$(tree)
    run vm_test "$b"
    ((status == 1)) && said out 'started without the lock' && said out 'sugarplum-vm-native-events.sh by-hand' && [[ $(events '^start') == 1 ]] ||
        fail 'a runner started by hand does not block'
    [[ $(tree) == "$before" ]] || fail 'the run that a runner started by hand blocks changed something'
    SUGARPLUM_HARNESS_VM_LOCK_WAIT=60 start second vm_test "$b"
    until_true 60 'the wait for a runner started by hand' said second 'Waiting up to 60 s'
    touch "$T/finish"
    finished first
    finished second
    ((status == 0)) && said second RAN || fail 'the run after a runner started by hand'
    # Somebody is logged in to the desktop session: deploy copies nothing.
    echo '/usr/bin/env bash /usr/local/bin/sugarplum-session' > "$T/desktop-session"
    echo three > "$b/version"
    before=$(tree)
    reset talking
    run "$b/harness/vm/vm-deploy.sh"
    ((status == 1)) && said out 'Log out first' && [[ $(tree) == "$before" ]] && ! happened '^start' || fail "deploy during a session: status $status"
    # Not what only names the launcher.
    echo 'less /usr/local/bin/sugarplum-session' > "$T/desktop-session"
    touch "$T/finish"
    run "$b/harness/vm/vm-deploy.sh"
    ! said out 'Log out first' || fail 'deploy takes another program for a session'
    # It goes on to the package, which this VM does not have, and not without it.
    ((status == 1)) && said out 'copying sugarplum-desktop_1_amd64.deb' && said out 'could not install the package' && ! said out 'staging ' ||
        fail "deploy without the package: status $status"
    rm "$T/desktop-session"
    # The garbage collector and the desktop session are not runners.
    mkdir -p "$vm/runtime" "$vm/sugarplum-work/stage/payload/runtime"
    printf 'while [[ ! -e $T/finish ]]; do sleep .1; done\n' > "$vm/runtime/desktop.sh"
    # The login of a user makes a prefix too, with the installed script.
    cp "$vm/runtime/desktop.sh" "$vm/runtime/prefix.sh"
    for script in desktop prefix; do
        reset talking
        start first "$a/harness/vm/vm-ssh.sh" "bash ~/runtime/$script.sh ensure"
        run "$b/harness/vm/vm-run.sh" true
        ((status == 0)) || fail "the desktop session blocks: $script.sh"
        touch "$T/finish"
        finished first
    done
    # What changes a prefix is one, also without the runner that started it.
    for script in prefix icons; do
        { echo 'echo changing >> "$T/events"'; cat "$vm/runtime/desktop.sh"; } > "$vm/sugarplum-work/stage/payload/runtime/$script.sh"
        reset talking
        start first "$a/harness/vm/vm-ssh.sh" "bash ~/sugarplum-work/stage/payload/runtime/$script.sh by-hand"
        until_true 60 "runtime/$script.sh" happened '^changing'
        run "$b/harness/vm/vm-run.sh" true
        ((status == 1)) && said out "runtime/$script.sh by-hand" || fail "runtime/$script.sh does not block: status $status"
        touch "$T/finish"
        finished first
    done

    begin talking
    echo $$ > "$T/qemu/qemu.pid"
    run "$b/harness/vm/vm-down.sh"
    ((status == 1)) && said out 'branch=first' && ! happened shutdown || fail "vm-down during a run: status $status"
    run "$b/harness/vm/vm-down.sh" --force
    ((status == 0)) && happened 'qmp quit' && ! happened shutdown || fail "vm-down --force during a run: status $status"
    touch "$T/finish"
    finished first
    echo $$ > "$T/qemu/qemu.pid"
    run "$b/harness/vm/vm-down.sh"
    ((status == 0)) && happened shutdown || fail "vm-down on a free VM: status $status"
    echo $$ > "$T/qemu/qemu.pid"
    touch "$T/vm-down"
    run "$b/harness/vm/vm-down.sh" --timeout 0
    ((status == 0)) && happened 'qmp system_powerdown' || fail "vm-down without ssh: status $status"
    rm "$T/vm-down"
    # The VM can be reached, but it cannot be locked.
    mv "$lock" "$T/lock"
    mkdir "$lock"
    : > "$T/events"
    echo $$ > "$T/qemu/qemu.pid"
    run "$b/harness/vm/vm-down.sh"
    rmdir "$lock"
    ((status == 0)) && happened shutdown || fail "vm-down without a lock: status $status"
}

# The agent's name, vm-run, the garbage collector, scripts that call another, a restart of the VM and old pids.
names_and_restart() {
    reset talking
    run "$a/harness/vm/vm-stage.sh"
    ((status == 0)) || fail 'vm-stage'
    "$b/harness/vm/vm-run.sh" 'echo to stdout; echo to stderr >&2' > "$T/stdout.out" 2> "$T/stderr.out" < /dev/null
    [[ $(cat "$T/stdout.out") == 'to stdout' && $(cat "$T/stderr.out") == 'to stderr' ]] || fail "vm-run mixes stdout and stderr"
    printf 'agent=%s\tid=%s\tpid=unknown\thost=h\tborn=\tbranch=x\tstarted=y\ttask=z\n' 'Agent One (1)' id1 'Agent Two' id2 > "$b/.agent-lock"
    SUGARPLUM_AGENT_LOCK_ID=id2 start first "$b/harness/vm/vm-run.sh" $'cat ~/.sugarplum-vm.lock; while [ ! -e "$T/finish" ]; do sleep .1; done; exit 7\t#'
    until_true 60 'vm-run' said first 'agent=Agent Two'
    [[ $(cut -f2-4 "$T/first.out") == $'agent=Agent Two\tbranch=second\tcommand=cat '*'exit 7 #' ]] || fail 'the fields of the lock'
    touch "$T/finish"
    finished first
    ((status == 7)) || fail "vm-run does not return its command's status but $status"
    rm "$b/.agent-lock"
    mkdir -p "$vm/sugarplum-work/prefix-old"
    echo x > "$vm/sugarplum-work/stage/old.tar.zst"
    touch -t 202001010000 "$vm/sugarplum-work/stage/old.tar.zst"
    run "$b/harness/vm/vm-run.sh" 'bash ~/sugarplum-work/stage/sugarplum-vm-gc.sh --apply'
    ((status == 0)) && said out Deleted && [[ ! -e $vm/sugarplum-work/stage/old.tar.zst ]] || fail "gc through vm-run: status $status"
    run "$b/harness/vm/vm-ssh.sh" 'bash ~/sugarplum-work/stage/sugarplum-vm-gc.sh --apply'
    ((status == 0)) && said out Deleted || fail "gc by hand on a free VM: status $status"
    run bash -c 'here=$0/harness/vm; . "$here/vm-env.sh"; vm_select_env; . "$here/vm-lock.sh"; trap vm_unlock EXIT
        vm_lock outer && "$here/vm-stage-dsmos-key.sh" && vm_lock_held && [[ -s $T/vm/.sugarplum-vm.lock ]]' "$b"
    ((status == 0)) && [[ -s $vm/sugarplum-work/secrets/dsmos-key ]] || fail 'a script started under the lock'

    begin silent
    vm_dies
    finished first
    ((status != 0)) && [[ -s $lock && -n $(ls "$lock".run.*) ]] || fail 'the restart left no old files to test with'
    # The pid of the old run is another process's now, and its start time would even fit.
    sleep 100 &
    other=$!
    : > "$T/mac/$other"
    stat=$(PATH=$T/vmbin:$PATH cat "/proc/$other/stat")
    read -ra stat <<< "${stat##*) }"
    for f in "$lock".run.*; do echo "$other ${stat[19]}" > "$f"; done
    touch "$T/finish"
    run vm_test "$b"
    ((status == 0)) && said out RAN || fail 'the run after a restart of the VM'
    ended "$other" && fail 'the process with the pid of an old run was killed'
    # The same while this very lock is held, with another start time.
    python3 - "$T/remote" <<'PY' &
import os, sys, time
os.setsid()
time.sleep(100)
PY
    other=$!
    : > "$T/mac/$other"
    is_group() { kill -0 -- "-$1" 2>/dev/null; }
    until_true 60 'a process group' is_group "$other"
    run "$b/harness/vm/vm-run.sh" 'echo "'"$other"' 12345" > "$HOME/.sugarplum-vm.lock.run.$SUGARPLUM_HARNESS_VM_LOCK_TOKEN"'
    ((status == 0)) || fail 'vm-run with a changed pid'
    ended "$other" && fail 'a process with another start time was killed'
    # A run whose lock is gone does not start.
    run "$b/harness/vm/vm-ssh.sh" "$(here=$b/harness/vm; . "$here/vm-env.sh"; . "$here/vm-lock.sh"
        SUGARPLUM_HARNESS_VM_LOCK_TOKEN=old vm_locked_command 'echo STARTED')"
    ((status == 1)) && ! said out STARTED && [[ -z $(ls "$lock".run.* 2>/dev/null) ]] || fail 'a run without the lock started'
}

"$1"
free || fail 'the lock is taken at the end'
echo "vm-lock $1: ok"
