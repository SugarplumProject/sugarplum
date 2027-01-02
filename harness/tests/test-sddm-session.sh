#!/usr/bin/env bash
# Offline checks (run on the Mac) of the SDDM session files: bash -n and shellcheck, the desktop file keys, and
# sugarplum-session.sh with a payload whose compositor and desktop script are fake, a fake darling on PATH and a home of its
# own, and runtime/desktop.sh with the real scripts of runtime/, a fake payload and a fake darling. Both run for a user named
# carol, and with nothing of the harness there. Needs Bash 5. macOS notes: the scripts use /usr/bin/env bash (the
# system /bin/bash is 3.2; Homebrew bash 5 is used when first on PATH, and the launcher also runs under 3.2),
# BSD tools only, and GNU timeout or gtimeout (coreutils) is shimmed onto PATH as `timeout` when missing.
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2154,SC2329 # literal text of the runner, and variables and stubs its lines read
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
runtime=$(cd "$here/../../runtime" && pwd)
tmp=$(mktemp -d)
cleanup() {
    local each
    for each in "${desktop_pid:-}" "${pid:-}" "${holder:-}"; do [[ -z $each ]] || kill "$each" 2>/dev/null || true; done
    rm -rf "$tmp"
}
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

scripts=("$runtime/session/sugarplum-session.sh" "$runtime/prepare.sh" "$here/sugarplum-vm-session-login.sh" "$here/sugarplum-vm-sddm-session.sh"
         "$runtime/desktop.sh" "$here/sugarplum-vm-desktop-test.sh" "$runtime/apps.sh" "$runtime/dock-setup.sh" "$here/stand-ins.sh" "$here/test-sddm-session.sh")
for f in "${scripts[@]}"; do
    bash -n "$f"
done
echo 'bash -n ok'
if command -v shellcheck >/dev/null; then
    shellcheck -x -e SC1091 "${scripts[@]}"
    echo 'shellcheck clean'
else
    echo 'shellcheck not installed; skipped'
fi

desktop=$runtime/session/sddm/sugarplum.desktop
for want in 'Name=Sugarplum' 'Exec=/usr/local/bin/sugarplum-session' 'TryExec=/usr/local/bin/sugarplum-session' \
    'DesktopNames=sugarplum' 'Type=Application' '[Desktop Entry]'; do
    grep -qxF -- "$want" "$desktop" || fail "desktop file lacks '$want'"
done
grep -q '^Comment=.' "$desktop" || fail 'desktop file lacks Comment'
conf=$runtime/session/sddm/sugarplum-sddm.conf
grep -qxF '[Users]' "$conf" || fail 'conf lacks [Users]'
grep -qxF 'ReuseSession=false' "$conf" || fail 'conf lacks ReuseSession=false'
grep -q '^#' "$conf" || fail 'conf lacks an explanatory comment'
auto=$here/../vm/sugarplum-autologin.conf
for want in '[Autologin]' 'User=@VM_USER@' 'Session=plasma' 'Relogin=false'; do
    grep -qxF -- "$want" "$auto" || fail "autologin conf lacks '$want'"
done
[[ $(sed 's/@VM_USER@/someone/' "$auto" | sed -n 's/^User=//p') == someone ]] || fail 'autologin user is not substituted'
echo 'desktop file and conf ok'

unset "${!SUGARPLUM_@}" "${!XDG_@}" DPREFIX
payload=$tmp/payload
mkdir -p "$tmp"/{bin,home,out} "$payload"/{bin,runtime}
cp "$runtime"/{paths,relay,render-server}.sh "$payload/runtime/"
printf '#!/bin/sh\n' > "$payload/bin/sugarplum-mach-relay"
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
touch "$tmp/lock" # beside the payload, as install.sh makes it
# Each of the programs below says which locks it was given.
descriptors='echo "${0##*/}$(for n in 8 9; do [ ! -e /dev/fd/$n ] || printf " $n"; done)" >> "$FAKE_OUT/descriptors"'
# Stands for the real one, which test-prepare.sh has. FAKE_PREPARE: a status to fail with, or `wait` for a signal.
cat > "$payload/runtime/prepare.sh" <<STUB
#!/usr/bin/env bash
$descriptors
STUB
cat >> "$payload/runtime/prepare.sh" <<'STUB'
[[ $DPREFIX == "$HOME/.local/share/sugarplum/prefix" ]] || exit 99
echo "prepare: called" | tee "$FAKE_OUT/prepare"
if [[ ${FAKE_PREPARE:-} == wait ]]; then
    trap 'echo tidied > "$FAKE_OUT/tidied"; exit 143' TERM
    echo up > "$FAKE_OUT/preparing"
    while :; do sleep .1; done
fi
mkdir -p "$DPREFIX"
exit "${FAKE_PREPARE:-0}"
STUB
# shellcheck source=harness/tests/stand-ins.sh
source "$here/stand-ins.sh"
stand_in_flock "$tmp/bin"
# Installs the relay and the render server, as the real one does, before it says that it is up.
cat > "$payload/runtime/desktop.sh" <<STUB
#!/usr/bin/env bash
$descriptors
STUB
cat >> "$payload/runtime/desktop.sh" <<'STUB'
[[ -d $1 && $2 == "$HOME/.local/state/sugarplum/session/windowserver.sock" ]] || exit 1
kill -0 "$3" || exit 1
echo "$4" > "$FAKE_OUT/desktop-layout"
source "$SUGARPLUM_RUNTIME_PAYLOAD/runtime/relay.sh"
relay_install "$DPREFIX" "$2" "$1/mach-relay.log"
echo 'launchd says hello' > "$DPREFIX$relay_errlog"
source "$SUGARPLUM_RUNTIME_PAYLOAD/runtime/render-server.sh"
render_server_install "$DPREFIX" "$2" "$1/render-server.log"
echo 'QuartzCore says hello' > "$DPREFIX$render_server_errlog"
echo "${SUGARPLUM_RUNTIME_OS_LOG_DEBUG-unset} ${SUGARPLUM_RUNTIME_RELAY_DEBUG-unset}" > "$FAKE_OUT/oslog"
trap 'echo stopped > "$FAKE_OUT/stopped"; exit 0' TERM
echo "$3" > "$FAKE_OUT/desktop"
while :; do sleep .1; done
STUB
if ! command -v timeout >/dev/null; then
    command -v gtimeout >/dev/null || fail 'need timeout or gtimeout'
    printf '#!/bin/sh\nexec gtimeout "$@"\n' > "$tmp/bin/timeout"
fi
cat > "$tmp/bin/darling" <<STUB
#!/bin/sh
$descriptors
STUB
cat >> "$tmp/bin/darling" <<'STUB'
echo "darling $* DPREFIX=$DPREFIX" >> "$FAKE_OUT/darling"
# Both jobs must still be there while Darling runs.
for job in mach-relay render-server; do
    if [ -e "$DPREFIX/System/Library/LaunchDaemons/org.sugarplum.$job.plist" ]; then echo "$job"; fi
done > "$FAKE_OUT/jobs-at-shutdown"
exit "${FAKE_SHUTDOWN_STATUS:-0}"
STUB
# The launcher's signal handler logs, and so runs date, before it does anything else. Where a case made the file hold, one
# date turns it into holding and returns only once the compositor is gone (and reaped: a zombie still answers kill -0).
cat > "$tmp/bin/date" <<'STUB'
#!/bin/sh
if [ -e "$FAKE_OUT/hold" ]; then
    compositor=$(cat "$HOME/.local/state/sugarplum/session/windowserver.pid")
    mv "$FAKE_OUT/hold" "$FAKE_OUT/holding"
    tries=0
    while [ $tries -lt 100 ]; do
        if ! kill -0 "$compositor" 2>/dev/null; then rm "$FAKE_OUT/holding"; break; fi
        sleep 0.1
        tries=$((tries + 1))
    done
fi
exec /bin/date "$@"
STUB
cat > "$payload/bin/sugarplum-windowserver" <<STUB
#!/bin/sh
$descriptors
STUB
cat >> "$payload/bin/sugarplum-windowserver" <<'STUB'
# Fake sugarplum-windowserver: records its environment and arguments, then exits or waits for SIGTERM.
{
    echo "LIBSEAT_BACKEND=${LIBSEAT_BACKEND:-unset}"
    echo "DISPLAY=${DISPLAY-unset}"
    echo "WAYLAND_DISPLAY=${WAYLAND_DISPLAY-unset}"
    echo "LOG_FILE=${SUGARPLUM_WINDOWSERVER_LOG_FILE:-unset}"
    echo "SUGARPLUM_LOG=${SUGARPLUM_LOG:-unset}"
    echo "ARGS=$*"
} > "$FAKE_OUT/ws.env"
sock=
while [ $# -gt 0 ]; do [ "$1" = --socket ] && sock=$2; shift; done
: > "$sock"
# FAKE_MODE=ready: exit once the desktop clients are up. FAKE_MODE=wait: stay until SIGTERM.
if [ "${FAKE_MODE:-}" = ready ]; then while [ ! -s "$FAKE_OUT/desktop" ]; do sleep 0.1; done; fi
[ "${FAKE_MODE:-}" = wait ] || exit "${FAKE_STATUS:-3}"
trap 'echo term > "$FAKE_OUT/term"; exit "${FAKE_TERM_STATUS:-7}"' TERM
echo up > "$FAKE_OUT/up"
while :; do sleep 0.1; done
STUB
chmod +x "$tmp/bin/"* "$payload/bin/"*
export PATH=$tmp/bin:$PATH FAKE_OUT=$tmp/out
export HOME=$tmp/home SUGARPLUM_RUNTIME_PAYLOAD=$payload
export DISPLAY=:9 WAYLAND_DISPLAY=wayland-9 XDG_SESSION_ID=42 XDG_VTNR=3 XDG_SESSION_TYPE=wayland XDG_SEAT=seat0
unset XKB_DEFAULT_LAYOUT XKB_DEFAULT_VARIANT
launcher=$runtime/session/sugarplum-session.sh
state=$HOME/.local/state/sugarplum
prefix=$HOME/.local/share/sugarplum/prefix

# 1. The fake exits with status 3 right away.
status=0
FAKE_STATUS=3 bash "$launcher" || status=$?
[[ $status == 3 ]] || fail "launcher returned $status, expected 3"
cur=$state/session/current
[[ -L $cur ]] || fail 'session/current is not a symlink'
logdir=$(readlink "$cur")
case $logdir in "$state"/logs/session-*) ;; *) fail "unexpected log dir $logdir" ;; esac
env_file=$tmp/out/ws.env
grep -qx 'LIBSEAT_BACKEND=logind' "$env_file" || fail 'LIBSEAT_BACKEND not logind'
grep -qx 'DISPLAY=unset' "$env_file" || fail 'DISPLAY not unset'
grep -qx 'WAYLAND_DISPLAY=unset' "$env_file" || fail 'WAYLAND_DISPLAY not unset'
grep -qx "LOG_FILE=$logdir/windowserver.log" "$env_file" || fail 'SUGARPLUM_WINDOWSERVER_LOG_FILE wrong'
grep -qx 'SUGARPLUM_LOG=info' "$env_file" || fail 'SUGARPLUM_LOG wrong'
grep -qx "ARGS=--backend drm --socket $state/session/windowserver.sock --width 1280 --height 800 --screenshot-dir $logdir --render-server $(realpath "$prefix")/usr/local/libexec/sugarplum-render-server" "$env_file" \
    || fail "arguments wrong: $(grep ^ARGS "$env_file")"
for want in 'session start' 'XDG_SESSION_ID=42 XDG_VTNR=3 XDG_SESSION_TYPE=wayland XDG_SEAT=seat0' 'command: ' \
    'windowserver pid=' 'windowserver exited status=3' 'cleanup: darling shutdown' 'cleanup: removed' 'session end status=3'; do
    grep -qF -- "$want" "$logdir/session.log" || fail "session.log lacks '$want'"
done
grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} ' "$logdir/session.log" || fail 'session.log lacks timestamps'
grep -qx "darling shutdown DPREFIX=$prefix" "$tmp/out/darling" || fail 'darling shutdown not run for DPREFIX'
[[ ! -e $state/session/windowserver.sock ]] || fail 'socket not removed'
[[ -s $tmp/out/prepare ]] || fail 'the prefix was not prepared'
grep -qx 'prepare: called' "$logdir/session.log" || fail 'what prepare.sh says is not in session.log'
[[ $(grep -oE 'getting the prefix|the prefix is ready|windowserver pid=' "$logdir/session.log" | tr '\n' ,) == 'getting the prefix,the prefix is ready,windowserver pid=,' ]] ||
    fail "the order of the steps: $(cat "$logdir/session.log")"
echo 'exit status, environment, arguments, log, symlink and cleanup ok'

# 1a. Without a prefix there is no session: nothing starts, and the status is not 0. Neither if a signal comes meanwhile, which
# reaches prepare.sh and is waited for, even if that ends well. The next login works.
no_session() { # WANTED-STATUS SHELL [NAME=VALUE]...
    local want=$1 shell=$2 status=0
    shift 2
    rm -f "$tmp/out/"{ws.env,desktop,darling}
    env "$@" "$shell" "$launcher" 2> "$tmp/refuse.err" || status=$?
    [[ $status == "$want" && ! -e $tmp/out/ws.env && ! -e $tmp/out/desktop && ! -e $state/session/windowserver.pid ]] || fail "without a prefix: status $status"
    grep -q 'could not get the prefix ready, see ' "$tmp/refuse.err" || fail "what the user is told: $(cat "$tmp/refuse.err")"
    grep -q "the prefix is not ready status=$want: no session" "$cur/session.log" || fail 'session.log does not say that there is no prefix'
}
for shell in bash /bin/bash; do
    no_session 5 "$shell" FAKE_PREPARE=5
    for signal in TERM HUP; do
        rm -f "$tmp/out/"{preparing,tidied}
        (
            for _ in $(seq 1 100); do [[ -e $tmp/out/preparing ]] && break; sleep .1; done
            pkill "-$signal" -f "$launcher"
        ) &
        no_session 143 "$shell" FAKE_PREPARE=wait
        [[ -e $tmp/out/tidied ]] || fail "the launcher did not wait for prepare.sh after SIG$signal"
        wait
    done
done
rm -f "$tmp/out/ws.env"
status=0
FAKE_STATUS=3 bash "$launcher" || status=$?
[[ $status == 3 && -e $tmp/out/ws.env ]] || fail "the login after those that failed: status $status"
echo 'no session without a prefix ok'

# 1b. A user has one session at a time, and what a session leaves running does not count as one.
(
    exec 9>> "$state/session/lock"
    flock -n 9 || fail 'the lock is taken after the session'
    status=0
    bash "$launcher" 2> "$tmp/refuse.err" 9>&- || status=$?
    [[ $status == 1 && $(cat "$tmp/refuse.err") == *'has another session'* ]] || fail "a second session: status $status"
)
# What it starts gets a lock only if it has to outlast a launcher that was killed, and never Darling or the desktop's clients.
rm "$tmp/out/descriptors"
FAKE_MODE=ready FAKE_STATUS=0 bash "$launcher" || fail 'the session for the descriptors'
[[ $(sort -u "$tmp/out/descriptors") == $'darling\ndesktop.sh\nprepare.sh 8 9\nsugarplum-windowserver 9' ]] || fail "who has which lock: $(cat "$tmp/out/descriptors")"
echo 'one session at a time ok'

# 1c. install.sh and a session keep each other out.
refused() { # WORDS: a login that ends before anything happens
    local status=0
    rm -f "$tmp/out/prepare"
    bash "$launcher" 2> "$tmp/refuse.err" || status=$?
    [[ $status == 1 && ! -e $tmp/out/prepare && $(cat "$tmp/refuse.err") == *"$1"* ]] || fail "a login that should say '$1': status $status, $(cat "$tmp/refuse.err")"
}
locked() { (exec 7< "$tmp/lock"; ! flock -n 7); } # some session has it
locked && fail 'the lock is taken after the session'
(
    exec 7< "$tmp/lock"
    flock -n 7
    refused 'is being installed or removed'
)
mv "$tmp/lock" "$tmp/no-lock"
refused 'is not installed'
# An uninstall removes the file, with or without an install after it, when the launcher has already opened it.
mkdir "$tmp/racing"
for after in true 'touch "$lock"'; do
    mv "$tmp/no-lock" "$tmp/lock"
    printf '#!/usr/bin/env bash\nlock=%q\nif [[ -e $lock ]]; then mv "$lock" %q; %s; fi\nexec %q "$@"\n' "$tmp/lock" "$tmp/no-lock" "$after" "$(command -v flock)" > "$tmp/racing/flock"
    chmod +x "$tmp/racing/flock"
    PATH=$tmp/racing:$PATH refused 'was being removed'
done
rm -f "$tmp/no-lock"
[[ -e $tmp/lock ]] || fail 'no lock for the cases below'
echo 'install.sh and sessions ok'

# 2. SIGTERM is forwarded and the fake's status is returned. A stale socket is removed first.
rm -f "$tmp/out/darling" "$tmp/out/term" "$tmp/out/up" "$tmp/out/desktop" "$tmp/out/stopped"
: > "$state/session/windowserver.sock"
env -u SUGARPLUM_RUNTIME_OS_LOG_DEBUG FAKE_MODE=wait bash "$launcher" &
pid=$!
for _ in $(seq 1 100); do [[ -f $tmp/out/up && -s $tmp/out/desktop && -s $tmp/out/oslog ]] && break; sleep 0.1; done
[[ -f $tmp/out/up ]] || fail 'fake windowserver did not start'
locked || fail 'install.sh could run during a session'
[[ $(cat "$tmp/out/oslog") == "unset unset" ]] || fail "debug switches set without the flag files: $(cat "$tmp/out/oslog")"
cmp "$tmp/out/desktop" "$state/session/windowserver.pid" || fail 'wrong desktop compositor'
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
pid=
[[ $status == 7 ]] || fail "launcher returned $status after SIGTERM, expected 7"
[[ -f $tmp/out/term ]] || fail 'SIGTERM was not forwarded'
[[ -f $tmp/out/darling ]] || fail 'darling shutdown not run after SIGTERM'
[[ ! -e $state/session/windowserver.sock ]] || fail 'socket not removed after SIGTERM'
grep -qF 'received SIGTERM' "$state/session/current/session.log" || fail 'forwarding not logged'
[[ -f $tmp/out/stopped ]] || fail 'desktop supervisor did not stop'
echo 'desktop lifecycle and SIGTERM forwarding ok'

# 2a. The whole session is stopped at once: the compositor exits, and is reaped, while the launcher handles its own
# signal. Its status still counts, not the 143 of the interrupted wait. The compositor gets its signal only once the
# handler is held, else the first wait could return normally.
rm -f "$tmp/out/darling" "$tmp/out/term" "$tmp/out/up" "$tmp/out/desktop" "$tmp/out/stopped" "$tmp/out/holding"
env FAKE_MODE=wait bash "$launcher" &
pid=$!
for _ in $(seq 1 100); do [[ -f $tmp/out/up && -s $tmp/out/desktop ]] && break; sleep 0.1; done
[[ -f $tmp/out/up && -s $tmp/out/desktop ]] || fail 'the session to stop at once did not start'
: > "$tmp/out/hold"
kill -TERM "$pid"
for _ in $(seq 1 100); do [[ -e $tmp/out/holding ]] && break; sleep 0.1; done
[[ -e $tmp/out/holding ]] || fail 'the signal handler was not held'
kill -TERM "$(cat "$state/session/windowserver.pid")"
status=0
wait "$pid" || status=$?
pid=
[[ ! -e $tmp/out/holding ]] || fail 'the compositor was not reaped while the signal handler was held'
[[ $status == 7 ]] || fail "launcher returned $status after the compositor exited during the signal handler, expected 7"
grep -qF 'session end status=7' "$cur/session.log" || fail 'the status is not in session.log'
[[ -f $tmp/out/darling ]] || fail 'darling shutdown not run after the session was stopped at once'
[[ ! -e $state/session/windowserver.sock ]] || fail 'socket not removed after the session was stopped at once'
[[ -f $tmp/out/stopped ]] || fail 'desktop supervisor did not stop with the session'
echo 'compositor exit during the signal handler ok'

# 2b. The files os-log-debug and relay-debug turn the two debug switches on for the desktop clients, and server-debug that of the
# compositor. Their absence turns them off.
for flag in on off; do
    rm -f "$tmp/out/term" "$tmp/out/up" "$tmp/out/desktop" "$tmp/out/stopped" "$tmp/out/oslog"
    if [[ $flag == on ]]; then touch "$state/session/"{os-log,relay,server}-debug; else rm -f "$state/session/"{os-log,relay,server}-debug; fi
    # A value inherited from outside never counts: only the file does.
    outside=1
    if [[ $flag == on ]]; then outside=0; fi
    env SUGARPLUM_RUNTIME_OS_LOG_DEBUG="$outside" SUGARPLUM_RUNTIME_RELAY_DEBUG="$outside" FAKE_MODE=wait bash "$launcher" &
    pid=$!
    for _ in $(seq 1 100); do [[ -f $tmp/out/up && -s $tmp/out/oslog ]] && break; sleep 0.1; done
    [[ $(cat "$tmp/out/oslog") == $([[ $flag == on ]] && echo 1 1 || echo unset unset) ]] || fail "debug switches $flag: got $(cat "$tmp/out/oslog")"
    want=info
    if [[ $flag == on ]]; then want=info,sugarplum_windowserver=debug,sugarplum_windowserver_base=debug; fi
    grep -qxF "SUGARPLUM_LOG=$want" "$tmp/out/ws.env" || fail "the compositor's log filter, switches $flag: $(grep SUGARPLUM_LOG "$tmp/out/ws.env")"
    kill -TERM "$pid"
    wait "$pid" || true
    pid=
done
rm -f "$state/session/"{os-log,relay,server}-debug
echo 'the debug switches reach the desktop clients through their flag files ok'

# 2c. The desktop clients get the first entry of the first keyboard layout there is: the runner's file,
# SUGARPLUM_RUNTIME_KEYBOARD_LAYOUT, the XKB variables, us.
layout_of() { # SHELL FILE-CONTENT [NAME=VALUE]...: the layout they got
    local shell=$1 file=$2
    shift 2
    rm -f "$tmp/out/desktop" "$tmp/out/desktop-layout" "$state/session/keyboard-layout"
    if [[ -n $file ]]; then printf '%s\n' "$file" > "$state/session/keyboard-layout"; fi
    env FAKE_MODE=ready FAKE_STATUS=0 "$@" "$shell" "$launcher" || echo "status $?"
    cat "$tmp/out/desktop-layout" 2>/dev/null || true
}
shells=(bash)
if [[ -x /bin/bash && $(uname -s) == Darwin ]]; then shells+=(/bin/bash); fi # 3.2
want_layout() { # WANTED FILE-CONTENT [NAME=VALUE]...
    local want=$1 shell got
    shift
    for shell in "${shells[@]}"; do
        got=$(layout_of "$shell" "$@")
        [[ $got == "$want" ]] || fail "the layout under $shell with file '$1' and ${*:2}: got '$got', expected '$want'"
    done
}
want_layout us ''
grep -qF ' keyboard layout=us' "$cur/session.log" || fail 'the layout is not in session.log'
want_layout de de SUGARPLUM_RUNTIME_KEYBOARD_LAYOUT=fr XKB_DEFAULT_LAYOUT=es
want_layout fr '' 'SUGARPLUM_RUNTIME_KEYBOARD_LAYOUT= fr , de' XKB_DEFAULT_LAYOUT=es
want_layout de:nodeadkeys ' ' 'SUGARPLUM_RUNTIME_KEYBOARD_LAYOUT= ' XKB_DEFAULT_LAYOUT=de,us XKB_DEFAULT_VARIANT=nodeadkeys,
want_layout es '' XKB_DEFAULT_LAYOUT=es,us 'XKB_DEFAULT_VARIANT= '
want_layout us '' XKB_DEFAULT_LAYOUT= XKB_DEFAULT_VARIANT=dvorak
# No first entry: nothing starts.
want_layout 'status 1' ,de
rm -f "$state/session/keyboard-layout"
echo 'keyboard layout ok'

# 2d. The relay and the render server are gone from the prefix after every session, once Darling has shut down, and their launchd
# output is kept.
jobs_gone() { # LABEL
    local left
    [[ $(xargs < "$tmp/out/jobs-at-shutdown") == 'mach-relay render-server' ]] || fail "$1: a job was removed before Darling had shut down, or never installed: $(cat "$tmp/out/jobs-at-shutdown")"
    left=$(find "$prefix" -name 'org.sugarplum.*')
    [[ -z $left ]] || fail "$1: the session left $left"
    [[ $(cat "$cur/relay-launchd.log") == 'launchd says hello' ]] || fail "$1: the relay's launchd output was not kept"
    [[ $(cat "$cur/render-server-launchd.log") == 'QuartzCore says hello' ]] || fail "$1: the render server's launchd output was not kept"
}
session_status() { # NAME=VALUE...: run a session in the mode given there and print its status
    local status=0
    rm -f "$tmp/out/desktop" "$tmp/out/jobs-at-shutdown"
    env "$@" bash "$launcher" || status=$?
    echo "$status"
}
[[ $(session_status FAKE_MODE=ready FAKE_STATUS=0) == 0 ]] || fail 'a normal exit lost its status'
jobs_gone 'normal exit'
[[ $(session_status FAKE_MODE=ready FAKE_STATUS=5 FAKE_SHUTDOWN_STATUS=9) == 5 ]] || fail 'a failed shutdown replaced the status'
jobs_gone 'failed shutdown'
# The render server stopped, so the compositor ended the session: the same cleanup, and its status.
rm -f "$tmp/out/"{darling,stopped}
[[ $(session_status FAKE_MODE=ready FAKE_STATUS=4) == 4 ]] || fail 'a session without its render server lost the status 4'
jobs_gone 'render server stopped'
[[ -f $tmp/out/stopped && -s $tmp/out/darling && ! -e $state/session/windowserver.sock && ! -e $state/session/windowserver.pid ]] || fail 'a session without its render server is not cleaned up'
for want in 'windowserver exited status=4' 'cleanup: darling shutdown status=0' 'session end status=4'; do
    grep -qF -- "$want" "$cur/session.log" || fail "session.log lacks '$want' after the render server stopped"
done
rm -f "$tmp/out/desktop" "$tmp/out/jobs-at-shutdown"
env FAKE_MODE=wait bash "$launcher" &
pid=$!
for _ in $(seq 1 100); do [[ -s $tmp/out/desktop ]] && break; sleep 0.1; done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
pid=
[[ $status == 7 ]] || fail "the status after SIGTERM with the relay installed: $status"
jobs_gone SIGTERM
# Every process of the session is stopped at once, and the render server is gone before the compositor looks: that is no failure.
rm -f "$tmp/out/desktop" "$tmp/out/jobs-at-shutdown"
env FAKE_MODE=wait FAKE_TERM_STATUS=4 bash "$launcher" &
pid=$!
for _ in $(seq 1 100); do [[ -s $tmp/out/desktop ]] && break; sleep 0.1; done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
pid=
[[ $status == 0 ]] || fail "a session that was being ended has the status $status"
for want in 'windowserver exited status=4' 'session end status=0'; do
    grep -qF -- "$want" "$cur/session.log" || fail "session.log lacks '$want' after everything was stopped at once"
done
jobs_gone 'stopped at once'
# A cleanup that cannot run does not change the status.
mv "$payload/runtime/relay.sh" "$tmp/relay.sh"
[[ $(session_status FAKE_STATUS=6) == 6 ]] || fail 'a failed relay cleanup changed the status'
grep -q 'cleanup: Mach relay removal status=1' "$cur/session.log" || fail 'a failed relay cleanup is not logged'
[[ ! -e $prefix/System/Library/LaunchDaemons/org.sugarplum.render-server.plist ]] || fail 'the render server stays with a relay that could not be removed'
mv "$tmp/relay.sh" "$payload/runtime/relay.sh"
# Without the script that knows the render server, nothing starts.
mv "$payload/runtime/render-server.sh" "$tmp/render-server.sh"
rm -f "$tmp/out/ws.env"
[[ $(session_status FAKE_STATUS=6 2> "$tmp/refuse.err") == 1 && ! -e $tmp/out/ws.env ]] || fail 'a session without its render server'
grep -q 'could not find the render server' "$tmp/refuse.err" || fail "what the user is told: $(cat "$tmp/refuse.err")"
mv "$tmp/render-server.sh" "$payload/runtime/render-server.sh"
echo 'relay and render server cleanup ok'

# 3. The launcher is killed. As long as its compositor runs, there is no other session. A pid file alone, whose pid another
# program has by now, stops nobody.
rm -f "$tmp/out/up"
env FAKE_MODE=wait bash "$launcher" &
pid=$!
for _ in $(seq 1 100); do [[ -f $tmp/out/up && -s $state/session/windowserver.pid ]] && break; sleep 0.1; done
compositor=$(cat "$state/session/windowserver.pid")
kill -KILL "$pid"
wait "$pid" 2>/dev/null || true
pid=$compositor
refused 'has another session'
kill -KILL "$compositor"
pkill -TERM -f "$payload/runtime/desktop.sh" || true
# The fake one has a sleep, which goes on for a moment.
for _ in $(seq 1 100); do (exec 7>> "$state/session/lock"; flock -n 7) && break; sleep 0.1; done
sleep 30 &
pid=$!
echo "$pid" > "$state/session/windowserver.pid"
[[ $(session_status FAKE_STATUS=3) == 3 ]] || fail 'a pid file of before stops a login'
kill "$pid"
pid=
echo 'launcher that was killed ok'

# 4. The launcher also runs under the system bash 3.2 on macOS.
if [[ -x /bin/bash && $(uname -s) == Darwin ]]; then
    rm -f "$state/session/windowserver.pid"
    status=0
    FAKE_STATUS=5 /bin/bash "$launcher" || status=$?
    [[ $status == 5 ]] || fail "launcher under /bin/bash returned $status"
    echo 'launcher ok under /bin/bash'
fi
# A successful compositor exit must not mask a failed prefix shutdown.
status=0
FAKE_STATUS=0 FAKE_SHUTDOWN_STATUS=9 bash "$launcher" || status=$?
[[ $status == 9 ]] || fail "launcher masked shutdown status ($status)"
grep -qF 'darling shutdown status=9' "$cur/session.log" || fail 'shutdown status missing'

# Without a payload it says so, and starts nothing.
rm -f "$tmp/out/ws.env"
status=0
mkdir "$tmp/not-installed"
touch "$tmp/not-installed/lock"
SUGARPLUM_RUNTIME_PAYLOAD=$tmp/not-installed/payload bash "$launcher" 2> "$tmp/refuse.err" || status=$?
[[ $status == 1 && ! -e $tmp/out/ws.env && $(cat "$tmp/refuse.err") == *'Sugarplum is not installed'* ]] || fail "a session without a payload: status $status"

# 5. The desktop clients' script: the layout, the relay and the render server are in the prefix when Darling boots, no client starts
# before both serve, and one that does not start ends the session. ControlCenter and SystemUIServer are started again when they end, but
# never once the session ends.
desk=$tmp/desk
dpayload=$desk/payload
dprefix=$desk/.local/share/sugarplum/prefix
dlogs=$desk/logs
mkdir -p "$dpayload"/{bin,images} "$dprefix/System/Library/LaunchDaemons" "$desk/bin" "$desk/no-sleep"
cp -R "$runtime" "$dpayload/"
cp "$tmp/bin/id" "$desk/bin/"
echo job > "$dprefix/System/Library/LaunchDaemons/com.apple.runningboard.plist" # from prepare.sh
printf '/A/One\n/B/Two\n' > "$dpayload/images/calculator-boundary-selection.txt"
echo /F/Finder > "$dpayload/images/finder-images.txt"
echo /D/Dock > "$dpayload/images/dock-images.txt"
echo /S/SystemUI > "$dpayload/images/systemuiserver-images.txt"
echo /C/Control > "$dpayload/images/controlcenter-images.txt"
printf '%064d' 0 > "$desk/dsmos-key"
printf '#!/bin/sh\n' > "$desk/no-sleep/sleep"
# Records what it is asked to do, with what is there at that moment. The relay serves a while after the boot, and the render server
# a while after that. DESK_CONTROLCENTER and DESK_SYSTEMUISERVER say how each start of that app ends, one word for each: with a status, or
# with 1 after a `long` run. One without a word stays until the file gone is there, which stands for the end of its connection.
cat > "$desk/bin/darling" <<'STUB'
#!/usr/bin/env bash
relay=$DPREFIX/System/Library/LaunchDaemons/org.sugarplum.mach-relay.plist
render=$DPREFIX/System/Library/LaunchDaemons/org.sugarplum.render-server.plist
layout=$(echo "$DPREFIX"/Users/*/Library/Preferences/com.apple.HIToolbox.plist)
case "$*" in
    'shell uname -a')
        echo "boot relay=$([[ -s $relay ]] && echo yes) render=$([[ -s $render ]] && echo yes) layout=$([[ -s $layout ]] && echo yes)" >> "$DESK_OUT/steps"
        if [[ -n ${DESK_BLOCKED:-} ]]; then touch "$DESK_OUT/$DESK_BLOCKED"; fi
        if [[ -z ${DESK_NO_RELAY:-} ]]; then (sleep "${DESK_DELAY:-1}"; echo 'serving a service port' > "$DESK_OUT/mach-relay.log") > /dev/null 2>&1 & fi
        if [[ -z ${DESK_NO_RENDER:-} ]]; then (sleep "${DESK_DELAY:-2}"; echo 'render server ready' > "$DESK_OUT/render-server.log") > /dev/null 2>&1 & fi ;;
    'shell sw_vers') printf 'BuildVersion:\t20G1443\n' ;;
    'shell /usr/bin/env '*)
        for arg; do case $arg in */Contents/MacOS/*) name=${arg##*/} ;; esac; done
        printf '%s\n' "${@:3}" > "$DESK_OUT/$name.args"
        number=$(($(grep -c "^$name " "$DESK_OUT/steps") + 1))
        echo "$name serving=$(cat "$DESK_OUT"/{mach-relay,render-server}.log 2>/dev/null | wc -l | tr -d ' ') finder=$([[ -s $DESK_OUT/Finder/host.pid ]] && echo yes)" >> "$DESK_OUT/steps"
        echo "start $number"
        case $name in
            ControlCenter) read -ra ends <<< "${DESK_CONTROLCENTER:-}" ;;
            SystemUIServer) read -ra ends <<< "${DESK_SYSTEMUISERVER:-}" ;;
            *) ends=() ;;
        esac
        case ${ends[number - 1]:-} in
            long) sleep 3; exit 1 ;;
            ?*) exit "${ends[number - 1]}" ;;
        esac
        while [[ ! -e $DESK_OUT/gone ]]; do sleep .1; done
        exit 1 ;;
esac
STUB
chmod +x "$desk/bin/darling" "$desk/no-sleep/sleep"
# Bound by its name alone, since the whole path can be too long for a socket.
(cd "$desk" && python3 -I -c 'import socket; socket.socket(socket.AF_UNIX).bind("ws.sock")')
desk_env=("HOME=$desk" "SUGARPLUM_RUNTIME_PAYLOAD=$dpayload" SUGARPLUM_RUNTIME_APPLE=/opt/apple "SUGARPLUM_RUNTIME_KEY=$desk/dsmos-key"
    "DESK_OUT=$dlogs" "PATH=$desk/bin:$PATH")
# Like a session, but with a shorter pause before a restart, and a run of 2 s is a long one.
limits() { # PAUSE
    sed -i.bak "s/^restart_pause=.*/restart_pause=$1 restart_limit=3 long_run=2/" "$dpayload/runtime/desktop.sh"
}
grep -qxF 'restart_pause=2 restart_limit=3 long_run=60' "$dpayload/runtime/desktop.sh" || fail 'the limits of the restarts'
limits .5
# Starts it, with a compositor, which is $pid. The output is in $desk/out. With $zombie, nobody asks for the compositor's status.
zombie=
start_desktop() { # NAME=VALUE...
    rm -rf "$dlogs"
    mkdir "$dlogs"
    if [[ -n $zombie ]]; then
        python3 -I -c 'import subprocess, time; print(subprocess.Popen(["sleep", "60"]).pid, flush=True); time.sleep(60)' > "$desk/compositor" &
        holder=$!
        until [[ -s $desk/compositor ]]; do sleep .1; done
        pid=$(cat "$desk/compositor")
        : > "$desk/compositor"
    else
        sleep 60 &
        pid=$!
    fi
    env "${desk_env[@]}" "$@" bash "$dpayload/runtime/desktop.sh" "$dlogs" "$desk/ws.sock" "$pid" de > "$desk/out" 2>&1 &
    desktop_pid=$!
}
# Waits for its end: its status is in $desktop_status, and $compositor says if that still runs.
desktop_ended() {
    desktop_status=0
    wait "$desktop_pid" || desktop_status=$?
    desktop_pid=
    compositor=stopped
    if [[ $(ps -o stat= -p "$pid" || true) == [!Z]* ]]; then compositor=up; kill "$pid"; fi
    if [[ -n $zombie ]]; then
        kill "$holder"
        wait "$holder" 2>/dev/null || true
        holder=
    else
        wait "$pid" 2>/dev/null || true
    fi
    pid=
}
run_desktop() { start_desktop "$@"; desktop_ended; } # NAME=VALUE...
started() { [[ $(grep -c "^$1 " "$dlogs/steps" 2>/dev/null) == "$2" ]]; } # APP TIMES
both_started() { started ControlCenter 1 && started SystemUIServer 1; }
says() { grep -qxF "$1" "$desk/out"; } # LINE
wait_until() { # WHAT COMMAND...
    local what=$1 _
    shift
    for _ in $(seq 1 150); do
        if "$@"; then return 0; fi
        sleep .1
    done
    fail "$what: $(cat "$desk/out" "$dlogs/steps")"
}
# The launcher's signal ends it at once, with the two apps and a pause. Nothing of it may be left, or Darling could boot again.
stop_desktop() {
    local began=$SECONDS left
    kill -TERM "$desktop_pid"
    desktop_ended
    [[ $desktop_status == 0 && $compositor == up ]] || fail "the desktop script ended with $desktop_status, and the compositor is $compositor: $(cat "$desk/out")"
    ((SECONDS - began < 4)) || fail "it took $((SECONDS - began)) s to stop the desktop script"
    sleep .2 # until the apps have got their signal
    left=$(pgrep -lf "$desk/bin/darling|$dpayload/runtime/desktop.sh|^sleep 7\.25" || true)
    [[ -z $left ]] || fail "the desktop script leaves $left"
}
start_desktop
wait_until 'not all clients start' both_started
stop_desktop
[[ $(head -1 "$dlogs/steps") == 'boot relay=yes render=yes layout=yes' && $(sed 1d "$dlogs/steps" | sed 's/ finder=.*//' | LC_ALL=C sort) == $'ControlCenter serving=2\nDock serving=2\nFinder serving=2\nSystemUIServer serving=2' ]] ||
    fail "the order of the desktop's steps: $(cat "$dlogs/steps")"
[[ $(grep -cE '^(ControlCenter|SystemUIServer) .* finder=yes$' "$dlogs/steps") -eq 2 ]] || fail "ControlCenter or SystemUIServer starts before Finder: $(cat "$dlogs/steps")"
grep -q '^KEYBOARD_LAYOUT layout=de source=com.apple.keylayout.German$' "$desk/out" || fail "the apps' layout is not the one given: $(cat "$desk/out")"
# Finder and Dock are on Apple's SkyLight, with the libraries that every app gets. Calculator, which
# RunningBoard starts, has its output in its own directory.
apple_images=/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:/System/Library/PrivateFrameworks/WatchdogClient.framework/Versions/A/WatchdogClient:/System/Library/PrivateFrameworks/login.framework/login
inserts=/usr/lib/libdarling_crash_trace.dylib:/usr/lib/libaqua-app-metadata-test.dylib
app_inserts=/usr/lib/libsugarplum-preference-access.dylib:/usr/lib/libsugarplum-mounted-volumes.dylib:/usr/lib/libsugarplum-software-opencl.dylib:/usr/lib/libsugarplum-system-gaps.dylib
# A client's whole command line, but for the start of its image list.
expect_client() { # NAME IMAGES INSERTS [ARGUMENT...]
    local name=$1 images=$2 more=$3
    shift 3
    sed "s|^\\(DARLING_DYLD_CACHE_PROBE_IMAGE\\)=.*\\(:/A/One:/B/Two:$images\\)\$|\\1=...\\2|" "$dlogs/$name.args" > "$desk/client"
    {
        cat <<ARGS
DYLD_PRINT_LIBRARIES=1
DYLD_SHARED_REGION=private
DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot/opt/apple/dyld
DARLING_DYLD_CACHE_PROBE_IMAGE=...:/A/One:/B/Two:$images
OBJC_DISABLE_PREOPTIMIZATION=YES
DYLD_INSERT_LIBRARIES=$inserts$more:$app_inserts
DARLING_DSMOS_KEY=$(cat "$desk/dsmos-key")
/System/Library/CoreServices/$name.app/Contents/MacOS/$name
-NSUseRemoteSavePanel
NO
-ApplePersistenceIgnoreState
YES
ARGS
        if (($#)); then printf '%s\n' "$@"; fi
    } | diff - "$desk/client" || fail "$name's command line is not the one expected"
}
libexec=/usr/local/libexec
expect_client Finder "/F/Finder:$apple_images" ":$libexec/libapple-db-shim.dylib" -QuitMenuItem YES
# Dock has its own shims before those.
expect_client Dock "/F/Finder:/D/Dock:$apple_images" \
    ":$libexec/libapple-db-shim.dylib:$libexec/libapple-icons-cache.dylib:$libexec/libapple-dock-prefs-shim.dylib"
# SystemUIServer has no menu extras unless a test run wants some.
expect_client SystemUIServer "/F/Finder:/D/Dock:/S/SystemUI:$apple_images" ":$libexec/libapple-db-shim.dylib"
# ControlCenter also gets STUB_VERBOSE, and TZ where the machine has a zone.
grep -qxF STUB_VERBOSE=1 "$dlogs/ControlCenter.args" || fail "ControlCenter's environment lacks STUB_VERBOSE=1"
sed -i.bak -E '/^(STUB_VERBOSE|TZ)=/d' "$dlogs/ControlCenter.args"
expect_client ControlCenter "/F/Finder:/D/Dock:/S/SystemUI:/C/Control:$apple_images" ":$libexec/libapple-db-shim.dylib"
grep -qxF "SUGARPLUM_RBS_CHILD_LOG=/Volumes/SystemRoot$dlogs/calculator/app.log" "$dprefix/var/db/sugarplum-runningboard.env" || fail "Calculator's output does not go to calculator/app.log"
# What names a user names carol, and nobody else has a home there.
for each in HOME=/Users/carol USER=carol LOGNAME=carol; do
    grep -qxF "$each" "$dprefix/var/db/sugarplum-runningboard.env" || fail "RunningBoard's environment lacks $each"
done
[[ $(ls "$dprefix/Users") == carol && -s $dprefix/Users/carol/Library/Preferences/com.apple.dock.plist ]] || fail "the Dock's preferences are not carol's: $(find "$dprefix/Users")"
python3 -I - "$dprefix/System/Library/LaunchDaemons/org.sugarplum.mach-relay.plist" "$desk/ws.sock" "$dlogs/mach-relay.log" <<'PY' || fail "the relay's job has the wrong socket or log"
import plistlib, sys
env = plistlib.load(open(sys.argv[1], "rb"))["EnvironmentVariables"]
got = [env["SUGARPLUM_MACH_RELAY_SOCKET"], env["SUGARPLUM_MACH_RELAY_LOG_FILE"]]
sys.exit(got != ["/Volumes/SystemRoot" + path for path in sys.argv[2:]])
PY
# What RunningBoard gives the apps that it starts: the same libraries, and a log filter for none of them.
rbs=$dprefix/var/db/sugarplum-runningboard.env
grep -qxF "DYLD_INSERT_LIBRARIES=$inserts:$libexec/libapple-db-shim.dylib:$app_inserts" "$rbs" || fail "the libraries of the apps that RunningBoard starts: $(cat "$rbs")"
if grep '^SUGARPLUM_' "$rbs" | grep -v '^SUGARPLUM_RBS_CHILD_LOG=' >&2; then fail 'RunningBoard gives its apps settings that none of them reads'; fi
# Without a render server nothing can be drawn, so the session ends, and no client is started.
run_desktop DESK_NO_RENDER=1 PATH="$desk/no-sleep:$desk/bin:$PATH"
[[ $desktop_status != 0 && $compositor == stopped ]] || fail "a render server that does not start leaves the session up (status $desktop_status)"
grep -q 'the render server did not start' "$desk/out" || fail "a render server that does not start is not reported: $(cat "$desk/out")"
[[ $(cat "$dlogs/steps") == 'boot relay=yes render=yes layout=yes' ]] || fail 'a client was started without the render server'
run_desktop DESK_NO_RELAY=1 PATH="$desk/no-sleep:$desk/bin:$PATH"
[[ $desktop_status != 0 && $compositor == stopped ]] || fail "a relay that does not start leaves the session up (status $desktop_status)"
grep -q 'the Mach relay did not start' "$desk/out" || fail 'a relay that does not start is not reported'
[[ $(cat "$dlogs/steps") == 'boot relay=yes render=yes layout=yes' ]] || fail 'a client was started without the relay'
echo 'desktop clients ok'

# 5a. The menu extras of a test run. A name that could lead to another file is left out.
extras_file=$desk/.local/state/sugarplum/session/menu-extras
mkdir -p "${extras_file%/*}"
with_extras() { # CONTENT [ARGUMENT...]: what SystemUIServer gets
    printf %s "$1" > "$extras_file"
    shift
    start_desktop DESK_DELAY=0
    wait_until 'not all clients start' both_started
    stop_desktop
    expect_client SystemUIServer "/F/Finder:/D/Dock:/S/SystemUI:$apple_images" ":$libexec/libapple-db-shim.dylib" "$@"
}
menus='/System/Library/CoreServices/Menu Extras'
with_extras $'Eject\nTimeMachine\n' -menuExtras "(\"$menus/Eject.menu\",\"$menus/TimeMachine.menu\")"
if grep -q 'menu extra' "$desk/out"; then fail "good names are refused: $(cat "$desk/out")"; fi
with_extras $'../Evil\nEject' -menuExtras "(\"$menus/Eject.menu\")"
says "no menu extra has the name '../Evil', which is in $extras_file" || fail "a bad name is not reported: $(cat "$desk/out")"
with_extras $'Eject.menu"\n'
rm "$extras_file"
echo 'menu extras ok'

# 5b. An app that ends is started again, and the logs of each start stay. The other one and the session go on.
start_desktop DESK_DELAY=0 DESK_CONTROLCENTER='3 0'
wait_until 'ControlCenter is not started again' started ControlCenter 3
for each in '3: starting it again (1 of 3)' '0: starting it again (2 of 3)'; do
    says "ControlCenter ended with status $each" || fail "the restarts are not logged: $(cat "$desk/out")"
done
wait_until 'the newest start has no log' grep -qx 'start 3' "$dlogs/ControlCenter/app.log"
[[ $(cat "$dlogs"/ControlCenter-{1,2}/app.log) == $'start 1\nstart 2' && ! -e $dlogs/ControlCenter-3 ]] || fail "the logs of the starts: $(ls "$dlogs")"
started SystemUIServer 1 || fail 'SystemUIServer was started again with ControlCenter'
stop_desktop
# It gives up after three restarts in a row, and the rest goes on.
start_desktop DESK_DELAY=0 DESK_SYSTEMUISERVER='9 9 9 9'
wait_until 'it does not give up' says 'SystemUIServer ended with status 9 after 3 restarts in a row: giving up'
sleep 1
if ! started SystemUIServer 4 || ! started ControlCenter 1; then fail "the starts until it gives up: $(cat "$dlogs/steps")"; fi
stop_desktop
# After a long run the count starts again.
start_desktop DESK_DELAY=0 DESK_CONTROLCENTER='1 1 long 1 1 1'
wait_until 'it does not give up after a long run' says 'ControlCenter ended with status 1 after 3 restarts in a row: giving up'
started ControlCenter 6 || fail "the starts with a long run: $(cat "$dlogs/steps")"
stop_desktop
# One that cannot even be started, since its log folder cannot be made.
start_desktop DESK_DELAY=0 DESK_BLOCKED=ControlCenter
wait_until 'ControlCenter does not start after a failure' both_started
says 'ControlCenter ended with status 1: starting it again (1 of 3)' || fail "a failed start is not logged: $(cat "$desk/out")"
stop_desktop
# Nor does a list of images that is missing end the session.
mv "$dpayload/images/controlcenter-images.txt" "$desk/"
start_desktop DESK_DELAY=0
wait_until 'not all clients start without a list' both_started
stop_desktop
mv "$desk/controlcenter-images.txt" "$dpayload/images/"
echo 'restarts ok'

# 5c. A logout: the compositor is gone, and the apps end before the launcher's signal comes. None is started again, also if nobody has asked
# for the compositor's status yet.
for zombie in '' yes; do
    start_desktop DESK_DELAY=0
    wait_until 'not all clients start' both_started
    kill "$pid"
    touch "$dlogs/gone"
    desktop_ended
    [[ $desktop_status == 0 && $compositor == stopped ]] || fail "the desktop script after the compositor: status $desktop_status"
    both_started || fail "an app was started after the compositor had ended (zombie: $zombie): $(cat "$dlogs/steps")"
    if grep -q ' ended with status ' "$desk/out"; then fail "a logout is taken for a crash: $(cat "$desk/out")"; fi
done
zombie=
# The signal comes in the pause before a restart.
limits 7.25
start_desktop DESK_DELAY=0
wait_until 'not all clients start' both_started
touch "$dlogs/gone"
pauses() { [[ $(pgrep -f '^sleep 7\.25' | wc -l) -eq 2 ]]; }
wait_until 'no pause before the restarts' pauses
stop_desktop
both_started || fail "an app was started after the signal: $(cat "$dlogs/steps")"
echo 'the apps at a logout ok'

# 6. The runner leaves the layout as a file for the launcher, or removes it, once finish() and the watchdog are there to
# remove it after the run. It checks the binaries once the relay serves. For another user it does all of it as that user.
runner=$here/sugarplum-vm-sddm-session.sh
[[ $(sed -n '/^log "watchdog started /,$p' "$runner" | grep -c '^session_file keyboard-layout "${SUGARPLUM_HARNESS_KEYBOARD_LAYOUT:-}"$') == 1 ]] || fail 'the runner does not write the layout after it has started the watchdog'
[[ $(sed -n '/^log "watchdog started /,$p' "$runner" | grep -c '^session_file menu-extras "$menu_extras"$') == 1 ]] || fail 'the runner does not write the menu extras after it has started the watchdog'
# Only controlcenter has some: every other mode removes the file.
[[ $(grep -cE '^ *menu_extras=' "$runner") == 2 ]] && grep -q '^menu_extras= ' "$runner" && [[ $(grep -A1 'if .*mode == controlcenter .*; then$' "$runner") == *"menu_extras=\$'Eject\\nTimeMachine'"* ]] ||
    fail 'which modes have menu extras'
eval "$(sed -n '/^session_file() {/,/^}/p' "$runner")"
sudo() { [[ "$1 $2 $3 $4" == '-A -u dave -H' ]] || return 9; echo dave >> "$tmp/out/as"; "${@:5}"; }
for as_user in '' 'sudo -A -u dave -H'; do
    read -ra as_user <<< "$as_user"
    session=$tmp/runner-session
    rm -rf "$session" "$tmp/out/as"
    session_file keyboard-layout ''
    [[ ! -e $session ]] || fail 'the folder of a session is there before the first login'
    session_file keyboard-layout "de:neo 'x'"
    [[ $(cat "$session/keyboard-layout") == "de:neo 'x'" && $(stat -c %a "$session") == 700 ]] || fail "the runner's layout file: $(cat "$session/keyboard-layout")"
    session_file keyboard-layout ''
    [[ ! -e $session/keyboard-layout ]] || fail 'the layout file is not removed'
    [[ $(sort -u "$tmp/out/as" 2>/dev/null || true) == "${as_user[3]:-}" ]] || fail "the layout file as ${as_user[*]:-the same user}"
done
unset -f sudo
as_user=()
# Whose session it is, from the runner's own lines.
session_of_user() { # NAME=VALUE...
    env PATH="$tmp/bin:$PATH" HOME=/home/carol "$@" bash -c '
        id() { case $1 in -un) echo carol ;; -u) echo "uid of $2" ;; esac; }
        getent() { echo "$2:x:1:1::/home/$2:/bin/sh"; }
        eval "$(sed -n "/^session_user=/,/^if .* as_user=/p" "$1")"
        echo "$session_user $session_password $session_uid $prefix $sock ${as_user[*]}"' _ "$runner"
}
[[ $(session_of_user) == 'carol 123456 uid of carol /home/carol/.local/share/sugarplum/prefix /home/carol/.local/state/sugarplum/session/windowserver.sock ' ]] || fail "the runner's own session: $(session_of_user)"
[[ $(session_of_user SUGARPLUM_HARNESS_SESSION_USER=dave SUGARPLUM_HARNESS_SESSION_PASSWORD=pw) == 'dave pw uid of dave /home/dave/.local/share/sugarplum/prefix /home/dave/.local/state/sugarplum/session/windowserver.sock sudo -A -u dave -H' ]] ||
    fail "another user's session: $(session_of_user SUGARPLUM_HARNESS_SESSION_USER=dave)"
finish_run() { # [RM-STATUS [WSLOG-LINE]]: the steps of finish() in a run with a session, and its last line
    set +o pipefail # the caller looks at the output only
    (
        set -e # as in the runner; $() turns it off
        session=$tmp/runner-session logs=$tmp/runner-logs rm_status=${1:-0} new_id=7 ended=0
        ws_logdir='' work=$HOME/sugarplum-work as_user=() watchdog_file=$tmp/no-watchdog stock=stock before_dyld=same results=()
        mkdir -p "$session" "$logs"
        echo de > "$session/keyboard-layout"
        echo Eject > "$session/menu-extras"
        rm -rf "$logs/session"
        if [[ -n ${2:-} ]]; then mkdir "$logs/session"; echo "$2" > "$logs/session/windowserver.log"; fi
        session_verdict() { :; }
        log() { :; }
        sleep() { :; }
        ws_alive() { return 1; }
        launcher_alive() { return 1; }
        session_exists() { ((!ended)); }
        finish_wallet_helper() { :; }
        sudo() { ended=1; echo ended; }
        restore_state_conf() { echo state.conf; }
        ensure_kde() { echo kde; }
        greeter_pids() { :; }
        dump_sessions() { :; }
        stat() { echo same; }
        rm() { echo "rm $*"; ((rm_status == 0)) || return "$rm_status"; command rm "$@"; }
        eval "$(sed -n '/^session_file() {/,/^}/p; /^finish() {/,/^}/p' "$runner")"
        finish
    ) | grep -avE '^(SKIP|Stock)' | xargs
}
got=$(finish_run)
[[ $got == "ended state.conf kde $(printf "rm -f $tmp/runner-session/%s " keyboard-layout menu-extras os-log-debug relay-debug server-debug)SDDM_SESSION_CHECK PASS" ]] || fail "finish(): $got"
[[ -z $(ls "$tmp/runner-session") ]] || fail "finish() leaves $(ls "$tmp/runner-session")"
got=$(finish_run 1)
[[ $got == *'server-debug SDDM_SESSION_CHECK PASS' ]] || fail "finish() stops when a session file cannot be removed: $got"
# A session that ended because its render server stopped fails the run. At a logout the compositor's log ends in another way.
got=$(finish_run 0 'INFO x: exiting reason=SIGTERM')
[[ $got == *'SDDM_SESSION_CHECK PASS' ]] || fail "finish() after a logout: $got"
got=$(finish_run 0 'ERROR x: the render server stopped: ending the session')
[[ $got == *'FAIL the render server stopped during the session'*'SDDM_SESSION_CHECK FAIL (rc=1)' ]] || fail "finish() after the render server stopped: $got"
# The watchdog of a runner that is gone, with a state.conf that cannot be restored and no KDE session to return to.
(
    session=$tmp/runner-session saved=$tmp/state.conf.saved
    echo de > "$session/keyboard-layout"
    echo Eject > "$session/menu-extras"
    for f in "$saved" "$saved.owner" "$saved.mode"; do echo x > "$f"; done
    sudo() { echo "$*" > "$SUDO_ASKPASS"; return 1; }
    export -f sudo
    true &
    gone=$!
    wait "$gone"
    bash -c "$(sed -n "/^setsid bash -c '$/,/^' watchdog /p" "$runner" | sed '1d;$d')" watchdog "$tmp/watchdog.pid" "$gone" 0 "$saved" state.conf "$session" "$tmp/out/sudo" '' || true
    [[ $(cat "$tmp/out/sudo") == *"$saved state.conf" ]] || fail 'the watchdog does not restore state.conf'
    [[ -z $(ls "$session") ]] || fail "the watchdog leaves $(ls "$session")"
)
[[ $(sed -n '/^step_e() {/,/^}/p' "$runner" | grep -oE 'wait_for .the Mach relay. .*relay_serving|aqua_check_binaries' | awk '{print $1}' | xargs) == 'wait_for aqua_check_binaries' ]] \
    || fail 'the runner checks the binaries before the relay serves'
# What a logout leaves: a Mac program of that user, and a Darling with that user's prefix.
left_of() { # PROGRAMS SERVERS: what the runner says is left, when `ps` prints these
    (
        session_user=dave prefix=/home/dave/prefix programs=$1 servers=$2
        ps() { case $* in '-u dave -o pid=,comm=') echo "$programs" ;; '-C darlingserver -o pid=,args=') echo "$servers" ;; *) fail "ps $*" ;; esac; }
        eval "$(sed -n '/^left_after_logout() {/,/^}/p' "$runner")"
        left_after_logout | xargs
    )
}
left=$(left_of $' 5 bash\n 6 kwin_wayland' ' 7 /opt/image/bin/darlingserver /home/carol/prefix 1000 1000')
[[ -z $left ]] || fail "after a good logout: $left"
[[ $(left_of '' ' 7 darlingserver /home/dave/prefix 1001 1001') == 'darlingserver 7' ]] || fail 'a Darling that was booted again passed'
[[ $(left_of $' 5 bash\n 42 mldr' '') == 'mldr 42' ]] || fail 'a Mac program that is left passed'
# Whether the apps of the menu bar still run, and never ended. $ran and $logged are the processes and the earlier logs.
apps_run() {
    (
        log() { echo "$*"; }
        menu_bar_app() { printf %s "${ran[$1]}"; }
        earlier_starts() { printf %s "$logged"; }
        eval "$(sed -n '/^menu_bar_apps_run() {/,/^}/p' "$here/sugarplum-vm-session-login.sh")"
        menu_bar_apps_run && echo ok
    ) || true
}
declare -A ran=([ControlCenter]=41 [SystemUIServer]=42)
logged=
[[ $(apps_run) == ok ]] || fail "two apps that run: $(apps_run)"
logged=ControlCenter-1
[[ $(apps_run) == 'started again, see the logs in ControlCenter-1' ]] || fail "an app that was started again passed: $(apps_run)"
logged=
ran[SystemUIServer]=
[[ $(apps_run) == 'SystemUIServer does not run once: no process' ]] || fail "an app that is gone passed: $(apps_run)"
echo 'runner ok'

# 7. The runner's verdict on the apps on Apple's SkyLight, from the session's logs. finish() judges only the apps that were
# started, and fails the run for a wrong SkyLight or a wrong layout of Calculator's, not for a degraded result.
stage=$tmp/stage payload=$tmp/stage/payload
work=$tmp/verdict-work
mkdir -p "$stage/payload"
ln -s "$here"/sugarplum-vm-* "$stage/"
ln -s "$runtime" "$stage/payload/runtime"
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$here/sugarplum-vm-relay.sh"
# shellcheck source=harness/tests/sugarplum-vm-apple-skylight.sh
source "$here/sugarplum-vm-apple-skylight.sh"
eval "$(sed -n '/^session_verdict() {/,/^}/p' "$runner")"
# The lines of finish() that call it, from the status RC on.
finish_status() { # RC: the output, and the status the run would exit with as the last line
    local rc=$1
    eval "$(sed -n '/^    if \[\[ -d $logs\/session \]\]; then$/,/^    fi$/p' "$runner")"
    echo "rc=$rc"
}
logs=$tmp/verdict
session_logs=$logs/session
other=B6B28367-511E-3573-A48B-ABB3C25BD484
declare -A pids=([Dock]=100 [Finder]=400 [calculator]=200 [textedit]=300 [SystemUIServer]=500 [ControlCenter]=600)
session_of() { # LAYOUT APP-DIR...: a good session with this layout, in which these apps were started
    local layout=$1 app pid
    shift
    rm -rf "$logs"
    mkdir -p "$session_logs"
    echo "2026-01-01 00:00:00 keyboard layout=$layout" > "$session_logs/session.log"
    for app; do
        pid=${pids[$app]}
        mkdir "$session_logs/$app"
        echo "dyld: loaded: <$apple_skylight_uuid> /System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight" > "$session_logs/$app/app.log"
        echo "INFO x: Mach connection pid=$pid cid=6$pid bundle=com.apple.${app,,} flags=0
INFO x: window flushed pid=$pid wid=$pid pos=(0,0) size=1x1 seq=1
DEBUG x: texture upload pid=$pid wid=$pid width=1
DEBUG x: key translation layout pid=$pid letters=qwertyuiop" >> "$session_logs/windowserver.log"
    done
    # The second Calculator of a desktop run.
    echo 'INFO x: Mach connection pid=201 cid=6201 bundle=com.apple.calculator flags=0' >> "$session_logs/windowserver.log"
}
window_list() { # LABEL APP-DIR...: a saved window list with a window of each of these apps, Finder's with a folder in it
    local label=$1 app level windows=
    shift
    for app; do
        level=0
        case $app in Dock) level=20 ;; SystemUIServer|ControlCenter) level=25 ;; esac
        windows+="${windows:+,}{\"number\":${pids[$app]},\"owner_pid\":${pids[$app]},\"level\":$level,\"title\":\"FinderTest\",\"onscreen\":true,\"ordered_in\":true,\"tags\":0,\"connection\":1,\"bounds\":{\"x\":0,\"y\":0,\"w\":9,\"h\":9}}"
    done
    echo "{\"count\":$#,\"windows\":[$windows]}" > "$session_logs/aw-$label.json"
}
desktop_run() { # [LAYOUT]: a whole desktop run, which quits Calculator and TextEdit after their lists. SystemUIServer has no window
    mode=desktop
    session_of "${1:-us}" Dock Finder ControlCenter SystemUIServer calculator textedit
    window_list desktop Dock Finder ControlCenter
    window_list finder Dock Finder
    window_list calculator Dock Finder calculator
    window_list textedit-ready Dock Finder calculator textedit
}
verdict() { finish_status "${1:-0}" 2>&1 | grep -aE '^(APPLE_SKYLIGHT_(IMAGE|LAYOUT|RESULT)|FAIL|rc=)' | sed "s/images=.*//;s/pid=.* expected/expected/"; }
expect_verdict() { # LABEL WANTED [RC]
    local got
    got=$(verdict "${3:-0}")
    [[ $got == "$2" ]] || fail "$1: $got"
}
images=$'APPLE_SKYLIGHT_IMAGE app=calculator skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=finder skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=textedit skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=dock skylight=apple \n'
images+=$'APPLE_SKYLIGHT_IMAGE app=controlcenter skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=systemuiserver skylight=apple \n'
us_layout=$'APPLE_SKYLIGHT_LAYOUT app=calculator expected=qwertyuiop\n'
failed=$'FAIL the verdict on the apps on Apple\'s SkyLight\n'
desktop_run
expect_verdict 'a good desktop run' "$images$us_layout"$'APPLE_SKYLIGHT_RESULT ok reasons=none\nrc=0'
grep -q '^== last 30 relay lines' "$session_logs/apple-skylight-report.txt" || fail 'no report in the copy of the session logs'
tail -1 "$session_logs/apple-skylight-report.txt" | grep -q '^APPLE_SKYLIGHT_RESULT ok ' || fail 'the report does not end with the result'
expect_verdict 'a run that had failed keeps its status' "$images$us_layout"$'APPLE_SKYLIGHT_RESULT ok reasons=none\nrc=3' 3
# Another SkyLight in one of the apps.
for app in calculator Dock Finder textedit ControlCenter SystemUIServer; do
    desktop_run
    sed -i.bak "s/$apple_skylight_uuid/$other/" "$session_logs/$app/app.log"
    [[ $(verdict) == *"app=${app,,} skylight=not-apple"*"$failed"'rc=1' ]] || fail "another SkyLight in $app passed: $(verdict)"
    [[ $(verdict 3) == *rc=3 ]] || fail "another SkyLight in $app replaced the status"
done
# Calculator's layout, against that of the session.
desktop_run de
expect_verdict 'a US Calculator in a German session' "$images"$'APPLE_SKYLIGHT_LAYOUT app=calculator expected=qwertzuiop\nAPPLE_SKYLIGHT_RESULT degraded reasons=layout:qwertyuiop\n'"$failed"'rc=1'
sed -i.bak 's/qwertyuiop/qwertzuiop/' "$session_logs/windowserver.log"
expect_verdict 'a German Calculator' "$images"$'APPLE_SKYLIGHT_LAYOUT app=calculator expected=qwertzuiop\nAPPLE_SKYLIGHT_RESULT ok reasons=none\nrc=0'
desktop_run fr
[[ $(verdict) == *$'expected=none\nAPPLE_SKYLIGHT_RESULT ok reasons=none\nrc=0' ]] || fail "a layout that is not checked: $(verdict)"
# A degraded result does not fail the run: an unknown routine, a window that was not there, and Finder's folder.
desktop_run
echo 'INFO x: unhandled routine=HWCaptureWindowListToIOSurface id=1' >> "$session_logs/windowserver.log"
[[ $(verdict) == *$'RESULT ok reasons=none\nrc=0' ]] || fail "the known unhandled routine: $(verdict)"
echo 'INFO x: unhandled routine=SomethingNew id=1' >> "$session_logs/windowserver.log"
[[ $(verdict) == *$'RESULT degraded reasons=unhandled:SomethingNew\nrc=0' ]] || fail "an unknown routine: $(verdict)"
desktop_run
window_list textedit-ready Dock Finder
[[ $(verdict) == *$'RESULT degraded reasons=textedit:not-visible,textedit:not-drawn\nrc=0' ]] || fail "TextEdit without a window: $(verdict)"
desktop_run
window_list desktop Finder ControlCenter
[[ $(verdict) == *$'RESULT degraded reasons=dock:not-visible,dock:not-drawn\nrc=0' ]] || fail "Dock without a window: $(verdict)"
desktop_run
window_list desktop Dock Finder
[[ $(verdict) == *$'RESULT degraded reasons=controlcenter:not-visible,controlcenter:not-drawn\nrc=0' ]] || fail "ControlCenter without an item: $(verdict)"
desktop_run
sed -i.bak 's/"FinderTest"/""/g' "$session_logs"/aw-*.json
[[ $(verdict) == *$'RESULT degraded reasons=browser-not-visible,browser-not-drawn\nrc=0' ]] || fail "no Finder folder: $(verdict)"
# A run that stopped early: only what was started is judged, and nothing says ok.
desktop_run
rm -r "$session_logs/textedit" "$session_logs/calculator" "$session_logs"/aw-{finder,calculator,textedit-ready}.json
[[ $(verdict) == $'APPLE_SKYLIGHT_IMAGE app=finder skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=dock skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=controlcenter skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=systemuiserver skylight=apple \nAPPLE_SKYLIGHT_LAYOUT app=finder expected=none\nAPPLE_SKYLIGHT_RESULT degraded reasons=startup,'*$'\nrc=0' ]] || fail "a run that stopped before Calculator: $(verdict)"
session_of us
expect_verdict 'a session with no app started' rc=0
[[ -s $session_logs/apple-skylight-report.txt ]] || fail 'no report on a session with no app started'
rm -r "$logs"
expect_verdict 'no session' rc=0
# The other modes: Finder by the list of when the desktop came up, SystemUIServer and ControlCenter by those of when their
# items were there, and Calculator in login.
ui_images=$'APPLE_SKYLIGHT_IMAGE app=finder skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=dock skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=systemuiserver skylight=apple \nAPPLE_SKYLIGHT_IMAGE app=controlcenter skylight=apple \n'
mode=controlcenter
for app in SystemUIServer ControlCenter; do
    session_of de Dock Finder SystemUIServer ControlCenter
    window_list desktop Dock Finder
    window_list systemuiserver Dock Finder SystemUIServer
    window_list controlcenter Dock Finder SystemUIServer ControlCenter
    expect_verdict "$mode" "$ui_images"$'APPLE_SKYLIGHT_LAYOUT app=finder expected=none\nAPPLE_SKYLIGHT_RESULT ok reasons=none\nrc=0'
    # The exact directory: on the Mac's disk, unlike the VM's, controlcenter/ would do as well.
    logs_read=$(apple_skylight_image_line() { echo "$2"; }; session_verdict)
    grep -qxF "$session_logs/$app/app.log" <<< "$logs_read" || fail "the verdict in $mode does not read $app/app.log"
    window_list "${app,,}" Dock Finder
    [[ $(verdict) == *"RESULT degraded reasons=${app,,}:not-visible,${app,,}:not-drawn"$'\nrc=0' ]] || fail "$app without an item in $mode: $(verdict)"
    sed -i.bak "s/$apple_skylight_uuid/$other/" "$session_logs/$app/app.log"
    [[ $(verdict) == *"app=${app,,} skylight=not-apple"*"$failed"'rc=1' ]] || fail "another SkyLight in $app passed in $mode: $(verdict)"
done
mode=login
session_of us Dock Finder ControlCenter SystemUIServer calculator
window_list desktop Dock Finder ControlCenter
window_list calculator Dock Finder ControlCenter calculator
expect_verdict login "${images/$'APPLE_SKYLIGHT_IMAGE app=textedit skylight=apple \n'}$us_layout"$'APPLE_SKYLIGHT_RESULT ok reasons=none\nrc=0'
# A mistake in the verdict fails the run, and finish() goes on. Before it come the VT and state.conf.
session_verdict() { set -u; echo "$no_such_variable"; }
[[ $(verdict) == "$failed"rc=1 ]] || fail "a verdict that breaks: $(verdict)"
order=$(sed -n '/^finish() {/,/^}/p' "$runner" | grep -oE '^ *(restore_state_conf|ensure_kde|.*tar -C "\$ws_logdir"|\(session_verdict\))' | sed 's/.*tar -C.*/tar/' | xargs)
[[ $order == 'restore_state_conf ensure_kde tar (session_verdict)' ]] || fail "the order of finish(): $order"
# Every list that the verdict wants is saved, and the process list is taken while Darling runs.
for label in desktop finder calculator; do
    grep -qE "^apple_skylight_window_list \"\\\$sock\" $label \|\| true$" "$here/sugarplum-vm-desktop-test.sh" || fail "the desktop test does not save the list $label"
done
for label in systemuiserver controlcenter; do
    grep -qE "^    apple_skylight_window_list \"\\\$sock\" $label \|\| true$" "$here/sugarplum-vm-desktop-test.sh" || fail "the desktop test does not save the list $label"
done
for label in desktop calculator; do
    grep -q "^    save_window_list $label || true$" "$here/sugarplum-vm-session-login.sh" || fail "login does not save the list $label"
done
sed -n '/^step_f() {/,/^}/p' "$runner" | grep -q '^    snapshot_processes "$logs/failed-processes.txt"$' || fail 'step f does not save the process list'
# TextEdit gets Apple's SkyLight.
grep -q '^menu_launch textedit .* "$selection:$apple_skylight" ' "$here/sugarplum-vm-desktop-test.sh" || fail "TextEdit does not get Apple's SkyLight"
# A ControlCenter panel counts where it ended up, by its own lines, whether or not it was drawn again there.
for function in window_frame panel_frame wait_for_event wait_shown opened_window menu_frame status_item check_status_row connected_pid wait_for_controlcenter wait_for_status_row never_restarted; do
    eval "$(sed -n "/^$function() {/,/^}/p" "$here/sugarplum-vm-desktop-test.sh")"
done
panel_of() { # LINE...: what panel_frame makes of window 126 in a log with these lines after those that make and draw it
    {
        cat <<'LOG'
INFO x::windows: window created pid=185 wid=126 pos=(0,0) size=240x320
INFO x::windows: window titled pid=185 wid=126 title="Control Center"
INFO x::windows: window shaped pid=185 wid=126 pos=(0,0) size=510x817
INFO x::frames: window flushed pid=185 wid=126 pos=(0,0) size=510x817 backing=1020x1634 stride=4080 seq=1
LOG
        printf '%s\n' "$@"
        echo 'INFO x::ordering: window ordered pid=185 wid=126 place=1'
    } > "$tmp/panel-ops"
    local left='' top='' width='' height=''
    if panel_frame "$tmp/panel-ops" 126 2>&1; then echo "$left $width"; fi
}
moved='INFO x::windows: window moved pid=185 wid=126 pos=(608,24)'
others='INFO x::windows: window moved pid=185 wid=12 pos=(700,24)
INFO x::frames: window flushed pid=185 wid=1261 pos=(800,24) size=490x822 backing=980x1644 stride=3920 seq=2'
[[ $(panel_of "$moved") == '608 510' ]] || fail "a panel moved without a new frame: $(panel_of "$moved")"
[[ $(panel_of "$moved" "$others") == '608 510' ]] || fail "a panel took the place of another window: $(panel_of "$moved" "$others")"
[[ $(panel_of "$moved" 'INFO x::windows: window shaped pid=185 wid=126 pos=(618,24) size=490x822') == '618 490' ]] || fail 'a panel that changed its size after the move'
[[ $(panel_of) == 'Panel wid=126 ended at (0,0), not right below'* ]] || fail "a panel that was never moved: $(panel_of)"
[[ $(panel_of "$others") == 'Panel wid=126 ended at (0,0),'* ]] || fail "a panel passed by the place of another window: $(panel_of "$others")"
[[ $(panel_of "$moved" "${moved/608,24/0,800}") == 'Panel wid=126 ended at (0,800),'* ]] || fail 'a panel that was moved away again passed'
echo "$others" > "$tmp/panel-ops"
[[ $(panel_frame "$tmp/panel-ops" 126 2>&1) == "No place and size of window wid=126 in $tmp/panel-ops" ]] || fail 'a panel without a line of its own passed'
# The menu of a menu bar extra is found by its own window, which goes through two placeholder sizes, and must be under the click.
menu_of() { # FIRST_LINE X
    local left='' top='' width='' height='' log=$tmp/menu-ops
    if menu_frame 159 "$1" "$2" 2>&1; then echo "${width}x$height+$left+$top"; fi
}
cat > "$tmp/menu-ops" <<'LOG'
INFO x::windows: window created pid=159 wid=111 pos=(1128,0) size=38x24
INFO x::ordering: window ordered pid=159 wid=111 place=1
INFO x::windows: window created pid=159 wid=117 pos=(0,0) size=0x0
INFO x::windows: window moved pid=159 wid=117 pos=(1128,25)
INFO x::windows: window shaped pid=159 wid=117 pos=(1128,25) size=1x1
INFO x::ordering: window ordered pid=159 wid=117 place=1
INFO x::windows: window shaped pid=159 wid=117 pos=(1128,25) size=87x32
INFO x::ordering: window ordered pid=185 wid=130 place=1
INFO x::frames: window flushed pid=159 wid=111 pos=(1128,0) size=38x24 backing=76x48 stride=304 seq=2
INFO x::ordering: window ordered pid=159 wid=111 place=0
LOG
[[ $(menu_of 3 1147) == 87x32+1128+25 ]] || fail "the menu of an extra: $(menu_of 3 1147)"
[[ $(menu_of 3 1260) == 'Menu wid=117 ended at x=1128 width=87, not under the click at x=1260' ]] || fail "a menu somewhere else: $(menu_of 3 1260)"
[[ $(menu_of 3 1215) == 'Menu wid=117 '* && $(menu_of 3 1214) == 87x32+1128+25 ]] || fail 'the right edge of a menu'
[[ $(menu_of 7 1147) == 'pid=159 opened no window after line 7' ]] || fail "a menu from before the click passed: $(menu_of 7 1147)"
# A window is waited for until it is drawn and ordered in, in either order.
shown_of() { # FIRST_LINE LINE...: whether wait_shown sees window 125 in a log of these lines, and what it misses if not
    local log=$tmp/shown-ops first=$1
    shift
    printf '%s\n' "$@" > "$log"
    (
        sleep() { :; }
        if wait_shown 186 125 "$first" 2>&1; then echo shown; fi
    )
}
titled='INFO x::windows: window titled pid=186 wid=125 title="Control Center"'
ordered='INFO x::ordering: window ordered pid=186 wid=125 place=1'
flushed='INFO x::frames: window flushed pid=186 wid=125 pos=(0,0) size=490x822 backing=980x1644 stride=3920 seq=1'
[[ $(shown_of 1 "$titled" "$ordered" "$flushed") == shown && $(shown_of 1 "$titled" "$flushed" "$ordered" "$moved") == shown ]] \
    || fail 'a window that is drawn and ordered in'
[[ $(shown_of 1 "$titled" "$ordered" "${flushed/wid=125/wid=1251}") == 'Missing event window flushed pid=186 wid=125 ' ]] || fail 'a window that was not drawn passed'
[[ $(shown_of 1 "$titled" "$flushed" "${ordered/place=1/place=0}") == 'Missing event window ordered pid=186 wid=125 '* ]] || fail 'a window that was not ordered in passed'
[[ $(shown_of 2 "$flushed" "$titled" "$ordered") == 'Missing event window flushed '* ]] || fail 'a frame from before the click passed'
# A menu bar item is where the server put it last, which is somewhere else once ControlCenter's items have come.
log=$tmp/status-log
cat > "$log" <<'LOG'
INFO x::windows: window titled pid=159 wid=11 title="EjectExtra"
INFO x::windows: window titled pid=159 wid=114 title="AppleTimeMachineExtra"
INFO x::menu_bar: status frame pid=159 wid=11 x=1242 width=38
INFO x::menu_bar: status frame pid=159 wid=114 x=1204 width=38
LOG
item_of() { # PID TITLE
    local item_wid='' item_x='' item_w=''
    if status_item "$@" 2>&1; then echo "$item_wid $item_x $item_w"; fi
}
row_of() { # PID:TITLE...
    local item_wid='' item_x='' item_w=''
    if check_status_row "$@" 2>&1; then echo ok; fi
}
extras=(159:EjectExtra 159:AppleTimeMachineExtra)
[[ $(item_of 159 EjectExtra) == '11 1242 38' && $(item_of 159 AppleTimeMachineExtra) == '114 1204 38' ]] || fail "the extras alone: $(item_of 159 EjectExtra)"
[[ $(row_of "${extras[@]}") == ok ]] || fail "the row of the extras alone: $(row_of "${extras[@]}")"
[[ $(item_of 185 Clock) == 'No place of the menu bar item Clock of pid=185' ]] || fail "an item that is not there: $(item_of 185 Clock)"
cat >> "$log" <<'LOG'
INFO x::windows: window titled pid=185 wid=117 title="Clock"
INFO x::windows: window titled pid=185 wid=119 title="BentoBox"
INFO x::windows: window titled pid=185 wid=121 title="WiFi"
INFO x::menu_bar: status frame pid=185 wid=117 x=1198 width=82
INFO x::menu_bar: status frame pid=159 wid=11 x=1160 width=38
INFO x::menu_bar: status frame pid=159 wid=114 x=1122 width=38
INFO x::menu_bar: status frame pid=185 wid=119 x=1166 width=32
INFO x::menu_bar: status frame pid=159 wid=11 x=1128 width=38
INFO x::menu_bar: status frame pid=159 wid=114 x=1090 width=38
INFO x::menu_bar: status frame pid=185 wid=121 x=1054 width=36
LOG
row=(185:Clock 185:BentoBox "${extras[@]}" 185:WiFi)
[[ $(item_of 159 EjectExtra) == '11 1128 38' && $(item_of 185 WiFi) == '121 1054 36' ]] || fail "the items after ControlCenter came: $(item_of 159 EjectExtra)"
[[ $(row_of "${row[@]}") == ok ]] || fail "the whole row: $(row_of "${row[@]}")"
[[ $(row_of 185:BentoBox 185:Clock "${extras[@]}" 185:WiFi) == 'Menu bar item BentoBox is at x=1166 width=32, but should end at 1280' ]] || fail 'a row in another order passed'
[[ $(row_of "${extras[@]}") == 'Menu bar item EjectExtra is at '* ]] || fail 'extras that are not at the end of the bar passed'
echo 'INFO x::menu_bar: status frame pid=185 wid=121 x=1050 width=36' >> "$log"
[[ $(row_of "${row[@]}") == 'Menu bar item WiFi is at x=1050 width=36, but should end at 1090' ]] || fail "a gap in the row passed: $(row_of "${row[@]}")"
# ControlCenter has its items once each has a place and was drawn with its width there. A new ControlCenter, with another pid, counts anew.
drawn_of() { # PID: whether wait_for_controlcenter sees its items, and what it misses if not
    (
        sleep() { :; }
        item_wid=''
        if wait_for_controlcenter "$1" 2>&1; then echo drawn; fi
    )
}
echo 'INFO x::menu_bar: status frame pid=185 wid=121 x=1054 width=36' >> "$log"
[[ $(drawn_of 185) == 'Missing event window flushed pid=185 wid=117 pos='* ]] || fail "items that were not drawn passed: $(drawn_of 185)"
for each in '117 82' '119 32' '121 36'; do
    echo "INFO x::frames: window flushed pid=185 wid=${each% *} pos=(0,0) size=${each#* }x24 backing=1x1 stride=4 seq=1" >> "$log"
done
[[ $(drawn_of 185) == drawn ]] || fail "the items of ControlCenter: $(drawn_of 185)"
[[ $(drawn_of 190) == 'Missing event window titled pid=190 '* ]] || fail "the items of the killed ControlCenter count for the next one: $(drawn_of 190)"
[[ -z $(connected_pid controlcenter) ]] || fail 'the pid of an app that did not connect'
printf 'INFO x: Mach connection pid=%s cid=1 bundle=com.apple.%s flags=0\n' 185 controlcenter 159 systemuiserver 190 controlcenter 191 controlcenterhelper >> "$log"
[[ $(connected_pid controlcenter) == 190 && $(connected_pid systemuiserver) == 159 ]] || fail "the last ControlCenter: $(connected_pid controlcenter)"
(
    logs=$tmp/restarted
    mkdir -p "$logs/ControlCenter"
    never_restarted || fail 'an app that was not started again'
    mkdir "$logs/ControlCenter-1"
    if never_restarted 2> /dev/null; then fail 'an app that was started again passed'; fi
)
# No place in the menu bar is written down.
! grep -nE '\b(1204|1242|1260)\b' "$here/sugarplum-vm-desktop-test.sh" || fail 'a fixed place of a menu bar item'
# The checks of Finder's window go by where it is, with a Dock or without.
region_of() { # LABEL [FOLDER_Y]: the last region that check_menu_frame looks at
    (
        if [[ -n ${2:-} ]]; then folder_y=$2; fi
        check_region() { region=$2; }
        eval "$(sed -n '/^check_menu_frame() {/,/^}/p' "$here/sugarplum-vm-menus.sh")"
        check_menu_frame "$1"
        echo "$region"
    )
}
[[ $(region_of icons) == 190x25+351+240 && $(region_of icons 92) == 190x25+351+222 && $(region_of list) == 150x65+375+194 && $(region_of list 92) == 150x65+375+176 ]] \
    || fail "the regions of Finder's window: $(region_of icons) $(region_of icons 92) $(region_of list) $(region_of list 92)"
echo 'verdict ok'
echo 'test-sddm-session: all checks passed'
