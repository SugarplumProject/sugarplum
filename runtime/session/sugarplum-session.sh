#!/usr/bin/env bash
# SDDM Wayland session launcher, installed as /usr/local/bin/sugarplum-session.
# Runs as the user inside the logind session SDDM created, and needs no environment. First it gets the user's prefix ready
# (prepare.sh), which takes a while at the first login. If that fails, there is no session. Then it starts the
# sugarplum-windowserver DRM compositor on that session's seat (LIBSEAT_BACKEND=logind) in the foreground and ends when
# the compositor exits, which returns SDDM to the greeter. Ctrl+Alt+Backspace in the compositor exits it. It also exits, with the
# status 4, when the render server stops. This ends with the compositor's status, after the same cleanup. At a logout the compositor
# exits first, with 0, and only then does this stop Darling with the render server.
# paths.sh says where everything is ($state below is its SUGARPLUM_RUNTIME_STATE).
# If the file $state/session/os-log-debug exists, the Mac apps have debug-level os_log (SUGARPLUM_RUNTIME_OS_LOG_DEBUG=1). With
# $state/session/relay-debug, the Mach relay logs each message (SUGARPLUM_RUNTIME_RELAY_DEBUG=1), and with
# $state/session/server-debug the compositor does. Both make every message slower.
# The apps' keyboard layout is that of the file $state/session/keyboard-layout, which a test run writes and
# removes at its end, else SUGARPLUM_RUNTIME_KEYBOARD_LAYOUT, else XKB_DEFAULT_LAYOUT with XKB_DEFAULT_VARIANT, else us.
# The desktop clients install the Mach relay and the render server in the prefix. Both are removed again after Darling has shut down.
# Layout: $state/logs/session-<stamp>.XXXXXX/{session.log,wayland.log,windowserver.log}, symlink $state/session/current
# pointing at it, socket $state/session/windowserver.sock, pid $state/session/windowserver.pid, and $state/session/lock.
# Two files are locked for as long as this runs. What it starts gets neither descriptor, but for the exceptions below, or a daemon
# of Darling would keep the lock for ever.
#   8  `lock` beside the payload, shared by all sessions. install.sh has it alone while it changes files. prepare.sh keeps it too
#   9  $state/session/lock, which one session of the user has. prepare.sh and the compositor keep it too, so that no second session
#      starts beside them if this script was killed
set -u
umask 077
PATH=$PATH:/usr/local/bin:/usr/bin:/bin
# The default is also in paths.sh, which this has to find first.
payload=${SUGARPLUM_RUNTIME_PAYLOAD:-/opt/sugarplum/payload}
runtime=$payload/runtime
install_lock=${payload%/*}/lock
if ! { exec 8< "$install_lock"; } 2>/dev/null; then
    echo "sugarplum-session: Sugarplum is not installed: $install_lock is missing" >&2
    exit 1
fi
if ! flock -s -n 8; then
    echo 'sugarplum-session: Sugarplum is being installed or removed. Log in again when that is done' >&2
    exit 1
fi
# An uninstall can have removed the file after it was opened here. Then a lock on it holds up no install.
if [[ $(stat -L -c %i /dev/fd/8) != "$(stat -c %i "$install_lock" 2>/dev/null)" ]]; then
    echo 'sugarplum-session: Sugarplum was being removed. Log in again if it is installed' >&2
    exit 1
fi
if [[ ! -r $runtime/paths.sh ]]; then
    echo "sugarplum-session: Sugarplum is not installed: $runtime/paths.sh is missing" >&2
    exit 1
fi
# shellcheck source=runtime/paths.sh
source "$runtime/paths.sh"
bin=$SUGARPLUM_RUNTIME_PAYLOAD/bin/sugarplum-windowserver
export DPREFIX=$SUGARPLUM_RUNTIME_PREFIX
state=$SUGARPLUM_RUNTIME_STATE
session=$state/session
sock=$session/windowserver.sock
pidfile=$session/windowserver.pid
mkdir -p "$state/logs" "$session" || exit 1
if [[ -e $session/os-log-debug ]]; then export SUGARPLUM_RUNTIME_OS_LOG_DEBUG=1; else unset SUGARPLUM_RUNTIME_OS_LOG_DEBUG; fi
if [[ -e $session/relay-debug ]]; then export SUGARPLUM_RUNTIME_RELAY_DEBUG=1; else unset SUGARPLUM_RUNTIME_RELAY_DEBUG; fi
server_log=info
if [[ -e $session/server-debug ]]; then server_log=info,sugarplum_windowserver=debug,sugarplum_windowserver_base=debug; fi
logdir=$(mktemp -d "$state/logs/session-$(date +%Y%m%d-%H%M%S).XXXXXX") || exit 1
log=$logdir/session.log
slog() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$log"; }

# Two of these would change the same prefix.
exec 9>> "$session/lock" || exit 1
if ! flock -n 9; then
    slog 'refusing to start: this user has another session, or their prefix is still being made ready'
    echo 'sugarplum-session: this user has another session, or their prefix is still being made ready' >&2
    exit 1
fi
rm -f "$sock" "$pidfile"
ln -sfn "$logdir" "$session/current"

first_entry() { # LIST: its first comma-separated entry, trimmed
    local entry=${1%%,*}
    entry=${entry#"${entry%%[![:space:]]*}"}
    printf '%s' "${entry%"${entry##*[![:space:]]}"}"
}
is_blank() { [[ $1 != *[![:space:]]* ]]; }
resolve_keyboard_layout() {
    local layout=${SUGARPLUM_RUNTIME_KEYBOARD_LAYOUT:-}
    if [[ -s $session/keyboard-layout ]]; then layout=$(< "$session/keyboard-layout"); fi
    if is_blank "$layout"; then
        layout=${XKB_DEFAULT_LAYOUT:-}
        if is_blank "$layout"; then
            layout=us
        elif ! is_blank "${XKB_DEFAULT_VARIANT:-}"; then
            layout=$(first_entry "$layout"):$(first_entry "$XKB_DEFAULT_VARIANT")
        fi
    fi
    first_entry "$layout"
}
keyboard_layout=$(resolve_keyboard_layout)
if [[ -z $keyboard_layout ]]; then
    slog 'refusing to start: the keyboard layout has no first entry'
    exit 1
fi

slog "session start pid=$$ user=$(id -un)"
slog "XDG_SESSION_ID=${XDG_SESSION_ID:-} XDG_VTNR=${XDG_VTNR:-} XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-} XDG_SEAT=${XDG_SEAT:-}"
slog "keyboard layout=$keyboard_layout"

ws_pid=
prepare=
killer=
interrupted=
stopped=
# shellcheck disable=SC2329  # invoked through trap
forward() {
    interrupted=1
    if [[ -z $ws_pid ]]; then
        stopped=1
        slog "received SIG$1 before the windowserver was started"
        if [[ -n $prepare ]]; then kill -TERM "$prepare" 2>/dev/null || true; fi
        return
    fi
    slog "received SIG$1, forwarding to windowserver pid=$ws_pid"
    kill -TERM "$ws_pid" 2>/dev/null || true
    if [[ -z $killer ]]; then
        ( sleep 8; kill -KILL "$ws_pid" 2>/dev/null ) 8<&- 9>&- &
        killer=$!
    fi
}
# A trapped signal ends the wait early with 128+n, so wait again after one. Don't ask kill -0 whether to: bash may have
# reaped the child by then, and still has its status for the next wait.
wait_for_child() { # PID: sets rc
    while :; do
        interrupted=
        wait "$1"
        rc=$?
        [[ -n $interrupted ]] || break
    done
}
trap 'forward TERM' TERM
trap 'forward HUP' HUP
trap 'forward INT' INT

slog "getting the prefix $DPREFIX ready"
bash "$runtime/prepare.sh" >> "$log" 2>&1 &
prepare=$!
# A signal that came before the line above did not reach it.
if [[ -n $stopped ]]; then kill -TERM "$prepare" 2>/dev/null || true; fi
wait_for_child "$prepare"
prepare=
if [[ -n $stopped || $rc != 0 ]]; then
    if [[ $rc == 0 ]]; then rc=143; fi
    slog "the prefix is not ready status=$rc: no session"
    echo "sugarplum-session: could not get the prefix ready, see $log" >&2
    slog "session end status=$rc"
    exit "$rc"
fi
slog 'the prefix is ready'

# The compositor takes these programs for the Mach relay and the render server, and no others. Their paths are only known now that there
# is a prefix.
missing=
# shellcheck source=/dev/null
if ! mach_relay=$(source "$runtime/relay.sh" && relay_program "$DPREFIX" 2>> "$log"); then
    missing='Mach relay'
elif ! render_server=$(source "$runtime/render-server.sh" && render_server_program "$DPREFIX" 2>> "$log"); then
    missing='render server'
fi
if [[ -n $missing ]]; then
    slog "refusing to start: no path of the $missing"
    echo "sugarplum-session: could not find the $missing, see $log" >&2
    slog 'session end status=1'
    exit 1
fi
cmd=("$bin" --backend drm --socket "$sock" --width 1280 --height 800 --screenshot-dir "$logdir"
    --mach-relay "$mach_relay" --render-server "$render_server")
slog "command: env -u DISPLAY -u WAYLAND_DISPLAY LIBSEAT_BACKEND=logind SUGARPLUM_WINDOWSERVER_LOG_FILE=$logdir/windowserver.log SUGARPLUM_LOG=$server_log ${cmd[*]}"
env -u DISPLAY -u WAYLAND_DISPLAY LIBSEAT_BACKEND=logind \
    SUGARPLUM_WINDOWSERVER_LOG_FILE="$logdir/windowserver.log" SUGARPLUM_LOG=$server_log \
    "${cmd[@]}" > "$logdir/wayland.log" 2>&1 8<&- &
ws_pid=$!
if [[ -n $stopped ]]; then kill -TERM "$ws_pid" 2>/dev/null || true; fi
echo "$ws_pid" > "$pidfile"
slog "windowserver pid=$ws_pid"
# The compositor owns the session lifetime. Start both clients on its socket.
bash "$runtime/desktop.sh" "$logdir" "$sock" "$ws_pid" "$keyboard_layout" >> "$log" 2>&1 8<&- 9>&- &
desktop=$!
wait_for_child "$ws_pid"
slog "windowserver exited status=$rc"
if [[ -n $killer ]]; then
    kill "$killer" 2>/dev/null || true
    wait "$killer" 2>/dev/null || true
    # When every process of the session gets the signal at once, the render server can stop before the compositor has read its own
    # signal. The session was ending already, so that is no failure.
    if [[ $rc == 4 ]]; then
        slog 'the render server stopped while the session was being ended'
        rc=0
    fi
fi
trap '' TERM HUP INT
kill -TERM "$desktop" 2>/dev/null || true
wait "$desktop" 2>/dev/null || true
slog "cleanup: darling shutdown (DPREFIX=$DPREFIX)"
timeout -k 2 10 darling shutdown </dev/null >> "$log" 2>&1 8<&- 9>&-
shutdown_rc=$?
slog "cleanup: darling shutdown status=$shutdown_rc"
if [[ $rc == 0 ]]; then rc=$shutdown_rc; fi
# A later boot of the prefix must not load jobs that point at this session's socket. This does not change the status.
# shellcheck disable=SC2154 # relay_errlog comes from relay.sh
(
    # shellcheck source=/dev/null
    source "$runtime/relay.sh" || exit 1
    if [[ -f $DPREFIX$relay_errlog ]]; then cp -f "$DPREFIX$relay_errlog" "$logdir/relay-launchd.log"; fi
    relay_remove "$DPREFIX"
) >> "$log" 2>&1
slog "cleanup: Mach relay removal status=$?"
# shellcheck disable=SC2154 # render_server_errlog comes from render-server.sh
(
    # shellcheck source=/dev/null
    source "$runtime/render-server.sh" || exit 1
    if [[ -f $DPREFIX$render_server_errlog ]]; then cp -f "$DPREFIX$render_server_errlog" "$logdir/render-server-launchd.log"; fi
    render_server_remove "$DPREFIX"
) >> "$log" 2>&1
slog "cleanup: render server removal status=$?"
rm -f "$sock" "$pidfile"
slog "cleanup: removed $sock"
slog "session end status=$rc"
exit "$rc"
