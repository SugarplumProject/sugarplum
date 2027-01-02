#!/usr/bin/env bash
# Sourced by the runners of apps on Apple's own SkyLight (sugarplum-vm-native-events.sh, sugarplum-vm-finder.sh,
# sugarplum-vm-dock.sh and the scripts of the SDDM session): runtime/skylight.sh, which selects it, which one an app got, the
# compositor's window lists, the report on a run and the verdict lines of sugarplum-vm-apple-skylight.py.
# The caller supplies $stage, $payload and $SUGARPLUM_HARNESS_WINDOWSERVER_BIN (sugarplum-vm-runtime.sh), $logs (with the
# compositor's windowserver.log, the relay's mach-relay.log and the render server's render-server.log), $DPREFIX and $relay_errlog (sugarplum-vm-relay.sh), and for the verdicts $apps (the app names, see sugarplum-vm-apple-skylight.py),
# $mode, $windows_up (1 once the windows the runner waits for are up), $apple_skylight_expected_unhandled,
# $apple_skylight_expected_letters if the apps' keyboard layout is to be checked and, if Finder was to open a folder,
# browser_due=1. $app_end says how the apps ended. The app.log, stack.log, threads.log and
# failed-processes.txt of an app are in $logs or in a directory of its own in there.
# shellcheck disable=SC2154,SC2034
# shellcheck source=runtime/skylight.sh
source "$payload/runtime/skylight.sh"
# SkyLight in the shared cache of Big Sur 20G1443. Darling's stock one has another UUID.
apple_skylight_uuid=370EFABF-8439-32C8-9136-0CB058CEE1A1
# Which SkyLight an app loaded, from the `dyld: loaded:` lines of its output (DYLD_PRINT_LIBRARIES=1): a cache image has the same
# path there as a file on disk, so the UUID decides. Fails unless it is Apple's and nothing else.
apple_skylight_image_line() { # APP APP_LOG
    local images skylight=not-apple
    images=$(LC_ALL=C sed -nE 's|.*dyld: loaded: <([0-9A-F-]+)> .*/SkyLight\.framework/(.*/)?([^/]+)$|\3:\1|p' "$2" 2>/dev/null | sort -u | paste -sd, -) || true
    case $images in
        '') skylight=none ;;
        "SkyLight:$apple_skylight_uuid") skylight=apple ;;
    esac
    echo "APPLE_SKYLIGHT_IMAGE app=$1 skylight=$skylight images=${images:-none}"
    [[ $skylight == apple ]]
}
# Save the compositor's window list as $logs/aw-LABEL.json, with that compositor. Some labels have a comma,
# which the compositor takes in no name, so the file gets its name afterwards.
apple_skylight_window_list() { # SOCKET LABEL
    if ! timeout -k 2 12 "$SUGARPLUM_HARNESS_WINDOWSERVER_BIN" \
        window-list "$1" aw-new.json --timeout 8 ||
        ! mv -f "$logs/aw-new.json" "$logs/aw-$2.json"; then
        echo "window list unavailable ($2)"
        return 1
    fi
}
# One greppable line for an app of the mode (sugarplum-vm-apple-skylight.py): is its window in the server's window list, on
# screen, drawn? For Finder a second one, for its browser window.
apple_skylight_window_line() { # WSLOG APP
    python3 -I "$stage/sugarplum-vm-apple-skylight.py" window "$1" "$logs" --app "$2"
}
# How many frames of an app's window the render server drew, by the render-server.log beside WSLOG. APP is a name as for the verdicts.
# Prints `RENDER_SERVER app=APP frames=N`, without the @LABEL of the name, and fails if there is none.
render_server_line() { # WSLOG APP
    local wslog=$1 app=$2 wid frames
    wid=$(apple_skylight_window_line "$wslog" "$app" | sed -nE 's/.* wid=([0-9]+) .*/\1/p' | head -1) || true
    frames=$(grep -cE "frame presented wid=${wid:-0} " "${wslog%/*}/render-server.log" 2>/dev/null) || true
    echo "RENDER_SERVER app=${app%%@*} frames=${frames:-0}"
    [[ ${frames:-0} != 0 ]]
}
# The host's pids of the processes in Darling that run a program, one on a line: PROGRAM is the path of its file as the kernel names
# it, or `*` and how that ends, and USER whose processes count (default: any). /proc/PID/exe is Darling's loader for all of them, and
# the command line is only what the process says, so this looks for the file among what they can run (/proc/PID/maps). The caller
# sets the array processes_as to a command in front, such as `sudo -A`, for the processes of other users.
processes_proc=${processes_proc:-/proc} # the tests have another one
processes_as=()
processes_running() { # PROGRAM [USER]
    "${processes_as[@]}" python3 -I - "$processes_proc" "$@" <<'PY'
import os, pwd, sys
proc, program, *user = sys.argv[1:]
uid = pwd.getpwnam(user[0]).pw_uid if user else None
for pid in sorted(filter(str.isdigit, os.listdir(proc)), key=int):
    try:
        if uid is not None and os.stat(f"{proc}/{pid}").st_uid != uid:
            continue
        with open(f"{proc}/{pid}/maps", errors="surrogateescape") as maps:
            for line in maps:
                fields = line.rstrip("\n").split(None, 5)
                if len(fields) == 6 and "x" in fields[1] and (
                        fields[5].endswith(program[1:]) if program.startswith("*") else fields[5] == program):
                    print(pid)
                    break
    except OSError:
        pass
PY
}
# Informational: how many wakeups, event fetches and records the server had for an app (no verdict reads it).
apple_skylight_events_line() { # WSLOG APP
    python3 -I "$stage/sugarplum-vm-apple-skylight.py" events "$1" "$logs" --app "$2"
}
# Informational: the frames the server published from an app's Mach window backings (no verdict reads it).
apple_skylight_backing_line() { # WSLOG APP
    python3 -I "$stage/sugarplum-vm-apple-skylight.py" backing "$1" "$logs" --app "$2"
}
# What the keys Q to P must type in a keyboard layout, for $apple_skylight_expected_letters. Nothing for a layout that is not
# checked.
apple_skylight_layout_letters() { # LAYOUT
    case $1 in
        de) echo qwertzuiop ;;
        us) echo qwertyuiop ;;
    esac
}
# The keyboard layout the first app has, by what its keys Q to P type. Fails if that is not what $apple_skylight_expected_letters
# says.
apple_skylight_layout_line() { # WSLOG
    python3 -I "$stage/sugarplum-vm-apple-skylight.py" layout "$1" "$logs" --app "${apps[0]}" \
        --expect-letters "${apple_skylight_expected_letters:-}"
}
# Informational: how long the app took to draw after each press (no verdict reads it). Only in the modes with one app, because
# the log does not say which process a click went to.
apple_skylight_latency_line() {
    local pid
    [[ ${#apps[@]} == 1 ]] || return 0
    pid=$(python3 -I "$stage/sugarplum-vm-apple-skylight.py" pid "$1" "$logs" --app "${apps[0]}")
    if [[ -z $pid ]]; then
        echo 'APPLE_SKYLIGHT_LATENCY none (no Mach connection logged)'
        return 0
    fi
    python3 -I "$stage/sugarplum-vm-input-latency.py" "$1" "$pid"
}
# The last line of the run: ok or degraded, and why. The menu steps of calculator are required if they were due: the window
# came up and the clicks are on. So is Finder's browser window.
apple_skylight_result_line() {
    local args=() name
    for name in "${apps[@]}"; do args+=(--app "$name"); done
    for name in "${apple_skylight_expected_unhandled[@]}"; do args+=(--expect-unhandled "$name"); done
    if [[ $windows_up != 1 ]]; then
        args+=(--startup-failed)
    elif [[ $mode == calculator && ${SUGARPLUM_HARNESS_CALCULATOR_CLICKS:-1} != 0 ]]; then
        args+=(--require-menus)
    fi
    if [[ ${browser_due:-0} == 1 ]]; then args+=(--require-browser); fi
    if [[ -n ${apple_skylight_expected_letters:-} ]]; then args+=(--expect-letters "$apple_skylight_expected_letters"); fi
    python3 -I "$stage/sugarplum-vm-apple-skylight.py" result "$1" "$logs" "${args[@]}"
}
# The lines a run ends with, on stdout and in the report, which must be there already.
apple_skylight_verdict() { # WSLOG
    local name
    {
        for name in "${apps[@]}"; do
            apple_skylight_events_line "$1" "$name" || true
            apple_skylight_backing_line "$1" "$name" || true
        done
        apple_skylight_layout_line "$1" || true
        apple_skylight_latency_line "$1" || true
        apple_skylight_result_line "$1" || true
    } | tee -a "$logs/apple-skylight-report.txt" || true
}
# Remove what AppKit restores at an app's next launch from the prefix's home folder: the saved window state, and the list of
# autosaved documents, with which TextEdit opens the unsaved text of an earlier run again. Refuses a folder that is not inside
# $DPREFIX once links are followed. Call it while Darling is down.
apple_skylight_forget_windows() { # BUNDLE_ID...
    local prefix folder saved id
    [[ -n ${DPREFIX:-} ]] || { echo 'ERROR: DPREFIX is not set: not removing any saved window state' >&2; return 1; }
    prefix=$(cd -P -- "$DPREFIX" && pwd -P) || return 1
    for folder in 'Saved Application State' 'Autosave Information'; do
        saved="$prefix/Users/$(id -un)/Library/$folder"
        [[ -d $saved ]] || continue
        saved=$(cd -P -- "$saved" && pwd -P) || return 1
        if [[ $saved != "$prefix"/?* ]]; then
            echo "ERROR: $saved is not inside $prefix: not removing any saved window state" >&2
            return 1
        fi
        for id; do rm -rf -- "$saved/$id.savedState" "$saved/$id.plist"; done
    done
}
# The report on the apps, from the compositor's and the relay's logs and the apps' output.
apple_skylight_report() {
    local report=$logs/apple-skylight-report.txt wslog=$logs/windowserver.log name dir app dirs=() frame_log=$logs/render-server.log
    for dir in "$logs" "$logs"/*/; do
        if [[ -f ${dir%/}/app.log ]]; then dirs+=("${dir%/}"); fi
    done
    {
        echo "== connection"
        grep -E 'Mach (connection|application)' "$wslog" | head -5 || echo "(no Mach connection logged)"
        echo "== routines in first-use order: name id outcome count (answered=from state, stored=kept on the connection, provisional=stand-in, unhandled)"
        grep -oE 'mach routine=[A-Za-z0-9_?]+ id=[0-9]+ port=[A-Za-z]+ pid=[0-9]+ outcome=[a-z]+' "$wslog" | awk '
            { key=$2" "$3" "$6; if (!(key in n)) order[++k]=key; n[key]++ }
            END { for (i=1;i<=k;i++) printf "  %s x%d\n", order[i] "", n[order[i]] }
            ' | sed -E 's/routine=//; s/id=//; s/outcome=//' || true
        grep -oE 'unhandled routine=[A-Za-z0-9_]+ id=[0-9]+' "$wslog" | sort -u | sed 's/^/  (first call) /' || true
        echo "== how the apps ended: ${app_end:-unknown}"
        for app in "${dirs[@]/%//app.log}"; do
            echo "-- ${app#"$logs"/}: crash trace (anchored on [crash_trace] signal= and its frames)"
            grep -E '^\[crash_trace\] (signal=|rip=|pc |#[0-9]+:)' "$app" | head -40 || true
            echo "-- ${app#"$logs"/}: tail"
            tail -n 40 "$app"
        done
        echo "== which SkyLight the apps loaded (dyld image lines; then what is at its path in the prefix: nothing)"
        grep -E 'dyld: loaded:.*(SkyLight|WatchdogClient)' "${dirs[@]/%//app.log}" < /dev/null 2>/dev/null || echo "(no SkyLight/WatchdogClient dyld line in an app.log)"
        local sky=$DPREFIX/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A
        ls -l "$sky/SkyLight" 2>&1 || true
        echo "== where an app was stuck at the deadline (gdb sample taken before the kill, thread 1 is the main thread; raw frames"
        echo "   on the VM, symbolize them on the Mac with harness/tools/symbolize-frames.py <this report or stack.log>)"
        for dir in "${dirs[@]}"; do
            [[ -f $dir/stack.log ]] || continue
            echo "-- $dir/"
            awk '/^=== Thread /{n++} n==1' "$dir/stack.log" | head -60
            echo "-- thread states"
            cat "$dir/threads.log" 2>/dev/null || true
        done
        echo "== the compositor's window list at the deadline (aw-*.json: number, owner_pid, bounds, level, ordered_in, title)"
        for f in "$logs"/aw-*.json; do
            [[ -f $f ]] || continue
            echo "-- ${f##*/}"
            python3 -I -c 'import json,sys
d=json.load(open(sys.argv[1]))
print("   %d windows, %d not ordered in, %d not on screen" % (d["count"], sum(not w["ordered_in"] for w in d["windows"]), sum(not w["onscreen"] for w in d["windows"])))
for w in d["windows"]:
    b=w["bounds"]; print("   #%d pid=%d conn=%#x level=%d %dx%d@%d,%d ordered_in=%s onscreen=%s tags=%s title=%r" % (w["number"],w["owner_pid"],w["connection"],w["level"],b["w"],b["h"],b["x"],b["y"],w["ordered_in"],w["onscreen"],w["tags"],w["title"]))' "$f" || true
        done
        echo "== render server and frames (its connection, and what it presented, per window)"
        grep -E 'render server (attached|refused)|presenter message refused' "$wslog" | head -5 || echo "(no render server attached)"
        grep -E 'presenter|frame presented' "$frame_log" 2>/dev/null | head -8 || true
        grep -oE 'frame presented wid=[0-9]+' "$frame_log" 2>/dev/null | sort | uniq -c | sed 's/^/   frames: /' || true
        grep -c 'frame presented' "$frame_log" 2>/dev/null | sed 's/^/   total frame lines: /' || true
        echo "   screenshots: $(ls "$logs"/*.png 2>/dev/null | tr '\n' ' ')"
        for name in "${apps[@]}"; do apple_skylight_window_line "$wslog" "$name"; done
        echo "== window life in the server log (created / released / disconnected, in order)"
        grep -E 'window (created|released)|client disconnected|Mach connection' "$wslog" | tail -n 30 || true
        echo "== display system state: how often and how answered (full = the state, unchanged = empty)"
        grep -oE 'display system state pid=[0-9]+ cached_seed=[0-9]+ seed=[0-9]+ answer=[a-z]+' "$wslog" | sed -E 's/ pid=[0-9]+//' | sort | uniq -c || true
        echo "== every client of the relay, by pid (the server's own view; names are from the connection lines and the deadline process list)"
        local pids pid procs=
        for dir in "$logs" "${dirs[@]}"; do
            if [[ -f $dir/failed-processes.txt ]]; then procs=$dir/failed-processes.txt; break; fi
        done
        pids=$(grep -oE 'mach routine=[A-Za-z0-9_?]+ id=[0-9]+ port=[A-Za-z]+ pid=[0-9]+' "$wslog" | sed -E 's/.* pid=//' | sort -un)
        for pid in $pids; do
            echo "-- pid $pid: $(grep -E "Mach (connection|application).* pid=$pid( |\$)" "$wslog" | head -2 | tr '\n' ' ')"
            [[ -z $procs ]] || grep -E "^ *$pid " "$procs" | head -1 | sed 's/^/   process: /' || true
            grep -E "mach routine=[A-Za-z0-9_?]+ id=[0-9]+ port=[A-Za-z]+ pid=$pid " "$wslog" | grep -oE 'routine=[A-Za-z0-9_?]+ id=[0-9]+ port=[A-Za-z]+ pid=[0-9]+ outcome=[a-z]+' \
                | sed -E 's/ pid=[0-9]+//' | awk '{ k=$0; if (!(k in n)) o[++c]=k; n[k]++ } END { for (i=1;i<=c;i++) printf "   %s x%d\n", o[i], n[o[i]] }'
        done
        [[ -n $pids ]] || echo "(no Mach client sent a routine)"
        echo "== helper processes (a helper has no section of its own in the server log unless it is a relay client, above)"
        helper_section() {
            local name=$1 pattern=$2 log=$3
            echo "-- $name"
            if [[ -n $procs ]] && grep -Eq "$pattern" "$procs"; then
                echo "   running at the deadline: $(grep -E "$pattern" "$procs" | head -1)"
            elif [[ -n $procs ]]; then
                echo "   NOT running at the deadline"
            else
                echo "   (no deadline process list: the app started or ended without the failed-start sample)"
            fi
            if [[ -f $log ]]; then tail -n 25 "$log" | sed 's/^/   | /'; else echo "   (no log at $log)"; fi
        }
        helper_section launchservicesd '/CoreServices/launchservicesd|apple-launchservicesd' "$DPREFIX/var/log/apple-launchservicesd.stderr"
        helper_section 'RunningBoard (sugarplum-runningboardd)' 'sugarplum-runningboardd' "$DPREFIX/var/log/apple-runningboardd.stderr"
        helper_section lsd '/usr/libexec/lsd' "$DPREFIX/var/log/apple-db.stderr"
        helper_section 'filecoordinationd (starts when an app first needs it)' '/usr/sbin/filecoordinationd|apple-filecoordination' "$DPREFIX/var/log/apple-filecoordination.stderr"
        helper_section 'appleeventsd (starts when an app first needs it)' '/CoreServices/appleeventsd|apple-appleeventsd' "$DPREFIX/var/log/apple-appleeventsd.stderr"
        helper_section 'fontd (starts when an app first needs it)' '/Support/fontd' "$DPREFIX/var/log/apple-fontd.stderr"
        helper_section 'fontworker (starts when fontd needs it)' '/Support/fontworker' "$DPREFIX/var/log/apple-fontworker.stderr"
        helper_section 'CVMServer (starts when an app first needs it)' '/Libraries/CVMServer' "$DPREFIX/var/log/apple-cvmserver.stderr"
        helper_section 'CVMCompiler 2 (starts when CVMServer needs it)' '/Libraries/CVMCompiler 2' "$DPREFIX/var/log/apple-cvmcompiler.stderr"
        helper_section 'CVMCompiler 3 (starts when CVMServer needs it)' '/Libraries/CVMCompiler 3' "$DPREFIX/var/log/apple-cvmcompiler-1.stderr"
        echo "-- launchservicesd lines the run copied: $(wc -l < "$logs/launchservicesd.log" 2>/dev/null || echo 0)"
        tail -n 20 "$logs/launchservicesd.log" 2>/dev/null || true
        echo "== last 30 relay lines"
        tail -n 30 "$logs/mach-relay.log" 2>/dev/null || echo "(no relay log)"
    } > "$report" 2>&1
    cat "$report"
}
# The host's Darling processes (pid, parent, state, command) at this moment: which helpers run and under which pid.
snapshot_processes() {
    ps -eo pid=,ppid=,stat=,args= | grep -E 'mldr|launchservicesd|runningboard|/lsd|filecoordination|appleeventsd|/CVM(Server|Compiler)|sugarplum-mach-relay|sugarplum-render-server|darlingserver|launchd' | grep -v grep > "$1" || true
}
