#!/usr/bin/env bash
# Sourced by sugarplum-vm-session-login.sh in a login with SUGARPLUM_HARNESS_SESSION_BESIDE, once the second user's desktop is up too,
# in a shell of its own. The first user (SUGARPLUM_HARNESS_SESSION_BESIDE_OF) is still logged in, on another VT. It checks that each
# session has only its own windows, buffers and render server. The runner supplies $logs, $compositor, $session_user, $sock, as_user, log, wait_for and
# what sugarplum-vm-apple-skylight.sh has, and sudo works without a question.
#   two_sessions_test   the window list of each compositor names only processes of its user; the two have no window buffer in
#                       common, there is none in a file, and only the compositor and the render server of a session have them, no app;
#                       neither user can look at the other's buffers; a buffer in use cannot be resized; each user has one
#                       render server, which is attached to that user's compositor and drew Calculator's window there; a
#                       Calculator that is killed leaves no buffer in its compositor or render server, and the other session
#                       keeps all of its own. Prints TWO_SESSIONS lines
# shellcheck disable=SC2154,SC2034 # processes_as is read by processes_running
buffer_name=memfd:sugarplum-window
calculator_program='*/Calculator.app/Contents/MacOS/Calculator'
processes_as=(sudo -A)

# The places of another user's session, as the runner has them for its own.
session_dir_of() { printf '%s/.local/state/sugarplum/session' "$(getent passwd "$1" | cut -d: -f6)"; }
server_of() { sudo -A cat "$(session_dir_of "$1")/windowserver.pid"; }
prefix_of() { printf '%s/.local/share/sugarplum/prefix' "$(getent passwd "$1" | cut -d: -f6)"; }
# The pid that a process has in Darling.
guest_pid() { sudo -A cat "/proc/$1/status" | awk '/^NSpid:/ { print $NF }'; }
# Every render server of a user, also one of another prefix.
render_servers_of() { processes_running '*/usr/local/libexec/sugarplum-render-server' "$1"; }
# Reads the processes of both users once, into $logs/buffers.txt: a line `USER PID INODE` for each window buffer that one has mapped.
# One process does it all, because a process of Darling has thousands of mappings.
scan_buffers() {
    sudo -A python3 -I - "$buffer_name" "$SUGARPLUM_HARNESS_SESSION_BESIDE_OF" "$session_user" <<'PY' | sort -u > "$logs/buffers.txt"
import os, pwd, sys
name = sys.argv[1]
users = {pwd.getpwnam(user).pw_uid: user for user in sys.argv[2:]}
for pid in filter(str.isdigit, os.listdir("/proc")):
    try:
        user = users.get(os.stat(f"/proc/{pid}").st_uid)
        if user:
            with open(f"/proc/{pid}/maps") as maps:
                for line in maps:
                    if name in line:
                        print(user, pid, line.split()[4])
    except (FileNotFoundError, ProcessLookupError):
        pass
PY
}
# From the last scan: the buffers of a process, and the processes of a user, other than the compositor, that have any.
buffers_of() { awk -v pid="$1" '$2 == pid { print $3 }' "$logs/buffers.txt" | sort -u; }
holders_of() { awk -v user="$1" -v server="$(server_of "$1")" '$1 == user && $2 != server { print $2 }' "$logs/buffers.txt" | sort -u; }
# The windows that have buffers by a compositor's log: a line `PID WID` for each, with Darling's pids. Each has two buffers. The log says
# which windows a closed connection had only by their number, so a process loses its windows with its last connection.
windows_with_buffers() { # WSLOG
    awk '
        function field(name) { return match($0, " " name "=[0-9]+") ? substr($0, RSTART + length(name) + 2, RLENGTH - length(name) - 2) : "" }
        / Mach connection / { open[field("pid")]++ }
        / window buffers made / { has[field("pid") " " field("wid")] = 1 }
        / window buffers dropped | window released pid=/ { delete has[field("pid") " " field("wid")] }
        / window released at disconnect / {
            pid = field("pid")
            if (--open[pid] <= 0) for (window in has) if (index(window, pid " ") == 1) delete has[window]
        }
        END { for (window in has) print window }
    ' "$1" | sort
}
fail() { log "TWO_SESSIONS FAIL $*"; return 1; }

# The windows of a session: its list, whose pids are those of Darling's guest, has to be of apps that its own log names.
check_windows() { # USER
    local user=$1 dir list current known pid count=0
    dir=$(session_dir_of "$user")
    current=$(sudo -A readlink "$dir/current") || return 1
    sudo -A -u "$user" timeout -k 2 12 "$compositor" window-list "$dir/windowserver.sock" aw-two-sessions.json --timeout 8 \
        || { fail "no window list of $user"; return 1; }
    list=$logs/aw-two-sessions-$user.json
    # shellcheck disable=SC2024 # the copy is for this user
    sudo -A cat "$current/aw-two-sessions.json" > "$list" || return 1
    known=$(sudo -A cat "$current/windowserver.log" | sed -nE 's/.*Mach connection.* pid=([0-9]+).*/\1/p' | sort -u)
    for pid in $(python3 -I - "$list" <<'PY'
import json, sys
def pids(value):
    if isinstance(value, dict):
        for key, one in value.items():
            if key == "owner_pid" and isinstance(one, int):
                yield one
            else:
                yield from pids(one)
    elif isinstance(value, list):
        for one in value:
            yield from pids(one)
print(*sorted(set(pids(json.load(open(sys.argv[1]))))))
PY
    ); do
        count=$((count + 1))
        grep -qx "$pid" <<< "$known" || log "note: process $pid in the window list of $user has no connection in its log"
    done
    ((count > 0)) || { fail "the window list of $user is empty"; return 1; }
    log "TWO_SESSIONS windows user=$user processes=$count"
}

# Every buffer that a compositor has is that of the same user's render server, and the other way round. No app has any.
same_buffers() { # USER
    scan_buffers
    awk -v user="$1" -v server="$(server_of "$1")" '$1 == user && $2 == server { print $3 }' "$logs/buffers.txt" | sort -u > "$logs/buffers-$1.txt"
    [[ -s $logs/buffers-$1.txt ]] && diff -q <(awk -v user="$1" -v server="$(server_of "$1")" '$1 == user && $2 != server { print $3 }' "$logs/buffers.txt" | sort -u) "$logs/buffers-$1.txt" > /dev/null
}
check_buffers() { # USER
    local holders
    # An app can make a window during a scan, so ask again before it counts.
    wait_for "the buffers of $1's render server and compositor to be the same" 10 same_buffers "$1" || { fail "$1's compositor and render server have different buffers, or none"; return 1; }
    holders=$(holders_of "$1")
    [[ $holders == "$(render_servers_of "$1")" ]] || { fail "the processes of $1 with buffers are not the render server alone: $(xargs <<< "$holders")"; return 1; }
    log "TWO_SESSIONS buffers user=$1 compositor=$(server_of "$1") render_server=$holders count=$(($(wc -l < "$logs/buffers-$1.txt")))"
}

# A user who is not the owner can neither list nor open what a process has mapped.
check_closed() { # USER OTHER
    local pid
    for pid in $(server_of "$2") $(holders_of "$2"); do
        if sudo -A -u "$1" cat "/proc/$pid/maps" > /dev/null 2>&1 || sudo -A -u "$1" ls "/proc/$pid/map_files" "/proc/$pid/fd" > /dev/null 2>&1; then
            fail "$1 can look into process $pid of $2"
            return 1
        fi
    done
    log "TWO_SESSIONS closed user=$1 cannot see the buffers of $2"
}

# What the render server could do with its own descriptor: another size. Root opens the very file that it has mapped.
check_resize() { # USER
    local holder server
    holder=$(holders_of "$1" | head -1)
    server=$(server_of "$1")
    sudo -A python3 -I - "$holder" "$buffer_name" <<'PY' || { fail "a buffer in use can be resized"; return 1; }
import errno, os, sys
pid, name = sys.argv[1:]
place = next(line.split()[0] for line in open(f"/proc/{pid}/maps") if name in line)
low, high = (int(part, 16) for part in place.split("-"))
fd = os.open(f"/proc/{pid}/map_files/{low:x}-{high:x}", os.O_RDWR)
size = os.fstat(fd).st_size
for new in (0, size // 2, size + 4096):
    try:
        os.ftruncate(fd, new)
    except OSError as error:
        print(f"resize {size} -> {new}: {errno.errorcode[error.errno]}")
        if error.errno != errno.EPERM:
            sys.exit(1)
    else:
        sys.exit(f"resize {size} -> {new} worked")
sys.exit(os.fstat(fd).st_size != size)
PY
    sleep 1
    [[ $(server_of "$1") == "$server" && -e /proc/$server ]] || { fail "the compositor of $1 is gone after that"; return 1; }
    log "TWO_SESSIONS resize user=$1 process=$holder refused, and the compositor runs on"
}

# The session has one render server, that of its own prefix, and it is the one that its compositor took. It drew Calculator's window.
check_render_server() { # USER
    local user=$1 dir=$logs/render-server-$1 current pid program guest line frames file
    current=$(sudo -A readlink "$(session_dir_of "$user")/current") || return 1
    pid=$(render_servers_of "$user")
    [[ $pid =~ ^[0-9]+$ ]] || { fail "the render servers of $user: ${pid:-none}"; return 1; }
    program=$(sudo -A realpath "$(prefix_of "$user")")/usr/local/libexec/sugarplum-render-server
    [[ $(processes_running "$program" "$user") == "$pid" ]] || { fail "the render server $pid of $user is not $program"; return 1; }
    mkdir -p "$dir"
    for file in windowserver.log render-server.log; do
        # shellcheck disable=SC2024 # the copy is for this user
        sudo -A cat "$current/$file" > "$dir/$file" || { fail "no $file of $user"; return 1; }
    done
    # The compositor has the pid that the process has in Darling, the last one here, and only that user's processes in its log.
    guest=$(guest_pid "$pid")
    line=$(grep 'render server attached ' "$dir/windowserver.log") || true
    [[ $(wc -l <<< "$line") == 1 && $line == *" peer=Some($guest)"* ]] || { fail "the compositor of $user took another render server than $pid ($guest): ${line:-none}"; return 1; }
    # The window list of check_windows says which window is Calculator's.
    cp "$logs/aw-two-sessions-$user.json" "$dir/aw-two-sessions.json"
    line=$(logs=$dir render_server_line "$dir/windowserver.log" calculator) || { fail "Calculator of $user: $line"; return 1; }
    frames=${line##*frames=}
    log "TWO_SESSIONS render_server user=$user pid=$pid frames=$frames"
}

# Whether a session has exactly the buffers of the windows that its compositor's log says have some, and with a PID, that none of them is
# of that process. It leaves what windows_with_buffers prints in $logs/live-windows.txt.
buffers_accounted() { # USER [GUEST_PID]
    local log=$logs/windowserver-$1.log
    # shellcheck disable=SC2024 # the copy is for this user
    sudo -A cat "$(session_dir_of "$1")/current/windowserver.log" > "$log" || return 1
    windows_with_buffers "$log" > "$logs/live-windows.txt"
    same_buffers "$1" && (($(wc -l < "$logs/buffers-$1.txt") == 2 * $(wc -l < "$logs/live-windows.txt"))) || return 1
    [[ -z ${2:-} ]] || ! grep -q "^$2 " "$logs/live-windows.txt"
}
# Calculator is killed, and not Dock or Finder, which the rest of the run needs.
check_killed() { # USER OTHER
    local victim guest count other_before
    victim=$(processes_running "$calculator_program" "$1")
    [[ $victim =~ ^[0-9]+$ ]] || { fail "the Calculator to kill: ${victim:-none}"; return 1; }
    guest=$(guest_pid "$victim")
    wait_for "the buffers of $1 to be those of its windows" 10 buffers_accounted "$1" || { fail "the buffers of $1 are not those of the windows in the compositor's log"; return 1; }
    count=$(($(grep -c "^$guest " "$logs/live-windows.txt" || true) * 2))
    ((count > 0)) || { fail "Calculator, $victim ($guest), has no window with buffers"; return 1; }
    other_before=$(buffers_of "$(server_of "$2")")
    sudo -A kill -KILL "$victim"
    wait_for "the killed app's buffers to go" 15 buffers_accounted "$1" "$guest" || { fail "the compositor or the render server keeps buffers of a killed app"; return 1; }
    [[ $(buffers_of "$(server_of "$2")") == "$other_before" ]] || { fail "$2's buffers changed with it"; return 1; }
    log "TWO_SESSIONS killed user=$1 app=$victim: its $count buffers are gone from the compositor and the render server, and $2 has all of its own"
}

two_sessions_test() {
    local first=$SUGARPLUM_HARNESS_SESSION_BESIDE_OF second=$session_user user both files
    for user in "$first" "$second"; do
        [[ -e /proc/$(server_of "$user") ]] || { fail "$user has no compositor"; return 1; }
        check_windows "$user" && check_buffers "$user" || return 1
    done
    both=$(comm -12 "$logs/buffers-$first.txt" "$logs/buffers-$second.txt")
    [[ -z $both ]] || { fail "both sessions have the buffers $both"; return 1; }
    files=$(sudo -A find /tmp/sugarplum /dev/shm "$(session_dir_of "$first")" "$(session_dir_of "$second")" -name '*.shm' -newer "$logs/state.conf.saved" 2>/dev/null)
    [[ -z $files ]] || { fail "window contents in files: $files"; return 1; }
    check_closed "$first" "$second" && check_closed "$second" "$first" || return 1
    check_render_server "$first" && check_render_server "$second" || return 1
    check_resize "$second" && check_killed "$second" "$first" || return 1
    log "TWO_SESSIONS PASS $first and $second"
}
