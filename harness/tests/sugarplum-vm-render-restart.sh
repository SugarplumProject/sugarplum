#!/usr/bin/env bash
# Sourced by sugarplum-vm-native-events.sh for `calculator` with SUGARPLUM_HARNESS_RENDER_SERVER=1: what happens when the render server
# is killed, and whether another program can take its place meanwhile. The caller supplies $stage, $logs, $DPREFIX, $sock and
# $render_program, start_ready, aqua_snap and processes_running (sugarplum-vm-apple-skylight.sh), and in $calc and
# $apple_skylight what Calculator needs.
#   render_server_restart_check   kills this run's render server. Until launchd's new one is up, a small program inside Darling says
#                                 again and again that it is the render server. Then a second Calculator has to be drawn. The first
#                                 one keeps its last picture: QuartzCore does not connect again. Prints one line and fails unless it
#                                 has the first of each:
#                                 RENDER_SERVER_RESTART impostor=refused|accepted|unknown restarted=yes|no new_app=drawn|no
#                                 Before that it copies the logs to $logs/before-restart/, for the lines about the first Calculator
# shellcheck disable=SC2154
# ClientMessage::PresentLayerContexts and ServerMessage::PresenterRefused as they are on the socket. The test
# a_render_servers_hello_and_its_refusal_have_these_bytes in rust/crates/ipc/tests/wire.rs has the same bytes.
render_hello=0100000008
render_refused=0100000001
# How long the render server may take to come back, in seconds. launchd waits until 10 s after the last start.
render_restart_limit=25

# Writes the program in Perl and in Python: PROGRAM SOCKET MESSAGE SECONDS sends the message on a new connection five times a
# second, and prints a line with the first bytes of each answer. It stops at an answer that is no refusal.
render_impostor_write() { # FOLDER
    cat > "$1/impostor.pl" <<'PL'
use Socket;
my ($path, $message, $seconds, $refused) = @ARGV;
$| = 1;
my $end = time + $seconds;
while (time < $end) {
    socket(my $server, PF_UNIX, SOCK_STREAM, 0) or die "socket: $!";
    connect($server, sockaddr_un($path)) or die "connect: $!";
    syswrite($server, pack("H*", $message));
    my ($ready, $answer) = ("", "");
    vec($ready, fileno($server), 1) = 1;
    sysread($server, $answer, 64) if select($ready, undef, undef, 3) > 0;
    print unpack("H*", $answer) || "none", "\n";
    last if $answer ne pack("H*", $refused);
    close($server);
    select(undef, undef, undef, 0.2);
}
PL
    # For Python 2.7 and 3.
    cat > "$1/impostor.py" <<'PY'
import binascii, socket, sys, time
path, message, seconds, refused = sys.argv[1:]
end = time.time() + float(seconds)
while time.time() < end:
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.settimeout(3)
    server.connect(path)
    server.sendall(binascii.unhexlify(message))
    try:
        answer = binascii.hexlify(server.recv(64)).decode("ascii")
    except socket.timeout:
        answer = ""
    sys.stdout.write((answer or "none") + "\n")
    sys.stdout.flush()
    if answer != refused:
        break
    server.close()
    time.sleep(0.2)
PY
}

# Starts the first of the programs that gets an answer, for SECONDS, and sets $impostor_pid and $impostor_from. The answers are in
# FOLDER/impostor.log. One inside Darling is best, because it is what an app could do. Fails if none of them gets an answer.
render_impostor_start() { # FOLDER SECONDS
    local from i at=/Volumes/SystemRoot
    render_impostor_write "$1"
    for from in darling:/usr/bin/perl darling:/usr/bin/python3 darling:/usr/bin/python host:python3; do
        : > "$1/impostor.log"
        case $from in
            darling:*perl) timeout -k 2 "$(($2 + 15))" darling shell "${from#*:}" "$at$1/impostor.pl" "$at$sock" "$render_hello" "$2" "$render_refused" ;;
            darling:*) timeout -k 2 "$(($2 + 15))" darling shell "${from#*:}" "$at$1/impostor.py" "$at$sock" "$render_hello" "$2" "$render_refused" ;;
            *) timeout -k 2 "$(($2 + 15))" python3 -I "$1/impostor.py" "$sock" "$render_hello" "$2" "$render_refused" ;;
        esac < /dev/null >> "$1/impostor.log" 2>> "$1/impostor.err" &
        impostor_pid=$!
        impostor_from=$from
        for ((i = 0; i < 50; i++)); do
            if grep -qE $'^([0-9a-f]+|none)\r?$' "$1/impostor.log"; then return 0; fi
            kill -0 "$impostor_pid" 2>/dev/null || break
            sleep .2
        done
        kill -TERM "$impostor_pid" 2>/dev/null || true
        wait "$impostor_pid" 2>/dev/null || true
    done
    impostor_pid=
    return 1
}

# Whether the impostor was refused: every answer has to be the refusal, and the server has to have refused one for being no render
# server between the lines that say that the old one left and that the next real one attached. A second one is refused too, but that
# says nothing about who it is.
render_impostor_verdict() { # IMPOSTOR_LOG WSLOG_SINCE_THE_KILL
    local answers
    answers=$(tr -d '\r' < "$1" | grep -E '^([0-9a-f]+|none)$' | sort -u) || true
    # The byte after the length says which message it is, and 0 is PresenterAttached.
    if grep -qE '^[0-9a-f]{8}00' <<< "$answers"; then
        echo accepted
    elif [[ $answers == "$render_refused" ]] &&
        sed -n '/render server left/,/render server attached/p' "$2" | grep "render server refused .*reason=it is not this session's render server" > /dev/null; then
        echo refused
    else
        echo unknown
    fi
}

render_server_restart_check() {
    local folder=$logs/restart ws_lines server_lines old=() new=() end impostor=unknown restarted=no new_app=no wid started=no
    local impostor_pid='' impostor_from=none
    mkdir -p "$folder" "$logs/before-restart"
    cp "$logs/windowserver.log" "$logs/render-server.log" "$logs/before-restart/"
    mapfile -t old < <(processes_running "$render_program")
    if ((${#old[@]} != 1)); then
        echo "the processes that run $render_program: ${old[*]:-none}, and there has to be one"
    elif ! render_impostor_start "$folder" 12; then
        echo 'no program could ask the compositor to be the render server (see restart/impostor.err)'
    else
        echo "killing the render server (pid ${old[0]}); the impostor is $impostor_from"
        ws_lines=$(($(wc -l < "$logs/windowserver.log") + 1))
        server_lines=$(($(wc -l < "$logs/render-server.log") + 1))
        kill -KILL "${old[0]}"
        end=$((SECONDS + render_restart_limit))
        while ((SECONDS < end)); do
            mapfile -t new < <(processes_running "$render_program")
            if [[ ${#new[@]} == 1 && ${new[0]} != "${old[0]}" ]] &&
                tail -n "+$server_lines" "$logs/render-server.log" | grep 'render server ready' > /dev/null &&
                tail -n "+$ws_lines" "$logs/windowserver.log" | grep 'render server attached' > /dev/null; then
                restarted=yes
                break
            fi
            sleep .5
        done
        echo "the render server is ${new[*]:-gone} now"
        kill -TERM "$impostor_pid" 2>/dev/null || true
        wait "$impostor_pid" 2>/dev/null || true
        tail -n "+$ws_lines" "$logs/windowserver.log" > "$folder/windowserver.log"
        impostor=$(render_impostor_verdict "$folder/impostor.log" "$folder/windowserver.log")
    fi
    if [[ $restarted == yes ]]; then
        # Of any size with three digits: it can come up in the mode that the first one was left in.
        if start_ready restarted-calculator "$SUGARPLUM_RUNTIME_APPLE/apps/Calculator.app/Contents/MacOS/Calculator" "$calc:$apple_skylight" \
            'window flushed.*size=[0-9][0-9][0-9]x[0-9][0-9][0-9] '; then started=yes; fi
        aqua_snap "$sock" restarted-calculator || true
        # start_ready gives the window of any app but the first Calculator as TextEdit's.
        wid=${text_wid:-}
        if [[ $started == yes && -n $wid ]] &&
            tail -n "+$server_lines" "$logs/render-server.log" | grep -E "frame presented wid=$wid " > /dev/null; then new_app=drawn; fi
    fi
    echo "RENDER_SERVER_RESTART impostor=$impostor restarted=$restarted new_app=$new_app"
    [[ $impostor == refused && $restarted == yes && $new_app == drawn ]]
}
