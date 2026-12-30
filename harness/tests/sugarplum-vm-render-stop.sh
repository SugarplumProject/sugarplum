#!/usr/bin/env bash
# Sourced by sugarplum-vm-native-events.sh at the end of `calculator`: whether another program can be the render server, and whether the
# session ends when the render server stops. The caller supplies $logs, $sock, $render_program, $ws_pid (the compositor, a child of
# this shell) and processes_running (sugarplum-vm-apple-skylight.sh).
#   render_server_stop_check   While the render server is attached, a small program inside Darling says that it is the render server.
#                              Then this kills the real one, and the compositor has to exit within a few seconds, with the status 4
#                              and with the lines in its log that say why. Prints one line, and fails unless it is refused, ended, 4:
#                              RENDER_SERVER_STOP impostor=refused|accepted|unknown session=ended|alive status=N
#                              N is `none` if the kill did not end the compositor. If it did, $ws_pid is empty afterwards.
# shellcheck disable=SC2154
# ClientMessage::PresentLayerContexts and ServerMessage::PresenterRefused as they are on the socket. The test
# a_render_servers_hello_and_its_answers_have_these_bytes in rust/crates/ipc/tests/wire.rs has the same bytes.
render_hello=0100000000
render_refused=0100000001
# How long the compositor may take to exit, in seconds.
render_stop_limit=${render_stop_limit:-5}

# Writes the program in Perl and in Python: PROGRAM SOCKET MESSAGE sends the message on a new connection and prints the first bytes of
# the answer, or `none`.
render_impostor_write() { # FOLDER
    cat > "$1/impostor.pl" <<'PL'
use Socket;
my ($path, $message) = @ARGV;
socket(my $server, PF_UNIX, SOCK_STREAM, 0) or die "socket: $!";
connect($server, sockaddr_un($path)) or die "connect: $!";
syswrite($server, pack("H*", $message));
my ($ready, $answer) = ("", "");
vec($ready, fileno($server), 1) = 1;
sysread($server, $answer, 64) if select($ready, undef, undef, 3) > 0;
print unpack("H*", $answer) || "none", "\n";
PL
    # For Python 2.7 and 3.
    cat > "$1/impostor.py" <<'PY'
import binascii, socket, sys
path, message = sys.argv[1:]
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.settimeout(3)
server.connect(path)
server.sendall(binascii.unhexlify(message))
try:
    answer = binascii.hexlify(server.recv(64)).decode("ascii")
except socket.timeout:
    answer = ""
sys.stdout.write((answer or "none") + "\n")
PY
}

# Runs the first of the programs that works, and sets $impostor_from. The answer is in FOLDER/impostor.log. One inside Darling is best,
# because it is what an app could do. Fails if none of them could ask.
render_impostor_ask() { # FOLDER
    local from at=/Volumes/SystemRoot
    render_impostor_write "$1"
    for from in darling:/usr/bin/perl darling:/usr/bin/python3 darling:/usr/bin/python host:python3; do
        case $from in
            darling:*perl) timeout -k 2 15 darling shell "${from#*:}" "$at$1/impostor.pl" "$at$sock" "$render_hello" ;;
            darling:*) timeout -k 2 15 darling shell "${from#*:}" "$at$1/impostor.py" "$at$sock" "$render_hello" ;;
            *) timeout -k 2 15 python3 -I "$1/impostor.py" "$sock" "$render_hello" ;;
        esac < /dev/null > "$1/impostor.log" 2>> "$1/impostor.err" || true
        impostor_from=$from
        if grep -qE $'^([0-9a-f]+|none)\r?$' "$1/impostor.log"; then return 0; fi
    done
    return 1
}

# Whether the impostor was refused for not being the render server. To be refused as the second one says nothing about who it is.
render_impostor_verdict() { # IMPOSTOR_LOG WSLOG_SINCE_IT_ASKED
    local answers
    answers=$(tr -d '\r' < "$1" | grep -E '^([0-9a-f]+|none)$' | sort -u) || true
    # The byte after the length says which message it is, and 0 is PresenterAttached.
    if grep -qE '^[0-9a-f]{8}00' <<< "$answers"; then
        echo accepted
    elif [[ $answers == "$render_refused" ]] && grep -q "render server refused .*reason=it is not this session's render server" "$2"; then
        echo refused
    else
        echo unknown
    fi
}

render_server_stop_check() {
    local folder=$logs/render-stop lines servers=() state end line impostor=unknown session=alive status=none told=yes
    local impostor_from=none
    mkdir -p "$folder"
    lines=$(($(wc -l < "$logs/windowserver.log") + 1))
    if render_impostor_ask "$folder"; then
        sleep .5
        tail -n "+$lines" "$logs/windowserver.log" > "$folder/windowserver-impostor.log"
        impostor=$(render_impostor_verdict "$folder/impostor.log" "$folder/windowserver-impostor.log")
        echo "the impostor, $impostor_from, got the answer $(tr -d '\r' < "$folder/impostor.log" | head -1)"
    else
        echo 'no program could ask the compositor to be the render server (see render-stop/impostor.err)'
    fi
    mapfile -t servers < <(processes_running "$render_program")
    state=$(ps -o stat= -p "$ws_pid" 2>/dev/null) || state=
    if [[ -z $state || $state == Z* ]]; then
        echo 'the compositor was gone before the render server was killed'
        session=ended
    elif ((${#servers[@]} != 1)); then
        echo "the processes that run $render_program: ${servers[*]:-none}, and there has to be one"
    else
        echo "killing the render server (pid ${servers[0]})"
        lines=$(($(wc -l < "$logs/windowserver.log") + 1))
        kill -KILL "${servers[0]}" || true
        end=$((SECONDS + render_stop_limit))
        # The compositor is this shell's child: it stays a zombie until it is waited for.
        while state=$(ps -o stat= -p "$ws_pid" 2>/dev/null) || state=; [[ -n $state && $state != Z* ]] && ((SECONDS < end)); do sleep .1; done
        if [[ -z $state || $state == Z* ]]; then
            session=ended
            status=0
            wait "$ws_pid" 2>/dev/null || status=$?
            ws_pid=
        fi
        tail -n "+$lines" "$logs/windowserver.log" > "$folder/windowserver.log"
        for line in 'the render server stopped: ending the session' 'exiting reason=render server gone'; do
            grep -qF "$line" "$folder/windowserver.log" || { echo "the compositor's log does not say: $line"; told=no; }
        done
    fi
    echo "RENDER_SERVER_STOP impostor=$impostor session=$session status=$status"
    [[ $impostor == refused && $session == ended && $status == 4 && $told == yes ]]
}
