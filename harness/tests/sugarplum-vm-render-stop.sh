#!/usr/bin/env bash
# Sourced by sugarplum-vm-native-events.sh at the end of `calculator`: whether another program can be the render server or the Mach
# relay, and whether the session ends when the render server stops. The caller supplies $logs, $sock, $render_program, $ws_pid (the
# compositor, a child of this shell) and processes_running (sugarplum-vm-apple-skylight.sh).
#   render_server_stop_check   While both are attached, a small program inside Darling says that it is the render server, and then that
#                              it is the relay, with a request in the name of another process. Then this kills the real render server,
#                              and the compositor has to exit within a few seconds, with the status 4 and with the lines in its log
#                              that say why. Prints one line, and fails unless it is refused, refused, ended, 4:
#                              RENDER_SERVER_STOP impostor=refused|accepted|unknown relay_impostor=refused|accepted|unknown session=ended|alive status=N
#                              N is `none` if the kill did not end the compositor. If it did, $ws_pid is empty afterwards.
# shellcheck disable=SC2154
# Messages as they are on the socket. The test what_the_impostors_send_and_are_answered_has_these_bytes in rust/crates/ipc/tests/wire.rs
# has the same bytes. First Hello::RenderServer and ToRenderServer::Refused.
render_hello=0100000001
render_refused=0100000001
# Hello::Relay, a FromRelay::Request that asks for the session port in the name of the process 1, and ToRelay::Refused.
relay_hello=0100000000
relay_request=210000000001010101a4c50318000000001800000000000000000000000000000052710000
relay_refused=0100000000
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

# Has the first of the programs that works send the message, and sets $impostor_from. The answer is in FOLDER/NAME.log. One inside
# Darling is best, because it is what an app could do. Fails if none of them could ask.
render_impostor_ask() { # FOLDER NAME MESSAGE
    local from at=/Volumes/SystemRoot
    render_impostor_write "$1"
    for from in darling:/usr/bin/perl darling:/usr/bin/python3 darling:/usr/bin/python host:python3; do
        case $from in
            darling:*perl) timeout -k 2 15 darling shell "${from#*:}" "$at$1/impostor.pl" "$at$sock" "$3" ;;
            darling:*) timeout -k 2 15 darling shell "${from#*:}" "$at$1/impostor.py" "$at$sock" "$3" ;;
            *) timeout -k 2 15 python3 -I "$1/impostor.py" "$sock" "$3" ;;
        esac < /dev/null > "$1/$2.log" 2>> "$1/impostor.err" || true
        impostor_from=$from
        if grep -qE $'^([0-9a-f]+|none)\r?$' "$1/$2.log"; then return 0; fi
    done
    return 1
}

# Whether the impostor was refused for not being what it said. To be refused as the second render server says nothing about who it is.
render_impostor_verdict() { # render|relay IMPOSTOR_LOG WSLOG_SINCE_IT_ASKED
    local answers refused accepted why
    # The byte after the length says which message it is. For the render server 0 is Attached. The relay has no such answer: whatever is
    # not Refused, which is 0, is for a relay that was taken.
    case $1 in
        render) refused=$render_refused accepted='^[0-9a-f]{8}00' why="render server refused .*reason=it is not this session's render server" ;;
        relay) refused=$relay_refused accepted='^[0-9a-f]{8}(0[1-9a-f]|[1-9a-f])' why="Mach relay refused .*reason=it is not this session's Mach relay" ;;
    esac
    answers=$(tr -d '\r' < "$2" | grep -E '^([0-9a-f]+|none)$' | sort -u) || true
    if grep -qE "$accepted" <<< "$answers"; then
        echo accepted
    elif [[ $answers == "$refused" ]] && grep -q "$why" "$3"; then
        echo refused
    else
        echo unknown
    fi
}

# Has a program say that it is the render server or the relay, and sets $verdict.
render_impostor_check() { # FOLDER render|relay MESSAGE
    local lines impostor_from=none
    verdict=unknown
    lines=$(($(wc -l < "$logs/windowserver.log") + 1))
    if render_impostor_ask "$1" "$2-impostor" "$3"; then
        sleep .5
        tail -n "+$lines" "$logs/windowserver.log" > "$1/windowserver-$2-impostor.log"
        verdict=$(render_impostor_verdict "$2" "$1/$2-impostor.log" "$1/windowserver-$2-impostor.log")
        echo "the $2 impostor, $impostor_from, got the answer $(tr -d '\r' < "$1/$2-impostor.log" | head -1)"
    else
        echo "no program could ask the compositor as the $2 impostor (see render-stop/impostor.err)"
    fi
}

render_server_stop_check() {
    local folder=$logs/render-stop lines servers=() state end line impostor relay_impostor session=alive status=none told=yes verdict
    mkdir -p "$folder"
    render_impostor_check "$folder" render "$render_hello"
    impostor=$verdict
    render_impostor_check "$folder" relay "$relay_hello$relay_request"
    relay_impostor=$verdict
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
    echo "RENDER_SERVER_STOP impostor=$impostor relay_impostor=$relay_impostor session=$session status=$status"
    [[ $impostor == refused && $relay_impostor == refused && $session == ended && $status == 4 && $told == yes ]]
}
