#!/usr/bin/env bash
# Offline tests (no VM, no Darling) of the checks that decide whether the runners on the Mach relay pass, with doctored logs and a
# fake prefix directory. Each section runs the check on input it must accept and on input it must refuse:
#  1. sugarplum-vm-relay.sh: paired passes only with both apps' pids on the relay, and if the server released the windows of
#     Calculator's own connection once it was killed; the plist is removed on every exit path;
#  2. sugarplum-vm-thermal.sh: the `THERMAL ... host_thermal=` line, with and without the stream;
#  3. sugarplum-vm-apple-skylight.py and .sh, and their use in sugarplum-vm-native-events.sh: `drawn=` and
#     `APPLE_SKYLIGHT_RESULT` with its startup and menu reasons, removing the saved window state inside the prefix only;
#     layout-de's check of the typed text; the scroll mode's checks; paired's result line, its front-window and menu
#     checks and its list labels; and textedit-windows' checks of the windows and the file when it saves and opens one, and
#     that cleanup() removes that file and no other; the check that the session ends when the render server is killed
#     (sugarplum-vm-render-stop.sh), with the real impostor and a made-up server; and what sugarplum-vm-two-sessions.sh says of
#     the render servers of two users;
#  4. sugarplum-vm-memory-entry.sh with a fake `darling` and probe: a Darling that does not boot, or a host file without
#     pattern B, fails the run.
# Needs Bash 5.
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2154,SC2329 # literal text of the runners, and variables and stubs the functions eval'd from the runners read ($stage, $logs, $ws_pid, $app_pids)
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
runtime=$(cd "$here/../../runtime" && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# The runners and what they share with the session, as they are staged.
staged=$tmp/staged
mkdir -p "$staged/payload"/{bin,images}
ln -s "$here"/sugarplum-vm-* "$staged/"
ln -s "$runtime" "$staged/payload/"
printf '#!/bin/sh\n' > "$staged/payload/bin/sugarplum-mach-relay"
printf '/A/One\n/B/Two\n' > "$staged/payload/images/calculator-boundary-selection.txt"
stage=$staged payload=$staged/payload
export SUGARPLUM_RUNTIME_PAYLOAD=$staged/payload SUGARPLUM_RUNTIME_APPLE=/home/tester/apple

# --- 1. the checks of the relay ------------------------------------------------------------------------------
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$here/sugarplum-vm-relay.sh"
# shellcheck source=runtime/render-server.sh
source "$runtime/render-server.sh"

# paired kills Calculator (cid 65538, pid 1234), and the server must release the windows of that connection. Another client (cid
# 65540, pid 999) goes meanwhile, and so does one with a pid that Calculator's is a prefix of.
ws=$tmp/windowserver.log
released() { relay_windows_released "$ws" "$1" || echo refused; }
cat > "$ws" <<'LOG'
x INFO y: window released at disconnect cid=65538 pid=1234 windows=1
x INFO y: Mach connection pid=999 cid=65540 bundle=com.apple.other flags=0
x INFO y: Mach connection pid=1234 cid=65538 bundle=com.apple.calculator flags=0
x INFO y: window released at disconnect cid=65540 pid=999 windows=1
x INFO y: window released at disconnect cid=65541 pid=12345 windows=1
x INFO y: client disconnected (remaining=2)
LOG
[[ $(released 1234) == refused ]] || fail "a release before the connection, or of another client, passed for Calculator: $(released 1234)"
echo 'x INFO y: window released at disconnect cid=65539 pid=1234 windows=1' >> "$ws"
[[ $(released 1234) == refused ]] || fail "the release of another connection passed: $(released 1234)"
# What a server that forgets the windows logs.
echo 'x INFO y: window released at disconnect cid=65538 pid=1234 windows=0' >> "$ws"
[[ $(released 1234) == refused ]] || fail "a release of no window passed: $(released 1234)"
echo 'x INFO y: window released at disconnect cid=65538 pid=1234 windows=2' >> "$ws"
[[ $(released 1234) == *'cid=65538 pid=1234 windows=2' ]] || fail "the release was not found: $(released 1234)"
[[ $(released 123) == refused ]] || fail 'a pid prefix matched the release'
if relay_windows_released "$tmp/missing.log" 1234 > /dev/null; then fail 'a missing log passed'; fi
# The step itself, with a made-up process and window list: the list must have none of Calculator's windows any more.
native=$here/sugarplum-vm-native-events.sh
eval "$(sed -n '/^check_release() {/,/^}/p' "$native")"
release_step() { # OWNER_PID [HOST_PID]: what check_release says when a window of this pid is left
    local logs=$tmp/release calc_pid=1234 sock=x failed_checks=0 owner=$1 host=${2-77}
    local windowserver=fake_windowserver
    mkdir -p "$logs"
    cp "$ws" "$logs/windowserver.log"
    fake_windowserver() { echo "{\"windows\":[{\"number\":1,\"owner_pid\":$owner}]}" > "$logs/aw-released.json"; }
    ps() { if [[ -n $host ]]; then echo "$host mldr /Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/apps/Calculator.app/Contents/MacOS/Calculator"; fi; }
    kill() { echo "$*" > "$logs/killed"; }
    sleep() { :; }
    check_release
    echo "failed=$failed_checks"
}
[[ $(release_step 999) == $'PASS release calculator pid=1234 windows=2\nfailed=0' && $(< "$tmp/release/killed") == '-KILL 77' ]] || fail "the release step: $(release_step 999)"
[[ $(release_step 1234) == 'FAIL release calculator '*$'\nfailed=1' ]] || fail "a window that is still listed passed: $(release_step 1234)"
[[ $(release_step 999 '') == 'FAIL release calculator '*$'\nfailed=1' ]] || fail "no Calculator to kill passed: $(release_step 999 '')"
[[ $(sed -n '/^# --- paired/,$p' "$native" | grep -oE '^(check_apps|check_release|if \(\(failed_checks\)\))' | xargs) == 'check_apps check_release if ((failed_checks))' ]] || fail 'paired does not check the release after the apps and before its verdict'

# paired: Calculator (pid 12) and TextEdit (pid 34) both on the relay. Pids 123 and 340 are too, with these as prefixes.
sides=$tmp/sides.log
cat > "$sides" <<'LOG'
x INFO y: Mach connection pid=123 cid=65538 bundle=com.apple.calculator flags=0
x INFO y: Mach connection pid=340 cid=65539 bundle=com.apple.textedit flags=0
x INFO y: window created pid=34 wid=100
LOG
sides_of() { relay_sides "$sides" "$@" || echo refused; }
[[ $(sides_of 12 34) == $'SIDES calculator=none textedit=none\nrefused' ]] || fail "pids that these are prefixes of: $(sides_of 12 34)"
echo 'x INFO y: Mach connection pid=12 cid=65540 bundle=com.apple.calculatorhelper flags=0' >> "$sides"
[[ $(sides_of 12 340) == $'SIDES calculator=none textedit=mach\nrefused' ]] || fail "another bundle passed for Calculator: $(sides_of 12 340)"
echo 'x INFO y: Mach connection pid=12 cid=65541 bundle=com.apple.calculator flags=0' >> "$sides"
[[ $(sides_of 12 34) == $'SIDES calculator=mach textedit=none\nrefused' ]] || fail "a TextEdit off the relay: $(sides_of 12 34)"
echo 'x INFO y: Mach connection pid=34 cid=65542 bundle=com.apple.textedit flags=0' >> "$sides"
[[ $(sides_of 12 34) == 'SIDES calculator=mach textedit=mach' ]] || fail "the right sides: $(sides_of 12 34)"
[[ $(sides_of 34 12) == $'SIDES calculator=none textedit=none\nrefused' ]] || fail "swapped pids: $(sides_of 34 12)"
[[ $(sides_of 12 '') == refused && $(sides_of '' 34) == refused ]] || fail 'an empty pid passed'
if relay_sides "$tmp/missing.log" 12 34 > /dev/null; then fail 'a missing log passed the sides check'; fi
grep -qE '^ *relay_sides .*\|\| \{ .*exit 1; \}$' "$here/sugarplum-vm-native-events.sh" || fail 'the native runner does not fail when an app is off the relay'

# The plist: installed into a fake prefix, it is gone after a run that exits with an error, with a signal, or normally.
install_and_exit() { # EXIT-STATUS
    local prefix=$tmp/prefix-$1
    (
        trap 'relay_remove "$prefix"' EXIT
        relay_install "$prefix" "$tmp/run/windowserver.sock" "$tmp/mach-relay.log"
        [[ -s $prefix/$relay_plist ]] || exit 99
        exit "$1"
    ) || status=$?
    echo "${status:-0}"
}
status=
[[ $(install_and_exit 3) == 3 ]] || fail 'the install step did not run as expected'
[[ ! -e $tmp/prefix-3/$relay_plist ]] || fail 'the plist is still in the prefix after a failed run'
relay_install "$tmp/prefix-keep" "$tmp/s.sock" "$tmp/l.log"
[[ -s $tmp/prefix-keep/$relay_plist ]] || fail 'relay_install wrote no plist'
relay_filter() { # DEBUG: the log filter of a job installed with that switch
    SUGARPLUM_RUNTIME_RELAY_DEBUG=$1 relay_install "$tmp/prefix-filter" "$tmp/s.sock" "$tmp/l.log"
    python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["EnvironmentVariables"]["SUGARPLUM_LOG"])' "$tmp/prefix-filter/$relay_plist"
}
[[ $(relay_filter '') == info && $(relay_filter 0) == info ]] || fail 'the relay logs each message without being asked to'
[[ $(relay_filter 1) == info,sugarplum_mach_relay=debug ]] || fail 'the debug switch does not reach the relay'
job_program() { # PREFIX: the job's program and arguments
    python3 -I -c 'import plistlib, sys; print(*plistlib.load(open(sys.argv[1], "rb"))["ProgramArguments"])' "$1/$relay_plist"
}
# launchd drops an image list as long as the relay's, so the job runs the wrapper in the image, which has it (test-image-builder.sh).
[[ $(job_program "$tmp/prefix-keep") == '/bin/bash /usr/local/libexec/sugarplum-mach-relay.sh' ]] || fail 'the job does not run the wrapper'
relay_remove "$tmp/prefix-keep"
[[ ! -e $tmp/prefix-keep/$relay_plist ]] || fail 'relay_remove left the plist'
relay_remove "$tmp/never-installed" # nothing to remove is not an error
# The render server's job is installed and removed in the same way. launchd has the name that apps look for.
render_server_install "$tmp/prefix-render" "$tmp/s.sock" "$tmp/r.log"
python3 -I - "$tmp/prefix-render/$render_server_plist" "$tmp" <<'PY' || fail 'the job of the render server'
import plistlib, sys
job, tmp = plistlib.load(open(sys.argv[1], "rb")), sys.argv[2]
assert job["ProgramArguments"] == ["/bin/bash", "/usr/local/libexec/sugarplum-render-server.sh"]
assert job["MachServices"] == {"com.apple.CARenderServer": True}
assert job["KeepAlive"] is False
env = job["EnvironmentVariables"]
assert env["SUGARPLUM_RENDER_SERVER_SOCKET"] == f"/Volumes/SystemRoot{tmp}/s.sock"
assert env["SUGARPLUM_RENDER_SERVER_LOG_FILE"] == f"/Volumes/SystemRoot{tmp}/r.log"
PY
if render_server_wait "$tmp/r.log" 1; then fail 'a render server without a log is ready'; fi
echo 'INFO sugarplum_render_server::host: render server started socket=/x' > "$tmp/r.log"
if render_server_wait "$tmp/r.log" 1; then fail 'a render server that WindowServer did not take yet is ready'; fi
echo 'INFO sugarplum_render_server::host: render server ready' >> "$tmp/r.log"
render_server_wait "$tmp/r.log" 1 || fail 'the render server is not ready'
render_server_remove "$tmp/prefix-render"
[[ ! -e $tmp/prefix-render/$render_server_plist ]] || fail 'render_server_remove left the plist'
render_server_remove "$tmp/never-installed"
# The programs' names have no links in them, as the kernel's have none. The host does not have the files themselves.
ln -s prefix-render "$tmp/prefix-link"
for each in relay:sugarplum-mach-relay render_server:sugarplum-render-server; do
    got=$("${each%:*}_program" "$tmp/prefix-link")
    [[ $got == "$(cd -P "$tmp" && pwd -P)/prefix-render/usr/local/libexec/${each#*:}" ]] || fail "the program of ${each%:*}: $got"
    if "${each%:*}_program" "$tmp/no/such/prefix" 2> /dev/null; then fail "a prefix that is not there has a program of ${each%:*}"; fi
done
# Every runner that installs the relay removes it in its cleanup function, which its EXIT trap runs. For the desktop session the
# launcher does it (test-sddm-session.sh).
for runner in $(grep -lE '^ *relay_install ' "$here"/sugarplum-vm-*.sh); do
    runner=${runner##*/}
    body=$(sed -n '/^cleanup() {/,/^}/p' "$here/$runner")
    [[ $body == *'relay_remove "$DPREFIX"'* ]] || fail "$runner: cleanup() does not remove the relay plist"
    grep -q '^trap cleanup EXIT' "$here/$runner" || fail "$runner: cleanup is not the EXIT trap"
done
for runner in sugarplum-vm-native-events.sh sugarplum-vm-finder.sh sugarplum-vm-dock.sh; do
    [[ $(grep -c '^relay_install ' "$here/$runner") == 1 ]] || fail "$runner does not install the relay in exactly one place"
done
# A compositor that serves a relay is told which one is right, also where there is no render server.
for runner in $(grep -lE '^ *relay_install ' "$here"/sugarplum-vm-*.sh); do
    [[ $(grep -cE '^ *relay_program=\$\(relay_program "\$DPREFIX"\)$' "$runner") == 1 ]] || fail "${runner##*/} does not ask for the path of the relay"
    [[ $(grep -cE '^ *([A-Z_]+=[^ ]* )*aqua_backend_exec .* --mach-relay "\$relay_program" ' "$runner") == 1 ]] || fail "${runner##*/} does not tell the compositor which relay is right"
done
# Those that start apps have the render server too, and tell the compositor which one is right. It is there before the first app, its
# output is kept, and it is removed again. A compositor that ended during the run is noticed before the cleanup stops anything.
for runner in sugarplum-vm-native-events.sh sugarplum-vm-finder.sh sugarplum-vm-dock.sh; do
    order=$(grep -oE '^(relay_install|render_server_install|relay_program=\$\(relay_program "\$DPREFIX"\)|render_program=\$\(render_server_program "\$DPREFIX"\)|aqua_backend_enter|relay_wait|render_server_wait|aqua_check_binaries) ?' "$here/$runner" | sed -E 's/[= ].*//' | xargs)
    [[ $order == 'relay_install render_server_install relay_program render_program aqua_backend_enter relay_wait render_server_wait aqua_check_binaries' ]] || fail "$runner: the order of the steps for the render server: $order"
    [[ $(grep -cE '^ *([A-Z_]+=[^ ]* )*aqua_backend_exec .* --render-server "\$render_program" ' "$here/$runner") == 1 ]] || fail "$runner does not tell the compositor which render server is right"
    order=$(sed -n '/^cleanup() {/,/^}/p' "$here/$runner" | grep -oE '^ +(aqua_compositor_ran|aqua_backend_restore|timeout -k 2 10 darling shutdown|kill |cp -f "\$DPREFIX\$render_server_errlog"|render_server_remove "\$DPREFIX")' | awk '{ print $1 }' | uniq | xargs)
    [[ $order == aqua_compositor_ran\ *' cp render_server_remove'* ]] || fail "$runner: the order of the cleanup: $order"
done
[[ $(sed -n '/^harness_prefix() {/,/^}/p' "$here/sugarplum-vm-runtime.sh") == *'render_server_remove "$DPREFIX"'* ]] || fail 'harness_prefix does not remove a leftover render server'
# What prepares a prefix removes the relay that a killed run left.
[[ $(sed -n '/^harness_prefix() {/,/^}/p' "$here/sugarplum-vm-runtime.sh") == *'relay_remove "$DPREFIX"'* ]] || fail 'harness_prefix does not remove a leftover relay'
# Finder's runner has the compositor up before Darling's first boot, when launchd starts the relay, and gives Finder what an
# app on Apple's SkyLight needs.
finder=$here/sugarplum-vm-finder.sh
order=$(grep -nE '^(apple_skylight_forget_windows|apple_skylight_keyboard_layout|relay_install|render_server_install|aqua_backend_enter|timeout -k 3 25 darling shell uname|relay_wait|render_server_wait|aqua_check_binaries|timeout -k 3 "\$finder_timeout" darling shell) ?' "$finder" | sed -E 's/^[0-9]+:([a-z_]+).*/\1/' | xargs)
[[ $order == 'apple_skylight_forget_windows apple_skylight_keyboard_layout relay_install render_server_install aqua_backend_enter timeout relay_wait render_server_wait aqua_check_binaries timeout' ]] || fail "the order of the Finder runner's steps: $order"
finder_launch=$(sed -n '/^timeout -k 3 "$finder_timeout"/,/^app=/p' "$finder")
for each in '$trace_inserts$app_inserts' 'DYLD_PRINT_LIBRARIES=1'; do
    [[ $finder_launch == *"$each"* ]] || fail "Finder's launch line lacks $each"
done
# A static window has one frame on this path (sequence 1), so the alert is taken from its first frame at its place.
alert_line=$(grep -E '^ *alert=\$\(sed ' "$finder")
alert_in() { local logs=$tmp/alert alert; mkdir -p "$logs"; printf '%s\n' "$@" > "$logs/wayland.log"; eval "$alert_line"; echo "$alert"; }
alert_frame='INFO x: window flushed pid=94 wid=107 pos=(510,148) size=260x284 backing=520x568 stride=2080 seq=1'
[[ $(alert_in "$alert_frame") == 107 ]] || fail "the iCloud alert's only frame is not recognized"
[[ -z $(alert_in "${alert_frame/510,148/0,0}" "${alert_frame/260x284/1280x800}") ]] || fail 'another window is taken for the iCloud alert'
grep -q '^images+=:$apple_skylight$' "$finder" || fail "Finder does not get Apple's SkyLight"
# launch() gives an app the library for the LaunchServices database, and then, last, those that every app gets.
launched() { # the command line it starts
    (
        attempt_dir=$tmp/launched app_pids=()
        mkdir -p "$attempt_dir"
        timeout() { printf '%s\n' "$@"; }
        # shellcheck source=runtime/apps.sh
        source "$runtime/apps.sh"
        launch calculator /C/Calculator /A/One > /dev/null
        wait
        cat "$attempt_dir/app.log"
    )
}
inserts=/usr/lib/libdarling_crash_trace.dylib:/usr/lib/libaqua-app-metadata-test.dylib:/usr/local/libexec/libapple-db-shim.dylib
inserts+=:/usr/lib/libsugarplum-preference-access.dylib:/usr/lib/libsugarplum-mounted-volumes.dylib:/usr/lib/libsugarplum-software-opencl.dylib:/usr/lib/libsugarplum-system-gaps.dylib
grep -qxF "DYLD_INSERT_LIBRARIES=$inserts" <<< "$(launched)" || fail "the libraries that launch() gives an app: $(launched | grep ^DYLD_INSERT)"
# Every app shows its save and open panels itself.
for each in "$runtime/apps:2" "$here"/sugarplum-vm-{dock,dock-launch,finder}:1; do
    [[ $(grep -c -e ' -NSUseRemoteSavePanel NO ' "${each%:*}.sh") == "${each#*:}" ]] || fail "${each%:*}.sh starts an app without AppKit's setting"
done
# The runners give the apps their layout before Darling's launchd is up.
for runner in "$finder" "$here/sugarplum-vm-native-events.sh" "$here/sugarplum-vm-dock.sh"; do
    [[ $(grep -oE '^(apple_skylight_keyboard_layout "\$keyboard_layout"|relay_install)' "$runner" | cut -d' ' -f1 | xargs) == 'apple_skylight_keyboard_layout relay_install' ]] \
        || fail "${runner##*/} does not choose the apps' keyboard layout before it installs the relay"
done
# So does the Dock runner in every mode, and it gives Dock what an app on Apple's SkyLight needs.
dock=$here/sugarplum-vm-dock.sh
order=$(sed -n '/^trap cleanup EXIT/,$p' "$dock" | grep -oE '^(apple_skylight_forget_windows|apple_skylight_keyboard_layout|relay_install|render_server_install|aqua_backend_enter|timeout -k 3 25 darling shell uname|relay_wait|render_server_wait|aqua_check_binaries|timeout -k 3 "\$dock_timeout" darling shell)|source "\$payload/runtime/dock-setup' | awk '{print $1}' | xargs)
[[ $order == 'source apple_skylight_forget_windows apple_skylight_keyboard_layout relay_install render_server_install aqua_backend_enter timeout relay_wait render_server_wait aqua_check_binaries timeout' ]] || fail "the order of the Dock runner's steps: $order"
dock_launch=$(sed -n '/^timeout -k 3 "$dock_timeout"/,/^app=/p' "$dock")
for each in '$trace_inserts$app_inserts"' 'DYLD_PRINT_LIBRARIES=1'; do
    [[ $dock_launch == *"$each"* ]] || fail "Dock's launch line lacks $each"
done
grep -q '^images+=.*:$apple_skylight$' "$dock" || fail "Dock does not get Apple's SkyLight"
grep -q '^    launch "$name" "$exe" "$images:$apple_skylight" ' "$here/sugarplum-vm-lifecycle.sh" || fail "the lifecycle apps do not get Apple's SkyLight"
finder_launch=$(sed -n '/^    timeout -k 3 240 darling shell/,/^    finder_host_pid=/p' "$here/sugarplum-vm-dock-launch.sh")
for each in '$db_inserts$trace_inserts$app_inserts' 'DYLD_PRINT_LIBRARIES=1'; do
    [[ $finder_launch == *"$each"* ]] || fail "Finder's launch line in dock-launch lacks $each"
done
grep -q 'DYLD_INSERT_LIBRARIES="$tracer":/usr/lib/libaqua-app-metadata-test.dylib$db_inserts$trace_inserts$app_inserts ' "$here/sugarplum-vm-finder.sh" || fail "Finder's launch line lacks what the session's Finder has"
grep -q '^    finder_images=.*:$apple_skylight"$' "$here/sugarplum-vm-dock-launch.sh" || fail "Finder does not get Apple's SkyLight in dock-launch"
grep -q '^apple_skylight_forget_windows com.apple.calculator com.apple.finder com.apple.TextEdit$' "$dock" || fail "the Dock runner does not forget the apps' windows"
# SkyLight opens login by its short name, and only an exact path is taken from the cache.
skylight_images=$(source "$here/sugarplum-vm-apple-skylight.sh"; echo "$apple_skylight")
[[ :$skylight_images: == *:/System/Library/PrivateFrameworks/login.framework/login:* ]] || fail "the short path of login is not in \$apple_skylight: $skylight_images"
# Calculator gets its environment from the file dock-setup.sh writes for RunningBoard, in dock-launch and in the desktop session.
rbs_env() { # the file dock-setup.sh writes
    (
        unset SUGARPLUM_RUNTIME_OS_LOG_DEBUG
        DPREFIX=$tmp/rbs-prefix logs=$tmp/rbs-logs
        mkdir -p "$DPREFIX" "$logs"
        # shellcheck source=runtime/dock-setup.sh
        source "$runtime/dock-setup.sh"
        cat "$DPREFIX/var/db/sugarplum-runningboard.env"
    )
}
rbs_file=$(rbs_env)
apple_images=/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:/System/Library/PrivateFrameworks/WatchdogClient.framework/Versions/A/WatchdogClient:/System/Library/PrivateFrameworks/login.framework/login
for each in "SUGARPLUM_RBS_CHILD_LOG=/Volumes/SystemRoot$tmp/rbs-logs/calculator/app.log" DYLD_PRINT_LIBRARIES=1 "DYLD_INSERT_LIBRARIES=$inserts"; do
    grep -qxF "$each" <<< "$rbs_file" || fail "Calculator's environment lacks $each"
done
grep -qE "^DARLING_DYLD_CACHE_PROBE_IMAGE=.*:/A/One:/B/Two:$apple_images\$" <<< "$rbs_file" || fail "Calculator does not get Apple's SkyLight from RunningBoard"
[[ -d $tmp/rbs-logs/calculator ]] || fail "dock-setup.sh does not make Calculator's log directory"
# Dock magnifies its tiles only for the pointer sweep of the Dock runner.
magnified() { python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get("magnification", "no"))' "$tmp/rbs-prefix/Users/$(id -un)/Library/Preferences/com.apple.dock.plist"; }
[[ $(magnified) == no ]] || fail 'Dock magnifies its tiles by default'
dock_magnify=1 rbs_env > /dev/null
[[ $(magnified) == True ]] || fail 'dock_magnify does not reach Dock'
grep -q '^    dock_magnify=${SUGARPLUM_HARNESS_DOCK_SWEEP:-}$' "$dock" || fail 'the Dock runner does not magnify the tiles for the sweep'
# The runner's cleanup reports once Dock was started, and checks the image of Dock and of each app that was started too.
dock_verdict() { # WRONG_APP APP...: the steps of cleanup() with Dock and these apps started, and the status it exits with
    local wrong=$1 rc=0 prior=x stock=x name app_log logs=$tmp/dock-verdict
    shift
    rm -rf "$logs"
    mkdir -p "$logs"
    for name; do
        if [[ $name == dock ]]; then : > "$logs/app.log"; else mkdir "$logs/$name"; : > "$logs/$name/app.log"; fi
    done
    (
        stat() { echo x; }
        apple_skylight_report() { echo report; }
        apple_skylight_image_line() { echo "$1"; [[ $1 != "$wrong" ]]; }
        apple_skylight_verdict() { echo verdict; }
        eval "$(sed -n '/^    if .*apple_skylight_report; fi$/,/apple_skylight_verdict/p' "$dock")"
        echo "rc=$rc"
    ) | grep -v '^Stock dyld' | xargs
}
[[ $(dock_verdict none dock) == 'report dock verdict rc=0' ]] || fail "Dock alone: $(dock_verdict none dock)"
[[ $(dock_verdict none dock calculator finder) == 'report dock calculator finder verdict rc=0' ]] || fail "all three: $(dock_verdict none dock calculator finder)"
for wrong in dock calculator finder; do
    [[ $(dock_verdict "$wrong" dock calculator finder) == 'report dock calculator finder verdict rc=1' ]] || fail "the wrong SkyLight in $wrong passed"
done
[[ $(dock_verdict none) == rc=0 ]] || fail 'a report without Dock'

# --- 2. the thermal line ---------------------------------------------------------------------------------------------
# shellcheck source=harness/tests/sugarplum-vm-thermal.sh
source "$here/sugarplum-vm-thermal.sh"
SUGARPLUM_HARNESS_THERMAL_STREAM=0
[[ $(thermal_note x) == 'THERMAL x elapsed_s='*' host_thermal=unknown' ]] || fail 'no stream is not unknown'
SUGARPLUM_HARNESS_THERMAL_STREAM=1
[[ $(thermal_note serious 3<<< 2) == *'host_thermal=serious' ]] || fail 'a sample of 2 is not serious'
thermal_state=unknown
out=$(thermal_note samples 3<<< $'0\n3\n1')
[[ $out == *'host_thermal=fair' ]] || fail "the last of several samples did not win: $out"
runner=sugarplum-vm-memory-entry.sh
grep -q 'thermal_note start' "$here/$runner" && grep -q 'thermal_note end' "$here/$runner" || fail "$runner does not record the thermal state at the start and the end"

# --- 3. the native runner's verdict lines -------------------------------------------------------------------------------
native=$here/sugarplum-vm-native-events.sh
# The shared wrappers, and the runner's own list and functions, taken from the script so that the test cannot drift from it.
# shellcheck source=harness/tests/sugarplum-vm-apple-skylight.sh
source "$here/sugarplum-vm-apple-skylight.sh"
eval "$(grep '^apple_skylight_expected_unhandled=(' "$native")"
eval "$(sed -n '/^apple_skylight_menu_line() {/,/^}/p;/^check_front() {/,/^}/p;/^check_menu() {/,/^}/p' "$native")"
# What a mode judges, from the runner's own case.
use_mode() { mode=$1; eval "$(sed -n '/^case \$mode in/,/^esac/p' "$native")"; }
use_mode calculator
[[ ${apple_skylight_expected_unhandled[*]} == HWCaptureWindowListToIOSurface ]] || fail 'the expected-unhandled list is not the one routine'
[[ $(grep '^apple_skylight_expected_unhandled=(' "$finder") == 'apple_skylight_expected_unhandled=(HWCaptureWindowListToIOSurface)' ]] || fail "Finder's expected-unhandled list is not the one routine"
stage=$staged
logs=$tmp/skylight
mkdir -p "$logs"
list() { # FILE PID WID ONSCREEN W H
    printf '{"count":2,"windows":[{"number":1,"owner_pid":1,"bounds":{"x":0,"y":0,"w":1280,"h":22},"onscreen":true,"ordered_in":true},{"number":%d,"owner_pid":%d,"bounds":{"x":10,"y":20,"w":%d,"h":%d},"onscreen":%s,"ordered_in":true}]}\n' \
        "$3" "$2" "$5" "$6" "$4" > "$1"
}
base_log() {
    cat <<'LOG'
INFO sugarplum_windowserver_base::skylight::handshake: Mach connection pid=200 cid=65538 bundle=com.apple.calculator flags=0
INFO sugarplum_windowserver_base::operations::frames: window flushed pid=200 wid=100 pos=(10,20) size=232x321 backing=232x321 stride=928 seq=1
INFO sugarplum_windowserver_base::operations::frames: window flushed pid=200 wid=100 pos=(10,20) size=232x321 backing=232x321 stride=928 seq=2
DEBUG sugarplum_windowserver::scene: texture upload pid=200 wid=100 width=232 height=321 upload_us=40
WARN sugarplum_windowserver_base::skylight::request: unhandled routine=HWCaptureWindowListToIOSurface id=29700
LOG
}
window() { apple_skylight_window_line "$logs/windowserver.log" "${1:-calculator}"; }
events() { apple_skylight_events_line "$logs/windowserver.log" "${1:-calculator}"; }
result() { apple_skylight_result_line "$logs/windowserver.log"; }
backing() { apple_skylight_backing_line "$logs/windowserver.log" "${1:-calculator}"; }
# Up to the menu verdicts below: a run whose window came up, with the clicks turned off.
windows_up=1
SUGARPLUM_HARNESS_CALCULATOR_CLICKS=0
rm -f "$logs"/aw-*.json
list "$logs/aw-deadline.json" 200 100 true 232 321
base_log > "$logs/windowserver.log"
[[ $(window) == 'APPLE_SKYLIGHT_WINDOW app=calculator visible=yes drawn=yes frames=2 wid=100 size=232x321 ordered_in=yes onscreen=yes' ]] || fail "good run window line: $(window)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "good run result: $(result)"
# The render server's line: it passes with frames of Calculator's own window (wid 100).
drawn_by() { render_server_line "$logs/windowserver.log" "${1:-calculator}" || echo refused; }
[[ $(drawn_by) == $'RENDER_SERVER app=calculator frames=0\nrefused' ]] || fail "no log of the render server: $(drawn_by)"
echo 'DEBUG sugarplum_presenter::buffers: frame presented wid=1000 width=1 height=1' > "$logs/render-server.log"
[[ $(drawn_by) == $'RENDER_SERVER app=calculator frames=0\nrefused' ]] || fail 'the frame of another window counts'
for each in 1 2; do echo "DEBUG sugarplum_presenter::buffers: frame presented wid=100 width=464 height=642 frame=$each" >> "$logs/render-server.log"; done
[[ $(drawn_by) == 'RENDER_SERVER app=calculator frames=2' ]] || fail "a good run: $(drawn_by)"
[[ $(drawn_by textedit) == $'RENDER_SERVER app=textedit frames=0\nrefused' ]] || fail "an app that is not there: $(drawn_by textedit)"
cp "$logs/aw-deadline.json" "$logs/aw-both-ready.json"
[[ $(drawn_by calculator@both-ready) == 'RENDER_SERVER app=calculator frames=2' ]] || fail "a name with a window list: $(drawn_by calculator@both-ready)"
rm "$logs/render-server.log" "$logs/aw-both-ready.json"
# The native runner asks for that line for each app of its mode, and one without frames fails the run.
native_drawn() { # APP_WITHOUT_FRAMES APP...: the lines, and the status of the run
    (
        without=$1 rc=0
        apps=("${@:2}")
        render_server_line() { echo "$2"; [[ $2 != "$without" ]]; }
        eval "$(sed -n '/^cleanup() {/,/^}/p' "$native" | sed -n '/^    for name in "${apps\[@\]}"; do$/,/^    done$/p')"
        echo "rc=$rc"
    ) | xargs
}
[[ $(native_drawn none calculator textedit) == 'calculator textedit rc=0' && $(native_drawn textedit calculator textedit) == 'calculator textedit rc=1' ]] || fail "the apps that the native runner looks at: $(native_drawn textedit calculator textedit)"
# The informational events line counts the Calculator pid's wakes, fetches (empty ones too) and records, nobody else's.
[[ $(events) == 'APPLE_SKYLIGHT_EVENTS app=calculator wakes=0 fetches=0 records=0' ]] || fail "no event lines: $(events)"
{
    base_log
    cat <<'LOG'
DEBUG sugarplum_windowserver_base::event_queue: mach event wake pid=200 cid=65538
DEBUG sugarplum_windowserver_base::skylight::connection: mach event stream pid=200 cid=65538 records=3 bytes=1020 left=false
DEBUG sugarplum_windowserver_base::skylight::connection: mach event stream pid=200 cid=65538 records=0 bytes=0 left=false
DEBUG sugarplum_windowserver_base::event_queue: mach event wake pid=200 cid=65538
DEBUG sugarplum_windowserver_base::event_queue: mach event wake pid=2000 cid=65540
DEBUG sugarplum_windowserver_base::skylight::connection: mach event stream pid=2000 cid=65540 records=9 bytes=1 left=true
DEBUG sugarplum_windowserver_base::skylight::connection: mach event stream pid=200 cid=65538 records=12 bytes=4000 left=true
LOG
} > "$logs/windowserver.log"
[[ $(events) == 'APPLE_SKYLIGHT_EVENTS app=calculator wakes=2 fetches=3 records=15' ]] || fail "event lines: $(events)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "event lines change the verdict: $(result)"
# The informational backing line counts the frames published for the Calculator pid's windows, nobody else's, and does not
# change the verdict either.
[[ $(backing) == 'APPLE_SKYLIGHT_BACKING app=calculator windows=0 frames=0 opaque=no' ]] || fail "no backing lines: $(backing)"
frame() { echo "DEBUG sugarplum_windowserver_base::skylight::backing::helpers: mach backing frame pid=$1 wid=$2 size=1280x24 rows=0..24 opaque_pixels=$3"; }
{ base_log; frame 200 101 0; frame 200 101 0; frame 2000 102 7; } > "$logs/windowserver.log"
[[ $(backing) == 'APPLE_SKYLIGHT_BACKING app=calculator windows=1 frames=2 opaque=no' ]] || fail "transparent backing frames: $(backing)"
{ base_log; frame 200 101 0; frame 200 103 30720; frame 200 101 0; } > "$logs/windowserver.log"
[[ $(backing) == 'APPLE_SKYLIGHT_BACKING app=calculator windows=2 frames=3 opaque=yes' ]] || fail "backing frames: $(backing)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "backing lines change the verdict: $(result)"
# The informational latency line is for the pid of Calculator's connection, in the modes with one app, whose clicks are all its own.
latency() { apple_skylight_latency_line "$logs/windowserver.log"; }
{
    base_log
    echo '2026-12-23T08:52:41.000000Z DEBUG sugarplum_windowserver_base::input: button code=272 pressed=true'
    echo '2026-12-23T08:52:41.500000Z  INFO sugarplum_windowserver_base::operations::frames: window flushed pid=2000 wid=100 size=1x1'
    echo '2026-12-23T08:52:42.100000Z  INFO sugarplum_windowserver_base::operations::frames: window flushed pid=200 wid=100 size=1x1'
} > "$logs/windowserver.log"
[[ $(latency) == 'APPLE_SKYLIGHT_LATENCY pid=200 presses=1 answered=1 median_ms=1100 max_ms=1100 slow=1 no_frame=0' ]] || fail "latency: $(latency)"
[[ -z $(use_mode paired; latency) ]] || fail 'a latency line in paired'
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "a slow press changes the verdict: $(result)"
: > "$logs/windowserver.log"
[[ $(latency) == 'APPLE_SKYLIGHT_LATENCY none (no Mach connection logged)' ]] || fail "latency without a connection: $(latency)"
base_log > "$logs/windowserver.log"
# The menu line: a window of the app's at level 101 that is on screen, in the list of that label alone.
menu() { apple_skylight_menu_line "$logs/windowserver.log" "$1"; }
menu_list() { # FILE PID LEVEL ONSCREEN
    printf '{"count":1,"windows":[{"number":104,"owner_pid":%d,"level":%d,"bounds":{"x":230,"y":24,"w":230,"h":200},"onscreen":%s,"ordered_in":%s}]}\n' \
        "$2" "$3" "$4" "$4" > "$logs/$1"
}
[[ $(menu menu-open) == 'APPLE_SKYLIGHT_MENU label=menu-open onscreen=unknown wid=0 size=0x0' ]] || fail "no menu list: $(menu menu-open)"
menu_list aw-menu-open.json 200 101 true
[[ $(menu menu-open) == 'APPLE_SKYLIGHT_MENU label=menu-open onscreen=yes wid=104 size=230x200' ]] || fail "an open menu: $(menu menu-open)"
for closed in '200 101 false' '200 0 true' '2000 101 true'; do
    # shellcheck disable=SC2086 # three arguments
    menu_list aw-menu-chosen.json $closed
    [[ $(menu menu-chosen) == 'APPLE_SKYLIGHT_MENU label=menu-chosen onscreen=no wid=0 size=0x0' ]] || fail "no open menu ($closed): $(menu menu-chosen)"
done
# With the clicks on, every menu step must have left its menu open or closed as it should; a missing list does not pass.
menu_result() { SUGARPLUM_HARNESS_CALCULATOR_CLICKS=1 result; }
menu_steps() { # OPEN CHOSEN REOPENED BASIC
    menu_list aw-menu-open.json 200 101 "$1"
    menu_list aw-menu-chosen.json 200 101 "$2"
    menu_list aw-menu-reopened.json 200 101 "$3"
    menu_list aw-menu-basic.json 200 101 "$4"
    # The window line reads the newest list that has a window of the app's.
    touch -t 202601010000 "$logs"/aw-menu-*.json
}
menu_steps true false true false
[[ $(menu_result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "good menu steps: $(menu_result)"
[[ $(unset SUGARPLUM_HARNESS_CALCULATOR_CLICKS; result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail 'good menu steps, clicks on by default'
menu_steps false true false true
[[ $(menu_result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=menu:menu-open,menu:menu-chosen,menu:menu-reopened,menu:menu-basic' ]] || fail "bad menu steps: $(menu_result)"
[[ $(unset SUGARPLUM_HARNESS_CALCULATOR_CLICKS; result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=menu:menu-open,'* ]] || fail 'bad menu steps passed with the clicks on by default'
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "menus required without clicks: $(result)"
# A start that failed is not ok in any mode.
for each in paired calculator layout-de textedit-windows scroll; do
    [[ $(use_mode "$each"; windows_up=0; result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=startup'* ]] || fail "a failed start passed in $each"
done
menu_steps true false false false
[[ $(menu_result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=menu:menu-reopened' ]] || fail "a menu that does not open again: $(menu_result)"
menu_steps true false true false
rm "$logs/aw-menu-basic.json"
[[ $(menu_result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=menu:menu-basic' ]] || fail "a menu step without a window list: $(menu_result)"
# A window that never came up at its size is not ok, however good the rest looks; the menu steps were then never due.
for clicks in 0 1; do
    startup=$(windows_up=0 SUGARPLUM_HARNESS_CALCULATOR_CLICKS=$clicks; result)
    [[ $startup == 'APPLE_SKYLIGHT_RESULT degraded reasons=startup' ]] || fail "a failed start, clicks=$clicks: $startup"
done
# The runner does exactly the steps the verdict wants, in that order.
runner_steps=$(sed -nE 's/^ *for step in (.*); do$/\1/p' "$native" | tr ' ' '\n' | sed 's/.*://' | xargs)
wanted_steps=$(sed -n '/^MENU_STEPS = /p' "$here/sugarplum-vm-apple-skylight.py" | grep -oE '"menu-[a-z]+"' | tr -d '"' | xargs)
[[ -n $runner_steps && $runner_steps == "$wanted_steps" ]] || fail "the runner's menu steps ($runner_steps) are not the verdict's ($wanted_steps)"
rm -f "$logs"/aw-menu-*.json
# Mapped but never drawn: no accepted frame, or no texture upload, is not drawn, and the run is degraded.
grep -v 'window flushed' <(base_log) > "$logs/windowserver.log"
[[ $(window) == *'visible=yes drawn=no frames=0 '* ]] || fail "no frame: $(window)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=not-drawn' ]] || fail "no frame result: $(result)"
grep -v 'texture upload' <(base_log) > "$logs/windowserver.log"
[[ $(window) == *'visible=yes drawn=no frames=2 '* ]] || fail "no upload: $(window)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=not-drawn' ]] || fail "no upload result: $(result)"
# Frames and uploads of another pid or window (pid 2000 starts with 200, wid 1000 with 100) do not count.
{
    grep -v 'window flushed\|texture upload' <(base_log)
    echo 'INFO x: window flushed pid=2000 wid=100 size=1x1'
    echo 'INFO x: window flushed pid=200 wid=1000 size=1x1'
    echo 'DEBUG x: texture upload pid=2000 wid=100 width=1'
    echo 'DEBUG x: texture upload pid=200 wid=1000 width=1'
} > "$logs/windowserver.log"
[[ $(window) == *'drawn=no frames=0 '* ]] || fail "neighbouring ids counted: $(window)"
# Not on screen: not visible, so degraded, even with frames.
base_log > "$logs/windowserver.log"
list "$logs/aw-deadline.json" 200 100 false 232 321
[[ $(window) == *'visible=no drawn=yes '*'onscreen=no' ]] || fail "off screen: $(window)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=not-visible' ]] || fail "off screen result: $(result)"
# A window list of pid 20 (a prefix of 200) is not the app's; with no window of the app's pid the line says so.
list "$logs/aw-deadline.json" 20 100 true 232 321
[[ $(window) == 'APPLE_SKYLIGHT_WINDOW app=calculator visible=no drawn=no frames=0 wid=0 size=0x0 ordered_in=no onscreen=no' ]] || fail "pid prefix: $(window)"
# The newest list that has the app's window wins over an older one.
list "$logs/aw-slow.json" 200 100 false 232 321
touch -t 202601010000 "$logs/aw-slow.json"
list "$logs/aw-deadline.json" 200 100 true 232 321
[[ $(window) == *'visible=yes drawn=yes'* ]] || fail "the newer list was not used: $(window)"
# Routines nobody expected make the result degraded; the expected ones do not.
{ base_log; echo 'WARN x: unhandled routine=SomethingNew id=1'; echo 'WARN x: unhandled routine=Another id=2'; } > "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=unhandled:Another+SomethingNew' ]] || fail "unexpected unhandled: $(result)"
# Every expected routine unhandled is still ok.
{
    base_log
    for name in "${apple_skylight_expected_unhandled[@]}"; do echo "WARN x: unhandled routine=$name id=3"; done
} > "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "expected unhandled: $(result)"
# A UI element may be in front, but it never gets the menu bar. A pid is the app that connected from it last.
cp "$logs/windowserver.log" "$tmp/before-bar-owner.log"
cat >> "$logs/windowserver.log" <<'EOF'
INFO sugarplum_windowserver_base::skylight::handshake: Mach connection pid=77 cid=65550 bundle=com.apple.dock flags=0
INFO sugarplum_windowserver_base::operations::ordering: app activated pid=77 previous=None
DEBUG sugarplum_windowserver_base::operations::ordering: menu bar owner pid=200 cid=65538
EOF
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "Dock in front without the menu bar: $(result)"
echo 'DEBUG sugarplum_windowserver_base::operations::ordering: menu bar owner pid=77 cid=65550' >> "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=bar-owner:dock' ]] || fail "Dock with the menu bar: $(result)"
mv "$tmp/before-bar-owner.log" "$logs/windowserver.log"
# No Mach connection for Calculator, and no log: every reason.
grep -v 'Mach connection' <(base_log) > "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=no-connection,not-visible,not-drawn' ]] || fail "no connection: $(result)"
rm -f "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=no-connection,not-visible,not-drawn' ]] || fail "no log: $(result)"

# TextEdit: the same lines in the modes with it alone, and both apps in paired, which does not require calculator's menu steps.
# TextEdit's window is judged by the list of when both were ready there, since the run closes it.
text_log() { base_log | sed 's/pid=200 cid=65538 bundle=com.apple.calculator/pid=300 cid=65540 bundle=com.apple.textedit/; s/pid=200 wid=100/pid=300 wid=106/; /unhandled/d'; }
rm -f "$logs"/aw-*.json
list "$logs/aw-deadline.json" 300 106 true 601 491
text_log > "$logs/windowserver.log"
for each in layout-de textedit-windows; do
    use_mode "$each"
    # textedit-windows closes the document, so it is judged by the list from right before that.
    if [[ $each == textedit-windows ]]; then cp "$logs/aw-deadline.json" "$logs/aw-fonts-closed.json"; fi
    [[ $(window "${apps[0]}") == 'APPLE_SKYLIGHT_WINDOW app=textedit visible=yes drawn=yes frames=2 wid=106 size=601x491 ordered_in=yes onscreen=yes' ]] || fail "TextEdit's window line in $each: $(window "${apps[0]}")"
    [[ $(SUGARPLUM_HARNESS_CALCULATOR_CLICKS=1; result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "TextEdit's result in $each: $(result)"
    [[ $(latency) == 'APPLE_SKYLIGHT_LATENCY pid=300 '* ]] || fail "TextEdit's latency in $each: $(latency)"
done
{ text_log; echo 'WARN x: unhandled routine=SetWindowListAlpha id=1'; } > "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=unhandled:SetWindowListAlpha' ]] || fail "TextEdit's unhandled routine: $(result)"
# The layout the first app has, by the last of its own lines: a wrong or missing one degrades the result, and fails layout-de.
layout() { apple_skylight_layout_line "$logs/windowserver.log"; }
letters() { echo "DEBUG sugarplum_windowserver_base::skylight::connection: key translation layout pid=$1 letters=$2"; }
use_layout() { # MODE [LAYOUT]: the mode's app, and the letters the runner expects, from its own lines
    unset SUGARPLUM_HARNESS_KEYBOARD_LAYOUT
    if (($# > 1)); then local SUGARPLUM_HARNESS_KEYBOARD_LAYOUT=$2; fi
    use_mode "$1"
    eval "$(sed -n '/^keyboard_layout=/p;/^if .*; then keyboard_layout=de; fi$/p;/^apple_skylight_expected_letters=/p' "$native")"
}
layout_status() { # RC: the status cleanup() exits with
    local rc=$1
    eval "$(sed -n '/^    if \[\[ $mode == layout-de \]\]/,/^    fi/p' "$native")"
    echo "$rc"
}
use_layout layout-de
{ text_log; letters 300 qwertyuiop; letters 300 qwertzuiop; letters 3000 qwertyuiop; } > "$logs/windowserver.log"
[[ $(layout) == 'APPLE_SKYLIGHT_LAYOUT app=textedit pid=300 letters=qwertzuiop expected=qwertzuiop' ]] || fail "German: $(layout)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "German in layout-de: $(result)"
[[ $(layout_status 0) == 0 && $(layout_status 3) == 3 ]] || fail "German changes layout-de's exit status"
{ text_log; letters 300 qwertzuiop; letters 300 qwertyuiop; } > "$logs/windowserver.log"
[[ $(layout) == 'APPLE_SKYLIGHT_LAYOUT app=textedit pid=300 letters=qwertyuiop expected=qwertzuiop' ]] || fail "US in layout-de: $(layout)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=layout:qwertyuiop' ]] || fail "US in layout-de: $(result)"
[[ $(layout_status 0) == 1 && $(layout_status 3) == 3 ]] || fail 'US does not fail layout-de'
{ text_log; letters 3000 qwertzuiop; } > "$logs/windowserver.log"
[[ $(layout) == 'APPLE_SKYLIGHT_LAYOUT app=textedit pid=300 letters=none expected=qwertzuiop' ]] || fail "no layout: $(layout)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=layout:none' ]] || fail "no layout in layout-de: $(result)"
[[ $(layout_status 0) == 1 ]] || fail 'no layout does not fail layout-de'
# The text layout-de typed: the runner's own steps, with a compositor that writes $shown for a picture, and ImageMagick
# stubs that take every picture for a 1x or 2x desktop and crop it to its text and the crop's own arguments.
mkdir "$tmp/text-bin" "$tmp/text-logs"
cat > "$tmp/text-bin/shot" <<'SHOT'
#!/bin/sh
[ -n "$shown" ] || exit 1
printf '%s' "$shown" > "$text_logs/$3"
SHOT
printf '#!/bin/sh\necho "$text_size"\n' > "$tmp/text-bin/identify"
printf '#!/bin/sh\ncat "$1"\necho " $3"\n' > "$tmp/text-bin/convert"
printf '#!/bin/sh\nexit 1\n' > "$tmp/text-bin/spectacle"
chmod +x "$tmp/text-bin/"*
typed_text() { # BACKEND SIZE SHOWN: what the mode prints, with its exit status last
    local status=0
    set +e # so that `set -e` counts in the subshell, as in the runner
    (
        set -Eeuo pipefail
        export PATH=$tmp/text-bin:$PATH text_logs=$tmp/text-logs text_size=$2 shown=$3
        SUGARPLUM_HARNESS_BACKEND=$1 SUGARPLUM_HARNESS_WINDOWSERVER_BIN=$tmp/text-bin/shot stage=$staged logs=$text_logs sock=unused
        mode=layout-de failed_checks=0
        source "$here/sugarplum-vm-backend.sh"
        source "$here/sugarplum-vm-pixels.sh"
        eval "$(sed -n '/^check_layout_text() {/,/^}/p' "$native")"
        layout_de_text=("$(printf 'qwertz y" 51x16+122+141\n' | sha256sum | cut -d' ' -f1)" "$(printf 'qwertz y" 102x32+244+282\n' | sha256sum | cut -d' ' -f1)")
        start_textedit() { :; }
        aqua_backend_maximize() { :; }
        mouse() { :; }
        sleep() { :; }
        keys() { echo "KEYS $*"; }
        snapshot_windows_and_screen() { echo "SNAPSHOT $1"; }
        check_apps() { echo 'Apps: checked'; }
        eval "$(sed -n '/^if \[\[ $mode == layout-de \]\]; then$/,/^fi$/p' "$native")"
    ) 2>&1
    status=$?
    set -e
    echo "status=$status"
}
after_text=$'\nSNAPSHOT deadline\nApps: checked\n'
for backend in winit drm; do
    for size in 1280x800 2560x1600; do
        out=$(typed_text "$backend" "$size" 'qwertz y"')
        [[ $out == *$'\nPASS text layout-de'"$after_text"*$'\nstatus=0' && $out != *FAIL* ]] || fail "the right text, $backend $size: $out"
        for report in 0 1; do
            out=$(SUGARPLUM_HARNESS_PIXEL_REPORT=$report typed_text "$backend" "$size" 'qwerty z@')
            [[ $out == *$'\nFAIL text layout-de'"$after_text"*$'\nstatus=1' && $out != *PASS* ]] || fail "a wrong text, $backend $size, report $report: $out"
        done
    done
    # The picture of the last run is still there, and must not count for one that cannot be taken.
    typed_text "$backend" 1280x800 'qwertz y"' > /dev/null
    out=$(typed_text "$backend" 1280x800 '')
    [[ $out == *$'\nFAIL text layout-de'"$after_text"*$'\nstatus=1' && $out != *PASS* ]] || fail "no screenshot, $backend: $out"
done
[[ $out == 'KEYS '*' 42 3 -3 -42 57 -57'$'\n'* ]] || fail "layout-de leaves the caret in the checked region: $out"
# scroll: the runner's own steps, with a document whose place in $tmp/scroll/top the stub of the input helper moves, and which
# writes what the compositor logs. $wrong is what goes wrong.
mkdir "$tmp/scroll"
python3 -I - "$tmp/scroll/document.gray" <<'PY'
import random, sys
# 60 lines of 14 rows of 26 pixels, 10 of them with ink.
random.seed(28)
rows = [[255] * 26 if n % 14 > 9 else random.choices((0, 255), k=26) for n in range(60 * 14)]
open(sys.argv[1], "wb").write(bytes(value for row in rows for value in row))
PY
scroll_mode() { # WRONG: what the mode prints, with its exit status last
    local status=0
    set +e
    (
        set -Eeuo pipefail
        wrong=$1 mode=scroll failed_checks=0 stage=$staged logs=$tmp/scroll ws=$tmp/scroll/wayland.log
        text_pid=300 text_wid=106 calc_pid=200 calc_wid=107
        echo $((60 * 14 - 380)) > "$logs/top"
        echo 'x: scroll pid=1 wid=1 x=0 y=-9 phase=None, from before the run' > "$ws"
        source "$here/sugarplum-vm-input.sh"
        eval "$(sed -n '/^scroll_text=/p; /^stop_if_app_died() {/,/^}/p; /^check_scroll() {/,/^}/p' "$native")"
        # What stands in for the apps: this shell, and for TextEdit a process that can die.
        command sleep 60 &
        app_pids=("$!" "$BASHPID")
        trap 'kill "${app_pids[0]}" 2>/dev/null || true' EXIT
        scroll_snap() {
            scroll_width=26
            tail -c "+$(($(cat "$logs/top") * 26 + 1))" "$logs/document.gray" | head -c $((380 * 26)) > "$logs/$1.gray" || true
        }
        aqua_input() {
            local pid=$text_pid way=1 amount=0 each event
            local -a events
            if [[ $2 == keys ]]; then echo "KEYS $(($# - 2))"; return 0; fi
            [[ $1 == 18 && $3 == "$ws" && $4 == 560,400 ]] || { echo "input: $*"; return 1; }
            # As the events were in a run on the VM, and as many of the fingers' as those would go on to be.
            if [[ $2 == wheel ]]; then
                events=(1:None 7:None 24:None 36:None 46:None)
                case $wrong in
                    lost) events=("${events[@]:1}") ;;
                    unaccelerated) events=(1:None 1:None 1:None 1:None 1:None) ;;
                esac
            else
                events=(5:Began 25:Changed 40:Changed 40:Changed 40:Changed 0:Ended)
                case $wrong in
                    unended) unset 'events[-1]' ;;
                    short) events=(5:Began 25:Changed 0:Ended) ;;
                    dies)
                        kill "${app_pids[0]}"
                        while kill -0 "${app_pids[0]}" 2>/dev/null; do command sleep .01; done
                        return 0
                        ;;
                esac
            fi
            case $5 in 5 | 0,15) ;; -5 | 0,-15) way=-1 ;; *) echo "input: $*"; return 1 ;; esac
            [[ $wrong != nothing ]] || return 0
            if [[ $wrong == inverted ]]; then way=$((-way)); fi
            if [[ $wrong == elsewhere ]]; then pid=$calc_pid; fi
            for event in "${events[@]}"; do
                each=$((way * ${event%:*})) amount=$((amount + way * ${event%:*}))
                echo "x: scroll pid=$pid wid=$text_wid x=0 y=$each phase=${event#*:}" >> "$ws"
            done
            if [[ $wrong == targetless ]]; then echo 'x: scroll without a target x=0 y=9 phase=None' >> "$ws"; fi
            if [[ $wrong != still ]]; then echo $(($(cat "$logs/top") - amount)) > "$logs/top"; fi
        }
        start_textedit() { :; }
        start_calculator() { :; }
        aqua_backend_maximize() { :; }
        calculator_position() { echo '171 51'; }
        raise_calculator() { :; }
        check_front() { echo "FRONT $1 $2"; }
        mouse() { :; }
        sleep() { :; }
        snapshot_windows_and_screen() { echo "SNAPSHOT $1"; }
        check_apps() { echo 'Apps: checked'; }
        eval "$(sed -n '/^if \[\[ $mode == scroll \]\]; then$/,/^fi$/p' "$native")"
    ) 2>&1
    status=$?
    set -e
    echo "status=$status"
}
out=$(scroll_mode none)
# A key code for each press and release: 60 numbers of 111 digits, and a Return between them.
[[ $out == 'FRONT scroll-text textedit'$'\n''KEYS 340'$'\n'* && $out == *$'\nCompleted scroll sequence\nstatus=0' && $out != *FAIL* ]] || fail "scroll: $out"
for line in 'wheel-down text direction=down moved=114' \
    'wheel-down delivered direction=down events=5 points=0,114 phases=None expected=5 events, over 5 points' \
    'wheel-up text direction=up moved=-114' 'fingers-down text direction=down moved=150' 'fingers-up text direction=up moved=-150' \
    'fingers-up delivered direction=up events=6 points=0,-150 phases=Began,Changed,Ended expected=one gesture, 131 to 184 points' \
    'behind text direction=down moved=114'; do
    [[ $out == *$'\n'"PASS scroll $line"$'\n'* ]] || fail "scroll does not print '$line': $out"
done
[[ $out == *'FRONT scroll-raised calculator'*'scroll behind '*'FRONT scroll-behind calculator'* ]] || fail "scroll does not check that Calculator stays in front: $out"
for wrong in nothing:10 inverted:10 still:5 elsewhere:5 targetless:5 lost:3 unaccelerated:3 unended:2 short:2; do
    out=$(scroll_mode "${wrong%:*}")
    [[ $(grep -c '^FAIL scroll ' <<< "$out") == "${wrong#*:}" && $out == *$'\nstatus=1' ]] || fail "scroll with ${wrong%:*}: $out"
done
# An app that dies stops the mode, in one line.
out=$(scroll_mode dies)
[[ $(grep -c '^FAIL ' <<< "$out") == 1 && $out == *$'\nFAIL scroll fingers-down: TextEdit died (exited rc=143), so the rest is skipped\nstatus=1' ]] \
    || fail "scroll with an app that dies: $out"
# The other modes expect the layout they were given, if it is one of the two, and keep their exit status.
use_layout textedit-windows
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=layout:none' && $(layout_status 0) == 0 ]] || fail "no layout in textedit-windows: $(result)"
{ text_log; letters 300 qwertyuiop; } > "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "US by default: $(result)"
use_layout textedit-windows de
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=layout:qwertyuiop' ]] || fail "US for de: $(result)"
use_layout textedit-windows fr
[[ $(layout) == 'APPLE_SKYLIGHT_LAYOUT app=textedit pid=300 letters=qwertyuiop expected=none' ]] || fail "a layout that is not checked: $(layout)"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "a layout that is not checked: $(result)"
unset apple_skylight_expected_letters
use_mode paired
{ base_log; text_log; } > "$logs/windowserver.log"
mv "$logs/aw-deadline.json" "$logs/aw-both-ready.json"
list "$logs/aw-deadline.json" 200 100 true 232 321
[[ $(menu_result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "both apps: $(menu_result)"
[[ $(window calculator) == *' app=calculator visible=yes '*' wid=100 '* && $(window textedit@both-ready) == *' app=textedit visible=yes '*' wid=106 '* ]] || fail 'the window lines of both apps'
# A later list with TextEdit's window gone does not count, but the list of when both were ready must have it.
list "$logs/aw-later.json" 300 106 false 601 491
[[ $(menu_result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "TextEdit's closed window: $(menu_result)"
rm "$logs/aw-later.json" "$logs/aw-both-ready.json"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=textedit:not-visible,textedit:not-drawn' ]] || fail "no list of when both were ready: $(result)"
base_log > "$logs/windowserver.log"
[[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=textedit:no-connection,textedit:not-visible,textedit:not-drawn' ]] || fail "TextEdit off the relay: $(result)"
if python3 -I "$here/sugarplum-vm-apple-skylight.py" result "$logs/windowserver.log" "$logs" --app preview > /dev/null 2>&1; then fail 'an unknown app was accepted'; fi

# Dock: its window is one at level 20, not the desktop picture behind everything, and of several the one it draws.
(
    mode=dock apps=(dock) windows_up=1 logs=$tmp/dock-logs
    mkdir "$logs"
    python3 -I - "$logs/aw-dock.json" <<'PY'
import json, sys
def window(number, level, onscreen=True):
    return {"number": number, "owner_pid": 91, "level": level, "title": "", "onscreen": onscreen, "ordered_in": onscreen,
            "bounds": {"x": 0, "y": 0, "w": 1280, "h": 800}}
windows = [window(103, 20), window(102, 20), window(101, 20, False), window(100, -2147483624, False)]
json.dump({"count": len(windows), "windows": windows}, open(sys.argv[1], "w"))
PY
    dock_log() {
        echo 'INFO x: Mach connection pid=91 cid=65538 bundle=com.apple.dock flags=0'
        for wid; do
            echo "INFO x: window flushed pid=91 wid=$wid pos=(0,0) size=1280x800 seq=1"
            echo "DEBUG x: texture upload pid=91 wid=$wid width=1280"
        done
    }
    dock_log 100 102 > "$logs/windowserver.log"
    [[ $(window dock) == 'APPLE_SKYLIGHT_WINDOW app=dock visible=yes drawn=yes frames=1 wid=102 size=1280x800 ordered_in=yes onscreen=yes' ]] || fail "Dock's window: $(window dock)"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "a good Dock run: $(result)"
    dock_log 100 > "$logs/windowserver.log"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=not-drawn' ]] || fail "only the desktop picture drawn: $(result)"
)

# SystemUIServer and ControlCenter: the window is a status item, not a larger one at another level.
for name in systemuiserver controlcenter; do (
    mode=$name apps=("$name") windows_up=1 logs=$tmp/$name-logs
    mkdir "$logs"
    python3 -I - "$logs/aw-$name.json" <<'PY'
import json, sys
def window(number, level, w, h, onscreen):
    return {"number": number, "owner_pid": 95, "level": level, "title": "", "onscreen": onscreen, "ordered_in": onscreen,
            "bounds": {"x": 0, "y": 0, "w": w, "h": h}}
windows = [window(111, 25, 38, 24, True), window(112, 0, 240, 320, False)]
json.dump({"count": len(windows), "windows": windows}, open(sys.argv[1], "w"))
PY
    echo "INFO x: Mach connection pid=95 cid=65539 bundle=com.apple.$name flags=0
INFO x: window flushed pid=95 wid=111 pos=(0,0) size=38x24 seq=1
DEBUG x: texture upload pid=95 wid=111 width=38" > "$logs/windowserver.log"
    [[ $(window "$name") == "APPLE_SKYLIGHT_WINDOW app=$name visible=yes drawn=yes frames=1 wid=111 size=38x24 ordered_in=yes onscreen=yes" ]] || fail "the window of $name: $(window "$name")"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "a good run of $name: $(result)"
); done

# Finder: a line for its largest window, the desktop, and one for its browser window, which only counts where it was due.
(
    mode=finder apps=(finder) windows_up=1 browser_due=0 logs=$tmp/finder-logs
    mkdir "$logs"
    finder_list() { # LABEL [WINDOW-JSON]...: the desktop and these
        python3 -I - "$logs/aw-$1.json" "${@:2}" <<'PY'
import json, sys
def window(number, level, title, w, h, onscreen=True):
    return {"number": number, "owner_pid": 400, "level": level, "title": title, "onscreen": onscreen, "ordered_in": onscreen,
            "bounds": {"x": 0, "y": 0, "w": w, "h": h}}
windows = [window(*json.loads(a)) for a in sys.argv[2:]] + [window(101, -2147483603, None, 1280, 800)]
json.dump({"count": len(windows), "windows": windows}, open(sys.argv[1], "w"))
PY
    }
    finder_log() {
        echo 'INFO x: Mach connection pid=400 cid=65538 bundle=com.apple.finder flags=0'
        for wid; do
            echo "INFO x: window flushed pid=400 wid=$wid pos=(0,0) size=1x1 seq=1"
            echo "DEBUG x: texture upload pid=400 wid=$wid width=1"
        done
    }
    desktop='APPLE_SKYLIGHT_WINDOW app=finder role=largest visible=yes drawn=yes frames=1 wid=101 size=1280x800 ordered_in=yes onscreen=yes level=-2147483603 title=""'
    no_browser='APPLE_SKYLIGHT_WINDOW app=finder role=browser visible=no drawn=no frames=0 wid=0 size=0x0 ordered_in=no onscreen=no level=none title=""'
    # Neither the alert, the Go to Folder sheet nor a window without a title is a browser window.
    finder_list desktop '[102, 8, "", 260, 284]' '[103, 0, "Go to Folder", 429, 151]' '[104, 0, "", 900, 400]'
    finder_log 101 > "$logs/windowserver.log"
    [[ $(window finder) == "$desktop"$'\n'"$no_browser" ]] || fail "Finder without a browser window: $(window finder)"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "Finder's desktop alone, no browser due: $(result)"
    browser_due=1
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=browser-not-visible,browser-not-drawn' ]] || fail "no browser window: $(result)"
    finder_list finder '[105, 0, "FinderTest", 920, 436]'
    [[ $(window finder) == "$desktop"$'\n''APPLE_SKYLIGHT_WINDOW app=finder role=browser visible=yes drawn=no frames=0 wid=105 size=920x436 ordered_in=yes onscreen=yes level=0 title="FinderTest"' ]] \
        || fail "an undrawn browser window: $(window finder)"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=browser-not-drawn' ]] || fail "an undrawn browser window's result: $(result)"
    finder_log 101 105 > "$logs/windowserver.log"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT ok reasons=none' ]] || fail "a good Finder run: $(result)"
    # The desktop counts as well.
    finder_log 105 > "$logs/windowserver.log"
    [[ $(result) == 'APPLE_SKYLIGHT_RESULT degraded reasons=not-drawn' ]] || fail "an undrawn desktop: $(result)"

    # The report finds an app's output in the log directory itself and in one of its own, and the verdict lines close it.
    finder_log 101 105 > "$logs/windowserver.log"
    echo 'DEBUG x: mach routine=GetSessionPort id=29010 port=Service pid=400 outcome=answered' >> "$logs/windowserver.log"
    echo 'INFO x: unhandled routine=SomethingNew id=29999 port=Connection pid=400' >> "$logs/windowserver.log"
    echo 'relay says hello' > "$logs/mach-relay.log"
    echo 'finder says hello' > "$logs/app.log"
    mkdir "$logs/textedit"
    echo 'textedit says hello' > "$logs/textedit/app.log"
    app_end='Finder exited rc=124' DPREFIX=$tmp/no-such-prefix
    apple_skylight_report > /dev/null 2>&1
    printed=$(apple_skylight_verdict "$logs/windowserver.log")
    report=$(cat "$logs/apple-skylight-report.txt")
    for each in '  GetSessionPort 29010 answered x1' '(first call) unhandled routine=SomethingNew id=29999' '== how the apps ended: Finder exited rc=124' \
        'finder says hello' 'textedit says hello' 'relay says hello' '-- aw-finder.json' "$desktop"; do
        [[ $report == *"$each"* ]] || fail "the report lacks: $each"
    done
    [[ $printed == 'APPLE_SKYLIGHT_EVENTS app=finder '*$'\n''APPLE_SKYLIGHT_BACKING app=finder '*$'\n''APPLE_SKYLIGHT_LAYOUT app=finder pid=400 letters=none expected=none'$'\n''APPLE_SKYLIGHT_LATENCY '*$'\n''APPLE_SKYLIGHT_RESULT degraded reasons=unhandled:SomethingNew' \
        && $report == *"$printed" ]] || fail "the verdict lines: $printed"
)
# Which SkyLight an app loaded: Apple's from the cache passes; Darling's stock one, both, or none do not.
image() { apple_skylight_image_line finder "$tmp/app.log"; }
sky_line() { echo "dyld: loaded: <$1> /System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/$2"; }
other=B6B28367-511E-3573-A48B-ABB3C25BD484
{ sky_line "$apple_skylight_uuid" SkyLight; echo 'dyld: loaded: <2907CD2F-A115-34CF-BB9D-DCFEBAEE78F3> /System/Library/PrivateFrameworks/WatchdogClient.framework/Versions/A/WatchdogClient'; } > "$tmp/app.log"
[[ $(image) == "APPLE_SKYLIGHT_IMAGE app=finder skylight=apple images=SkyLight:$apple_skylight_uuid" ]] || fail "Apple's SkyLight: $(image)"
sky_line "$other" SkyLight > "$tmp/app.log"
[[ $(image || true) == "APPLE_SKYLIGHT_IMAGE app=finder skylight=not-apple images=SkyLight:$other" ]] || fail "another SkyLight: $(image)"
if image > /dev/null; then fail 'another SkyLight passed'; fi
{ sky_line "$apple_skylight_uuid" SkyLight; sky_line "$other" SkyLight; } > "$tmp/app.log"
if image > /dev/null; then fail 'two SkyLights passed'; fi
echo 'dyld: Library not loaded' > "$tmp/app.log"
[[ $(image || true) == 'APPLE_SKYLIGHT_IMAGE app=finder skylight=none images=none' ]] || fail "no SkyLight: $(image)"
if image > /dev/null; then fail 'no SkyLight passed'; fi
use_mode calculator

# Forgetting the apps' windows removes their saved state and nothing else, and nothing at all outside the prefix.
forget() { (DPREFIX=$1; apple_skylight_forget_windows com.apple.calculator com.apple.TextEdit) 2>&1; }
prefix=$tmp/state-prefix
saved="$prefix/Users/$(id -un)/Library/Saved Application State"
mkdir -p "$prefix"
forget "$prefix" || fail 'a prefix with no saved state is an error'
mkdir -p "$saved/com.apple.calculator.savedState" "$saved/com.apple.TextEdit.savedState" "$saved/com.apple.finder.savedState"
touch "$saved/com.apple.calculator.savedState/windows.plist"
forget "$prefix" || fail 'removing the saved state failed'
[[ ! -e $saved/com.apple.calculator.savedState && ! -e $saved/com.apple.TextEdit.savedState ]] || fail 'the saved state is still there'
[[ -d $saved/com.apple.finder.savedState ]] || fail "another app's saved state was removed"
autosaved="$prefix/Users/$(id -un)/Library/Autosave Information"
mkdir "$autosaved"
touch "$autosaved/com.apple.TextEdit.plist" "$autosaved/com.apple.finder.plist"
forget "$prefix" || fail 'removing the list of autosaved documents failed'
[[ ! -e $autosaved/com.apple.TextEdit.plist && -e $autosaved/com.apple.finder.plist ]] || fail "TextEdit's autosaved documents are still listed, or Finder's are not"
rm -r "$autosaved"
mkdir "$tmp/autosave-outside"
touch "$tmp/autosave-outside/com.apple.TextEdit.plist"
ln -s "$tmp/autosave-outside" "$autosaved"
! forget "$prefix" > /dev/null || fail 'an autosave folder that leads out of the prefix was accepted'
[[ -e $tmp/autosave-outside/com.apple.TextEdit.plist ]] || fail 'the list outside the prefix was removed'
rm "$autosaved"
mkdir "$saved/com.apple.TextEdit.savedState"
(DPREFIX=$prefix; apple_skylight_forget_windows com.apple.finder) || fail "removing Finder's saved state failed"
[[ ! -e $saved/com.apple.finder.savedState && -d $saved/com.apple.TextEdit.savedState ]] || fail "Finder's saved state is still there, or TextEdit's is not"
outside=$tmp/outside
mkdir -p "$outside/com.apple.calculator.savedState" "$outside/com.apple.TextEdit.savedState"
rm -r "$saved"
ln -s "$outside" "$saved"
! forget "$prefix" > /dev/null || fail 'a saved state folder that leads out of the prefix was accepted'
[[ -d $outside/com.apple.calculator.savedState && -d $outside/com.apple.TextEdit.savedState ]] || fail 'the saved state outside the prefix was removed'
! forget '' > /dev/null || fail 'an empty DPREFIX was accepted'
! forget "$tmp/no-prefix" > /dev/null || fail 'a prefix that does not exist was accepted'

# Choosing the keyboard layout writes HIToolbox's preferences in the prefix, and nothing at all outside it.
choose() { (DPREFIX=$1; apple_skylight_keyboard_layout "$2") 2>&1; }
chosen() { python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["AppleCurrentKeyboardLayoutInputSourceID"])' "$1/com.apple.HIToolbox.plist"; }
prefix=$tmp/layout-prefix
preferences=$prefix/Users/$(id -un)/Library/Preferences
mkdir "$prefix"
choose "$prefix" de > /dev/null || fail 'a prefix without a preferences folder is an error'
[[ $(chosen "$preferences") == com.apple.keylayout.German ]] || fail "de: $(chosen "$preferences")"
[[ $(choose "$prefix" xx) == *WARNING*"'xx'"* && $(chosen "$preferences") == com.apple.keylayout.US ]] || fail "an unknown layout: $(chosen "$preferences")"
outside=$tmp/layout-outside
mkdir "$outside"
# The preferences folder itself leads out, and then a folder above it, where the rest would have to be made.
for link in "$preferences" "$prefix/Users"; do
    rm -r "$link"
    ln -s "$outside" "$link"
    ! choose "$prefix" de > /dev/null || fail "a preferences folder that leads out of the prefix was accepted (${link##*/})"
    [[ -z $(ls -A "$outside") ]] || fail "something was written outside the prefix (${link##*/})"
done
! choose '' de > /dev/null || fail 'an empty DPREFIX was accepted for the layout'
! choose "$tmp/no-prefix" de > /dev/null || fail 'a prefix that does not exist was accepted for the layout'
[[ ! -e $tmp/no-prefix ]] || fail 'a prefix was made for the layout'

# paired's front-window check, with the real reader and a compositor that hands out the list in $front_list.
stage=$tmp/front-stage
logs=$tmp/front-logs
mkdir -p "$stage" "$logs"
cp "$here/sugarplum-vm-window-state.py" "$here/sugarplum-vm-apple-skylight.py" "$stage/"
windowserver=$stage/windowserver
cat > "$windowserver" <<'STUB'
#!/bin/sh
# Called as: windowserver window-list socket name --timeout N
[ "$1" = window-list ] && cp "$front_list" "$front_logs/$3"
STUB
chmod +x "$windowserver"
export front_list=$tmp/front.json front_logs=$logs SUGARPLUM_HARNESS_WINDOWSERVER_BIN=$windowserver
sleep() { :; }
aqua_snap() { echo "SNAP $2"; }
front_window() { # PID LEVEL
    printf '{"windows":[{"number":104,"owner_pid":%d,"level":%d,"tier":"below_dock","ordered_in":true},{"number":100,"owner_pid":34,"level":0,"tier":"below_dock","ordered_in":true}]}\n' "$1" "$2" > "$front_list"
}
calc_pid=12 text_pid=34 sock=unused failed_checks=0
front_window 12 0
# A window list gets a long label only as a file name; a list that cannot be fetched says so.
apple_skylight_window_list sock menu-perf-218,12-open || fail 'the window list was not saved'
[[ -s $logs/aw-menu-perf-218,12-open.json && ! -e $logs/aw-new.json ]] || fail 'the window list has the wrong name'
if front_list=$tmp/no-such-list apple_skylight_window_list sock gone > "$tmp/front.out" 2> /dev/null; then fail 'a missing window list passed'; fi
[[ $(cat "$tmp/front.out") == 'window list unavailable (gone)' && ! -e $logs/aw-gone.json ]] || fail "a missing window list: $(cat "$tmp/front.out")"
check_front a calculator > "$tmp/front.out"
[[ $(cat "$tmp/front.out") == 'PASS front a expected=calculator pid=12 wid=104' && $failed_checks == 0 ]] || fail "Calculator in front: $(cat "$tmp/front.out")"
check_front b textedit > "$tmp/front.out"
[[ $(cat "$tmp/front.out") == $'FAIL front b expected=textedit pid=12 wid=104\nSNAP front-fail-b' && $failed_checks == 1 ]] || fail "TextEdit behind: $(cat "$tmp/front.out")"
front_window 12 3
check_front c textedit > "$tmp/front.out"
[[ $(cat "$tmp/front.out") == 'PASS front c expected=textedit pid=34 wid=100' && $failed_checks == 1 ]] || fail "a panel above level 0: $(cat "$tmp/front.out")"
# A list that cannot be fetched is a failure, also when an older one with the wanted answer is there.
front_list=$tmp/no-such-list
check_front c textedit > "$tmp/front.out" 2> /dev/null
[[ $(cat "$tmp/front.out") == 'FAIL front c expected=textedit pid=none wid=none'* && $failed_checks == 2 ]] || fail "no list: $(cat "$tmp/front.out")"
# The menu check, on the list its snapshot saved.
base_log | sed 's/pid=200/pid=12/' > "$logs/windowserver.log"
snapshot_windows_and_screen() { menu_list "aw-$1.json" 12 101 "$menu_onscreen"; }
menu_onscreen=true failed_checks=0
check_menu m yes > "$tmp/front.out"
[[ $(cat "$tmp/front.out") == *$'\nPASS menu m expected=yes' && $failed_checks == 0 ]] || fail "an open menu: $(cat "$tmp/front.out")"
check_menu m no > "$tmp/front.out"
[[ $(cat "$tmp/front.out") == *$'\nFAIL menu m expected=no' && $failed_checks == 1 ]] || fail "a menu that stayed open: $(cat "$tmp/front.out")"
snapshot_windows_and_screen() { :; }
for expected in yes no; do
    failed_checks=0
    check_menu unsaved "$expected" > "$tmp/front.out"
    [[ $(cat "$tmp/front.out") == *"FAIL menu unsaved expected=$expected" && $failed_checks == 1 ]] || fail "no menu list, $expected: $(cat "$tmp/front.out")"
done
unset -f sleep aqua_snap snapshot_windows_and_screen
unset front_list front_logs SUGARPLUM_HARNESS_WINDOWSERVER_BIN
# A failed check makes the run fail at its end.
grep -A3 '^if ((failed_checks)); then' "$native" | grep -q 'exit 1' || fail 'the runner does not fail on a failed check'
# The list client refuses a name over 23 bytes, so `aw-<label>.json` leaves 15 for the label.
labels=$(sed -nE 's/^ *(check_front|check_menu) ([a-z-]+) .*/\2/p' "$native")
[[ $(wc -l <<< "$labels") -ge 7 ]] || fail "did not find the runner's list labels: $labels"
while read -r label; do ((${#label} <= 15)) || fail "the list label $label is too long"; done <<< "$labels"
# paired leaves TextEdit once with unsaved text, which TextEdit then saves by itself (#105). It undoes that text when it is back
# there, and what it types later right before it closes the window, which would show a save panel otherwise.
paired_steps=$(sed -n '/^# --- paired/,$p' "$native")
paired_undo=$(grep -oE '^(aqua_input 18 keys |raise_calculator$|check_front pair-text |keys 125 44 -44 -125$|check_front caps-lock |mouse 132,68$)' <<< "$paired_steps" | sed 's/^check_front //; s/^keys 125 44.*/undo/; s/ .*//' | xargs)
[[ $paired_undo == 'aqua_input raise_calculator pair-text undo raise_calculator caps-lock undo mouse' ]] || fail "paired undoes its typing in TextEdit elsewhere: $paired_undo"
# Both apps run with Apple's SkyLight in their image list, in every mode.
[[ $(grep -E '^    start_ready (calculator|textedit) ' "$native" | grep -c ':\$apple_skylight" ') == 2 && $(grep -c 'start_ready [ct]' "$native") == 2 ]] || fail "the native runner starts an app without Apple's SkyLight"
# textedit-windows stops KDE from taking Cmd+T on winit, and cleanup() gives the shortcuts back on every exit path.
grep -B1 '^        block_kde_shortcuts true' "$native" | grep -q 'kde_shortcuts_need_restore=1' || fail 'the runner blocks the KDE shortcuts before it notes that it must restore them'
sed -n '/^cleanup() {/,/^}/p' "$native" | grep -q 'restore_kde_shortcuts' || fail 'the runner does not restore the KDE shortcuts in cleanup()'
# textedit-windows saves a file in the home folder. It claims a path that is free and nothing else, and cleanup() moves that one
# file to the logs.
eval "$(sed -n '/^claim_saved_file() {/,/^}/p; /^saved_file_has() {/,/^}/p; /^remove_saved_file() {/,/^}/p' "$native")"
saved=$tmp/saved\ home
logs=$tmp/saved-logs
mkdir "$saved" "$logs"
saved_file=
echo mine > "$saved/taken.rtf"
ln -s "$saved/nothing" "$saved/link.rtf"
for path in taken link; do
    if claim_saved_file "$saved/$path.rtf"; then fail "claimed the existing $path.rtf"; fi
    [[ -z $saved_file ]] || fail "a refused claim of $path.rtf set the file to remove"
done
remove_saved_file || fail 'nothing to remove is a failure'
[[ -f $saved/taken.rtf && -L $saved/link.rtf ]] || fail "a file that is not the run's was removed"
if saved_file_has ''; then fail 'no claimed file has a text'; fi
claim_saved_file "$saved/new.rtf" || fail 'a free path was refused'
if saved_file_has one 2> /dev/null; then fail 'a missing file has a text'; fi
remove_saved_file || fail 'a file that was never saved is a failure'
printf '%s\n' '{\rtf1 twoone}' > "$saved/new.rtf"
echo other > "$saved/new.rtf.bak"
saved_file_has one || fail 'the text was not found'
saved_file_has one two || fail 'the two texts were not found'
if saved_file_has one three; then fail 'one of two texts is enough'; fi
remove_saved_file || fail 'the saved file was not removed'
[[ ! -e $saved/new.rtf && $(cat "$logs/new.rtf") == '{\rtf1 twoone}' ]] || fail 'the saved file was not moved to the logs'
[[ -f $saved/taken.rtf && -L $saved/link.rtf && -f $saved/new.rtf.bak ]] || fail 'another file was removed'
# It goes also if it cannot be kept, which fails the run.
echo again > "$saved/new.rtf"
if logs=$tmp/no-such-logs remove_saved_file 2> /dev/null; then fail 'a file without evidence passed'; fi
[[ ! -e $saved/new.rtf ]] || fail 'the file stayed because it could not be kept'
# Only after Darling is gone, and before anything in cleanup() that can end it early.
cleanup_steps=$(sed -n '/^cleanup() {/,/^}/p' "$native" | grep -oE 'darling shutdown|^    remove_saved_file \|\| |^    rmdir ' | xargs)
[[ $cleanup_steps == 'darling shutdown remove_saved_file || rmdir' ]] || fail "cleanup() does not remove the saved file in time: $cleanup_steps"
[[ $(grep -c 'claim_saved_file "\$HOME/\$file_name.rtf" || step_fail ' "$native") == 1 ]] || fail 'the runner does not stop when the file it would save exists'

# Its window checks, with the real reader.
for name in wstate save_state only_window no_windows document_appeared alert_appeared save_panel_appeared only_sheet; do
    body=$(sed -n "/^    $name() {/,/^    }/p" "$native")
    [[ -n $body ]] || fail "$name() was not found in the runner"
    eval "$body"
done
wl_file=$tmp/windows.json text_pid=34 doc_wid=1 sheet_wid=2 panel_wid=3 saved_file=$saved/new.rtf
fetch_windows() { [[ -s $wl_file ]]; }
windows_are() { # "WID X Y W H"...
    local each wid x y w h all=
    for each in "$@"; do
        read -r wid x y w h <<< "$each"
        all+="${all:+,}{\"number\":$wid,\"owner_pid\":34,\"level\":0,\"tier\":\"below_dock\",\"ordered_in\":true,\"bounds\":{\"x\":$x,\"y\":$y,\"w\":$w,\"h\":$h}}"
    done
    printf '{"windows":[%s]}\n' "$all" > "$wl_file"
}
document='10 118 54 601 491' sheet='11 228 110 382 300' alert='12 510 148 260 284' open_panel='3 240 107 800 448'
document_is() { document_appeared > /dev/null; }
plain_text='13 289 168 260 262' version_notice='13 289 118 260 346'
alert_is() { doc_wid=10; alert_appeared "${1:-260x262}" > /dev/null; }
panel_is() { doc_wid=10; save_panel_appeared > /dev/null && only_sheet > /dev/null; }
windows_are
no_windows || fail 'an empty list has windows'
if document_is; then fail 'an empty list has a document'; fi
[[ $(save_state) == "windows (wid x y w h): none; "*"$saved/new.rtf does not exist" ]] || fail "the state without windows: $(save_state)"
windows_are "$document"
if no_windows; then fail 'a document is no window'; fi
document_is || fail 'the document was not found'
[[ $doc_wid == 10 ]] || fail "the document is not window $doc_wid"
only_window 10 || fail 'the document is not alone'
if only_window 1; then fail 'window 10 is window 1'; fi
if panel_is; then fail 'a document without a save panel has one'; fi
if alert_is; then fail 'a document without an alert has one'; fi
windows_are "$plain_text" "$document"
alert_is || fail 'the plain text alert was not found'
if alert_is 260x346; then fail 'the plain text alert passed for the version notice'; fi
# Of another size, not on the document, or not alone.
for each in "$sheet" "$version_notice" '13 510 168 260 262'; do
    windows_are "$each" "$document"
    if alert_is; then fail "this passed for the plain text alert: $each"; fi
done
windows_are "$alert" "$plain_text" "$document"
if alert_is; then fail 'a second window beside the plain text alert passed'; fi
windows_are "$version_notice" "$document"
alert_is 260x346 || fail 'the version notice was not found'
[[ $alert_x,$alert_y == 289,118 ]] || fail "the version notice is not at $alert_x,$alert_y"
windows_are "$sheet" "$document"
panel_is || fail 'the save panel was not found'
[[ $sheet_wid == 11 ]] || fail "the save panel is not window $sheet_wid"
if only_window 10 || only_window 11; then fail 'a document with a save panel is alone'; fi
if document_is; then fail 'a document with a save panel passed for a new one'; fi
echo four > "$saved/new.rtf"
stat() { echo 5; } # macOS has another stat
[[ $(save_state) == "windows (wid x y w h): $sheet, $document; "*"$saved/new.rtf exists (5 bytes)" ]] || fail "the state with a save panel: $(save_state)"
unset -f stat
windows_are "$alert" "$sheet" "$document"
if panel_is; then fail 'an alert over the save panel passed'; fi
windows_are "$alert" "$document"
if panel_is; then fail 'an alert passed for the save panel'; fi
if only_window 10 || document_is; then fail 'an alert over the document passed'; fi
windows_are "$document" "$alert"
if only_window 10 || document_is; then fail 'an alert behind the document passed'; fi
for each in "$alert" "$sheet" "$open_panel"; do
    windows_are "$each"
    if document_is; then fail "this passed for a document: $each"; fi
done
# A list that is missing or is none says nothing.
for text in '' '{}'; do
    printf '%s' "$text" > "$wl_file"
    for check in no_windows 'only_window 10' document_is alert_is panel_is; do
        if $check 2> /dev/null; then fail "$check passed without a window list"; fi
    done
    [[ $(save_state 2> /dev/null) == 'windows (wid x y w h): no window list; '* ]] || fail "the state without a list: $(save_state)"
done
unset -f fetch_windows

# Which processes run a program: by the files that they can run, and not by a name or by what is only read.
processes_proc=$tmp/proc
libexec=usr/local/libexec/sugarplum-render-server
process() { # PID PERMISSIONS FILE
    mkdir -p "$processes_proc/$1"
    printf '7f00-7f01 rw-p 00000000 00:00 0 \n100000000-100128000 %s 00000000 00:39 2666344                          %s\n' "$2" "$3" > "$processes_proc/$1/maps"
}
process 9 r-xp "/p one/$libexec"
process 10 r--p "/p one/$libexec"
process 11 r-xp "/p one-2/$libexec"
process 12 r-xp "/p one/$libexec (deleted)"
process 100 r-xp "/p one/$libexec"
mkdir "$processes_proc/13" "$processes_proc/self"
[[ $(processes_running "/p one/$libexec" | xargs) == '9 100' ]] || fail "who runs the render server: $(processes_running "/p one/$libexec" | xargs)"
[[ $(processes_running "*/$libexec" | xargs) == '9 11 100' && $(processes_running "*/$libexec" "$(id -un)" | xargs) == '9 11 100' ]] || fail "who runs any render server: $(processes_running "*/$libexec" | xargs)"
[[ -z $(processes_running "*/$libexec" root) ]] || fail "another user's processes count"
[[ -z $(processes_running "/p/$libexec") ]] || fail 'a program that nobody runs'

# The end of calculator. The impostors are the real ones, which ask a made-up server.
# shellcheck source=harness/tests/sugarplum-vm-render-stop.sh
source "$here/sugarplum-vm-render-stop.sh"
# A server that gives a connection this answer, in hexadecimal. It prints what it is sent.
serve() { # SOCKET ANSWER
    python3 -I - "$@" <<'PY'
import os, socket, sys
path, answer = sys.argv[1:]
os.chdir(os.path.dirname(path))
server = socket.socket(socket.AF_UNIX)
server.bind(os.path.basename(path))
server.listen(8)
client = server.accept()[0]
print(client.recv(64).hex(), flush=True)
client.sendall(bytes.fromhex(answer))
client.close()
PY
}
# A socket's path is limited to about 100 bytes, and TMPDIR can be long.
short=$(mktemp -d /tmp/sugarplum-render-test.XXXXXX)
trap 'rm -rf "$tmp" "$short"' EXIT
ask_as() { # perl|python MESSAGE ANSWER: what the impostor prints
    local kind=$1 server i run
    rm -f "$short/s"
    serve "$short/s" "$3" > "$short/sent" &
    server=$!
    for ((i = 0; i < 100; i++)); do [[ -S $short/s ]] && break; sleep .05; done
    case $kind in perl) run=(perl "$short/impostor.pl") ;; *) run=(python3 -I "$short/impostor.py") ;; esac
    "${run[@]}" "$short/s" "$2"
    wait "$server"
    [[ $(< "$short/sent") == "$2" ]] || echo "sent $(< "$short/sent")"
}
# The answer to the render server. What a window shows can follow in the same read.
render_attached=0100000000
render_impostor_write "$short"
for kind in perl python; do
    for each in "$render_refused" "$render_attached" "${render_attached}0400000009"; do
        for message in "$render_hello" "$relay_hello$relay_request"; do
            [[ $(ask_as "$kind" "$message" "$each") == "$each" ]] || fail "the $kind impostor that sends $message and gets $each: $(ask_as "$kind" "$message" "$each")"
        done
    done
    # A server that closes the connection without a word.
    [[ $(ask_as "$kind" "$render_hello" '') == none ]] || fail "the $kind impostor without an answer: $(ask_as "$kind" "$render_hello" '')"
done
# Its bytes are those of our messages, which a test there encodes. rustfmt breaks the long ones over several lines.
pinned=$(tr -d ' \n' < "$here/../../rust/crates/ipc/tests/wire.rs" | sed 's/,\([])]\)/\1/g')
for each in render_hello render_attached render_refused relay_hello relay_request relay_refused; do
    bytes=$(python3 -I -c 'import sys; print(*bytes.fromhex(sys.argv[1]), sep=",")' "${!each}")
    [[ $pinned == *"assert_eq!($each,[$bytes]);"* ]] || fail "the test of the messages has other bytes than the impostor: $each"
done
# The verdict on it: the server has to have refused it for who it is, and not only because it has a render server.
refusal="WARN x::roles: render server refused cid=65550 peer=Some(40) reason=it is not this session's render server"
relay_refusal="WARN x::roles: Mach relay refused cid=65551 peer=Some(41) reason=it is not this session's Mach relay"
role=render
verdict_on() { # ANSWERS LOG_LINE...: the verdict on an impostor of $role
    printf '%s\r\n' $1 > "$tmp/impostor.log"
    shift
    printf '%s\n' "$@" > "$tmp/since.log"
    render_impostor_verdict "$role" "$tmp/impostor.log" "$tmp/since.log"
}
[[ $(verdict_on "$render_refused" "$refusal") == refused ]] || fail 'an impostor that was refused'
[[ $(verdict_on "$render_refused" "${refusal/it is not*/a render server is attached already}") == unknown ]] || fail 'an impostor that was refused for another reason'
[[ $(verdict_on "$render_refused" 'INFO x: something else') == unknown ]] || fail 'an impostor of which the log says nothing'
[[ $(verdict_on none "$refusal") == unknown && $(verdict_on '' "$refusal") == unknown ]] || fail 'an impostor without an answer'
for each in "$render_attached" "${render_attached}0400000009"; do
    [[ $(verdict_on "$each" "$refusal") == accepted ]] || fail "an impostor that was taken: $each"
done
# The relay is never told that it was taken, so any other answer says that.
role=relay
[[ $(verdict_on "$relay_refused" "$relay_refusal") == refused ]] || fail 'a relay impostor that was refused'
[[ $(verdict_on "$relay_refused" "$refusal") == unknown ]] || fail 'a relay impostor of which the log says nothing'
[[ $(verdict_on none "$relay_refusal") == unknown ]] || fail 'a relay impostor without an answer'
for each in 2500000001012400 0300000009 "1100000010$relay_refused"; do
    [[ $(verdict_on "$each" "$relay_refusal") == accepted ]] || fail "a relay impostor that was taken: $each"
done
# All of it, with a render server that is a `sleep`, and a compositor that exits once that is killed.
stop_run() { # NAME=VALUE...: what it prints, the status, and whether $ws_pid is empty then. The names say what goes wrong
    (
        IMPOSTOR=refused RELAY_IMPOSTOR=refused EXIT=4 SERVERS=1 WHY=yes REASON=yes GONE=no
        for each; do declare "$each"; done
        # Only the compositor that never ends has to use the time up. The others may be slow on a busy machine.
        logs=$tmp/stop-run sock=/s render_program=/p/$libexec render_stop_limit=30
        if [[ $EXIT == never ]]; then render_stop_limit=1; fi
        rm -rf "$logs"
        mkdir -p "$logs"
        echo 'INFO x::presenter: render server attached cid=65560 peer=Some(44)' > "$logs/windowserver.log"
        command sleep 60 &
        victim=$!
        (
            if [[ $GONE == yes ]]; then exit 7; fi
            while [[ ! -e $logs/killed ]]; do command sleep .05; done
            [[ $WHY != yes ]] || echo 'ERROR x: the render server stopped: ending the session' >> "$logs/windowserver.log"
            [[ $REASON != yes ]] || echo 'INFO x: exiting reason=render server gone' >> "$logs/windowserver.log"
            if [[ $EXIT == never ]]; then exec sleep 60; fi
            exit "$EXIT"
        ) &
        ws_pid=$! compositor=$!
        if [[ $GONE == yes ]]; then
            while [[ $(ps -o stat= -p "$ws_pid") == [!Z]* ]]; do command sleep .05; done
        fi
        kill() { builtin kill "$@"; if [[ $1 == -KILL ]]; then touch "$logs/killed"; fi; }
        processes_running() { [[ $1 == "$render_program" ]] || return 1; if ((SERVERS)); then seq "$victim" "$((victim + SERVERS - 1))"; fi; }
        render_impostor_ask() {
            # The real one is still there when it asks.
            [[ ! -e $logs/killed ]] || echo 'the impostor came too late'
            impostor_from='test'
            case "$2 $3" in
                "render-impostor $render_hello") set -- "$1/$2.log" "$IMPOSTOR" "$render_refused" "$render_attached" "$refusal" ;;
                "relay-impostor $relay_hello$relay_request") set -- "$1/$2.log" "$RELAY_IMPOSTOR" "$relay_refused" 0300000009 "$relay_refusal" ;;
                *) echo "an impostor that sends something else: $2 $3" ;;
            esac
            case $2 in
                none) return 1 ;;
                refused) echo "$3" > "$1"; echo "$5" >> "$logs/windowserver.log" ;;
                accepted) echo "$4" > "$1" ;;
            esac
        }
        status=0
        render_server_stop_check || status=$?
        echo "status=$status ws_pid=${ws_pid:+set}"
        builtin kill "$victim" "$compositor" 2>/dev/null || true
    ) 2>/dev/null
}
stopped_line() { stop_run "$@" | tail -n 2 | xargs; }
[[ $(stopped_line) == 'RENDER_SERVER_STOP impostor=refused relay_impostor=refused session=ended status=4 status=0 ws_pid=' ]] || fail "a session that ends: $(stop_run)"
[[ $(stop_run) != *'came too late'* ]] || fail 'the render server is killed before the impostor asks'
[[ $(stopped_line EXIT=never) == 'RENDER_SERVER_STOP impostor=refused relay_impostor=refused session=alive status=none status=1 ws_pid=set' ]] || fail "a session that goes on: $(stop_run EXIT=never)"
for each in 0 1 137; do
    [[ $(stopped_line EXIT=$each) == "RENDER_SERVER_STOP impostor=refused relay_impostor=refused session=ended status=$each status=1 ws_pid=" ]] || fail "a compositor that ends with $each: $(stop_run EXIT=$each)"
done
[[ $(stopped_line IMPOSTOR=accepted) == 'RENDER_SERVER_STOP impostor=accepted relay_impostor=refused session=ended status=4 status=1 ws_pid=' ]] || fail "an impostor that is taken: $(stop_run IMPOSTOR=accepted)"
[[ $(stopped_line IMPOSTOR=none) == 'RENDER_SERVER_STOP impostor=unknown relay_impostor=refused session=ended status=4 status=1 ws_pid=' ]] || fail "no impostor: $(stop_run IMPOSTOR=none)"
[[ $(stopped_line RELAY_IMPOSTOR=accepted) == 'RENDER_SERVER_STOP impostor=refused relay_impostor=accepted session=ended status=4 status=1 ws_pid=' ]] || fail "a relay impostor that is taken: $(stop_run RELAY_IMPOSTOR=accepted)"
[[ $(stopped_line RELAY_IMPOSTOR=none) == 'RENDER_SERVER_STOP impostor=refused relay_impostor=unknown session=ended status=4 status=1 ws_pid=' ]] || fail "no relay impostor: $(stop_run RELAY_IMPOSTOR=none)"
for each in WHY=no:'the render server stopped: ending the session' REASON=no:'exiting reason=render server gone'; do
    [[ $(stop_run "${each%%:*}") == *"log does not say: ${each#*:}"*$'\nstatus=1 '* ]] || fail "a log with ${each%%:*}: $(stop_run "${each%%:*}")"
done
for each in 0 2; do
    [[ $(stopped_line SERVERS=$each) == 'RENDER_SERVER_STOP impostor=refused relay_impostor=refused session=alive status=none status=1 ws_pid=set' ]] || fail "$each render servers: $(stop_run SERVERS=$each)"
done
# One that was gone before is left for the cleanup, which says why.
[[ $(stopped_line GONE=yes) == 'RENDER_SERVER_STOP impostor=refused relay_impostor=refused session=ended status=none status=1 ws_pid=set' ]] || fail "a compositor that was gone before: $(stop_run GONE=yes)"
grep -A 1 'source "$stage/sugarplum-vm-render-stop.sh"' "$native" | grep -qx '    render_server_stop_check' || fail 'calculator does not end with the check of the render server'

# Two sessions at once: whose render server is whose, and what a killed Calculator leaves.
two_sessions() { # CHECK ARGUMENT...: run it for the users ann and bob, with NAME=VALUE in $two_with
    (
        logs=$tmp/two-logs session_user=bob SUGARPLUM_HARNESS_SESSION_BESIDE_OF=ann
        rm -rf "$logs" "$tmp/two"
        mkdir -p "$logs"
        log() { echo "$*"; }
        wait_for() { shift 2; "$@"; }
        source "$here/sugarplum-vm-two-sessions.sh"
        declare -A servers=([ann]=20 [bob]=30) renderers=([ann]=21 [bob]=31) attached=([ann]=6 [bob]=7)
        killed=no left='' extra='' lost=''
        for each in "${two_with[@]}"; do eval "$each"; done
        session_dir_of() { echo "$tmp/two/$1/session"; }
        prefix_of() { echo "$tmp/two/$1/prefix"; }
        server_of() { echo "${servers[$1]}"; }
        for user in ann bob; do
            mkdir -p "$tmp/two/$user"/{session/logs,prefix}
            ln -s "$tmp/two/$user/session/logs" "$tmp/two/$user/session/current"
            {
                base_log
                echo "INFO x: render server attached cid=65539 peer=Some(${attached[$user]})"
                # Calculator's window 100 has buffers, and so has Dock's 5. The others have none any more.
                echo 'INFO x: Mach connection pid=300 cid=65540 bundle=com.apple.dock flags=0'
                echo 'DEBUG x: window buffers made pid=200 wid=100 pair=BufferPair { ids: [BufferId(1), BufferId(2)] }'
                for each in '300 wid=5' '300 wid=6' '300 wid=7' '300 wid=5'; do echo "DEBUG x: window buffers made pid=$each pair=BufferPair"; done
                echo 'DEBUG x: window buffers dropped pid=300 wid=6 pair=BufferPair'
                echo 'INFO x: window released pid=300 wid=7'
            } > "$tmp/two/$user/session/logs/windowserver.log"
            echo 'DEBUG x: frame presented wid=100 width=464' > "$tmp/two/$user/session/logs/render-server.log"
            list "$logs/aw-two-sessions-$user.json" 200 100 true 232 321
        done
        sudo() {
            shift
            case "$*" in
                'cat /proc/21/status') printf 'NSpid:\t21\t6\n' ;;
                'cat /proc/31/status') printf 'NSpid:\t31\t7\n' ;;
                'cat /proc/32/status') printf 'NSpid:\t32\t200\n' ;;
                'kill -KILL 32')
                    killed=yes
                    [[ -n $lost ]] || echo 'INFO x: window released at disconnect cid=65538 pid=200 windows=1' >> "$tmp/two/bob/session/logs/windowserver.log" ;;
                *) "$@" ;;
            esac
        }
        processes_running() {
            case $1 in
                */Calculator) echo 32 ;;
                "$(realpath "$tmp/two/$2/prefix")/$libexec" | "*/$libexec") printf '%s\n' ${renderers[$2]} ;;
            esac
        }
        # Only the compositor and the render server have any. Bob's Dock keeps its buffers 4 and 5.
        scan_buffers() {
            printf '%s\n' 'ann 20 1' 'ann 21 1' 'bob 30 4' 'bob 31 4' 'bob 30 5' 'bob 31 5' > "$logs/buffers.txt"
            if [[ $killed == no ]]; then printf '%s\n' 'bob 30 2' 'bob 30 3' 'bob 31 2' 'bob 31 3' >> "$logs/buffers.txt"; fi
            if [[ $killed == yes && -n $left ]]; then printf '%s\n' $left | sed 's/^/bob /; s/:/ /' >> "$logs/buffers.txt"; fi
            if [[ -n $extra ]]; then echo "bob ${extra/:/ }" >> "$logs/buffers.txt"; fi
        }
        "$@" 2>&1 || echo refused
    )
}
two_with=()
[[ $(two_sessions check_render_server bob) == 'TWO_SESSIONS render_server user=bob pid=31 frames=1' ]] || fail "bob's render server: $(two_sessions check_render_server bob)"
[[ $(two_sessions check_killed bob ann) == 'TWO_SESSIONS killed user=bob app=32: its 2 buffers are gone from the compositor and the render server, and ann has all of its own' ]] || fail "bob's killed Calculator: $(two_sessions check_killed bob ann)"
for each in "attached[bob]=6:took another render server" "renderers[bob]='31 34':the render servers of bob" "renderers[bob]=:the render servers of bob: none"; do
    two_with=("${each%%:*}")
    [[ $(two_sessions check_render_server bob) == *"${each#*:}"*refused ]] || fail "a session with ${each%%:*} passed: $(two_sessions check_render_server bob)"
done
# A buffer that stays, in the compositor alone or in both.
for each in 30:3 '30:3 31:3'; do
    two_with=("left='$each'")
    [[ $(two_sessions check_killed bob ann) == *'keeps buffers of a killed app'*refused ]] || fail "a buffer that stays ($each) passed: $(two_sessions check_killed bob ann)"
done
two_with=(lost=yes)
[[ $(two_sessions check_killed bob ann) == *'keeps buffers of a killed app'*refused ]] || fail 'a compositor that does not notice the end of an app passed'
two_with=(extra=30:9)
[[ $(two_sessions check_killed bob ann) == *'are not those of the windows'*refused ]] || fail 'a buffer of no window passed'
two_with=()
[[ $(two_sessions check_buffers bob) == 'TWO_SESSIONS buffers user=bob compositor=30 render_server=31 count=4' ]] || fail "bob's buffers: $(two_sessions check_buffers bob)"
two_with=(extra=33:4)
[[ $(two_sessions check_buffers bob) == *'not the render server alone: 31 33'*refused ]] || fail "an app that has a buffer passed: $(two_sessions check_buffers bob)"
# The connection of a process that has another one takes no window from it.
printf '%s\n' 'I x: Mach connection pid=7 cid=1' 'I x: Mach connection pid=7 cid=2' 'D x: window buffers made pid=7 wid=70 pair=x' 'I x: window released at disconnect cid=1 pid=7 windows=0' > "$tmp/two-connections.log"
[[ $(source "$here/sugarplum-vm-two-sessions.sh"; windows_with_buffers "$tmp/two-connections.log") == '7 70' ]] || fail 'a closed connection took the windows of another one'

# --- 4. the memory entry runner with a fake darling -----------------------------------------------------------------
home=$tmp/home
fake_stage=$home/sugarplum-work/stage
bin=$tmp/bin
mkdir -p "$fake_stage" "$home/sugarplum-work/logs" "$bin"
cp "$here"/sugarplum-vm-{thermal,binaries}.sh "$fake_stage/"
# What an installed Sugarplum gives a runner is tested in test-vm-install.sh.
printf 'SUGARPLUM_RUNTIME_DARLING_ROOT=/image\nharness_prefix() { export DPREFIX=$work/prefix-$1; }\n' > "$fake_stage/sugarplum-vm-runtime.sh"
# A probe that behaves like memory-entry-probe on the host file: patterns A and B (B only if FAKE_PROBE_MISSING_B is unset).
cat > "$fake_stage/memory-entry-probe" <<'PROBE'
#!/usr/bin/env bash
file= ; while [[ $# -gt 0 ]]; do case $1 in --file) file=$2; shift 2 ;; *) shift ;; esac; done
printf 'AAAA' > "$file"
if [[ -z ${FAKE_PROBE_MISSING_B:-} ]]; then printf 'BBBB' | dd of="$file" bs=1 seek=16 conv=notrunc 2>/dev/null; fi
echo "INFO file path=$file A@0=AAAA B@16=BBBB C@32=CCCC"
echo 'INFO file-late-write holding'
command sleep 0.5
echo 'CASE anon PASS'
echo 'RESULT PASS'
PROBE
cat > "$fake_stage/xpc-shmem-probe" <<'PROBE'
#!/usr/bin/env bash
# launchd would start the server from this job.
[[ -f $DPREFIX/System/Library/LaunchDaemons/$2.plist ]] || { echo "no job for $2"; exit 3; }
echo 'CASE shared PASS'
if [[ -z ${FAKE_XPC_PROBE_SILENT:-} ]]; then echo "RESULT pass=1 fail=${FAKE_XPC_PROBE_STATUS:-0}"; fi
exit "${FAKE_XPC_PROBE_STATUS:-0}"
PROBE
chmod +x "$fake_stage"/{memory-entry,xpc-shmem}-probe
# darling: `shell` boots (or not) and runs a probe path given under /Volumes/SystemRoot; the shims keep the runner off the
# host's GNU tools.
cat > "$bin/darling" <<'DARLING'
#!/usr/bin/env bash
case $1 in
    shutdown) exit 0 ;;
    shell)
        shift
        if [[ $1 == uname ]]; then [[ -z ${FAKE_DARLING_BOOT_FAILS:-} ]]; exit; fi
        args=(); for a in "$@"; do args+=("${a#/Volumes/SystemRoot}"); done
        exec "${args[@]}" ;;
esac
DARLING
printf '#!/bin/sh\nwhile [ "$1" = -k ]; do shift 2; done\nshift\nexec "$@"\n' > "$bin/timeout"
printf '#!/bin/sh\necho "2026-01-01 00:00:00.000000000 +0000"\n' > "$bin/stat"
chmod +x "$bin/darling" "$bin/timeout" "$bin/stat"
run_memory_entry() { # the output is in $tmp/memory.out, the status in $memory_status
    memory_status=0
    HOME=$home PATH="$bin:$PATH" bash "$here/sugarplum-vm-memory-entry.sh" > "$tmp/memory.out" 2>&1 || memory_status=$?
    [[ -z $(find "$home/sugarplum-work" -name '*.plist') ]] || fail 'the job of the XPC probe stayed in the prefix'
}
grep -q '^set -Eeuo pipefail$' "$here/sugarplum-vm-memory-entry.sh" || fail 'sugarplum-vm-memory-entry.sh is not set -Eeuo pipefail'
run_memory_entry
out=$(cat "$tmp/memory.out")
[[ $memory_status == 0 && $out == *'SUMMARY PASS'* ]] || fail "the fake probe run did not pass ($memory_status): $out"
[[ $out == *'THERMAL start'*'host_thermal=unknown'* && $out == *'THERMAL end'* ]] || fail 'the memory entry run did not record the thermal state'
[[ $out == *'host_thermal=unknown logs='* ]] || fail 'the SUMMARY line has no host_thermal'
ls "$home"/sugarplum-work/logs/memory-entry-*/harness.log > /dev/null || fail 'no harness.log'
FAKE_XPC_PROBE_STATUS=1 run_memory_entry
out=$(cat "$tmp/memory.out")
[[ $memory_status != 0 && $out == *'SUMMARY FAIL'*'xpc-rc=1'* ]] || fail "a failed XPC probe passed ($memory_status): $out"
FAKE_XPC_PROBE_SILENT=1 run_memory_entry
out=$(cat "$tmp/memory.out")
[[ $memory_status != 0 && $out == *'SUMMARY FAIL'*'xpc: RESULT missing'* ]] || fail "an XPC probe without a result passed ($memory_status): $out"
FAKE_PROBE_MISSING_B=1 run_memory_entry
out=$(cat "$tmp/memory.out")
[[ $memory_status != 0 ]] || fail 'a host file without pattern B passed'
[[ $out == *'HOST file-has-B FAIL'* && $out == *'SUMMARY FAIL'* ]] || fail "missing B was not reported: $out"
FAKE_DARLING_BOOT_FAILS=1 run_memory_entry
out=$(cat "$tmp/memory.out")
[[ $memory_status != 0 && $out == *'SUMMARY FAIL darling did not boot'* ]] || fail "a Darling that does not boot was not a failure ($memory_status): $out"
rm -f /tmp/sugarplum/memory-entry-*.bin 2> /dev/null || true

echo 'relay harness: ok'
