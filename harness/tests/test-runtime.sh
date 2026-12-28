#!/usr/bin/env bash
# Offline tests (no VM, no Darling) of runtime/, the scripts that the desktop session and the harness have in common:
#  1. nothing in there names the harness, its places on the VM or a user;
#  2. paths.sh has the installed places by default, and leaves what the caller set;
#  3. daemons.sh on a made-up prefix, for a user named carol: the jobs, wrappers and libraries it installs, whose they are, the
#     LaunchServices database, and the prefixes and files it must refuse;
#  4. sugarplum-vm-runtime.sh, which gives the harness its own places.
# The launcher and the desktop's script are in test-sddm-session.sh, prefix.sh in test-prefix.sh and icons.sh in test-icons.sh.
# Needs Bash 5.
# shellcheck disable=SC2016,SC2154 # literal text for the shells below, and variables of the sourced scripts
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
runtime=$(cd "$here/../../runtime" && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
unset "${!SUGARPLUM_@}" "${!XDG_@}"

# --- 1. names -------------------------------------------------------------------------------------------------------
# A README may say who uses the scripts. /Users/ is followed by $ in a script, or by the user that a comment stands for.
foreign_names() { # DIRECTORY
    grep -rniE --exclude='*.md' 'sugarplum-work|\$\{?stage\b|harness|\balp\b|/(Users|home)/[a-z0-9]' "$1" || true
}
[[ -z $(foreign_names "$runtime") ]] || fail "runtime/ names the harness or a user: $(foreign_names "$runtime")"
mkdir "$tmp/names"
for line in 'cd ~/sugarplum-work' 'source "$stage/a.sh"' 'source "${stage:-x}/a.sh"' 'echo $SUGARPLUM_HARNESS_MODE' 'job["UserName"] = "alp"' \
    'ls $prefix/Users/alp' 'ls /Users/Bob' 'ls /home/bob'; do
    echo "$line" > "$tmp/names/a.sh"
    [[ -n $(foreign_names "$tmp/names") ]] || fail "the check of names does not see: $line"
done
for line in 'ls "$prefix/Users/$(id -un)"' '# /Users/<user>/FinderTest' 'mkdir -p "$staged"' 'echo alphabet'; do
    echo "$line" > "$tmp/names/a.sh"
    [[ -z $(foreign_names "$tmp/names") ]] || fail "the check of names refuses: $line"
done

# --- 2. places ------------------------------------------------------------------------------------------------------
places() { # NAME=VALUE...: the variables of paths.sh, as a script that it starts sees them
    env -i PATH="$PATH" HOME=/home/carol "$@" bash -c 'set -eu; source "$1"; env' _ "$runtime/paths.sh" | grep '^SUGARPLUM_' | LC_ALL=C sort
}
[[ $(places) == 'SUGARPLUM_RUNTIME_APPLE=/opt/sugarplum/apple/20G1443
SUGARPLUM_RUNTIME_DARLING_ROOT=/usr/local/libexec/darling
SUGARPLUM_RUNTIME_KEY=/etc/sugarplum/dsmos-key
SUGARPLUM_RUNTIME_PAYLOAD=/opt/sugarplum/payload
SUGARPLUM_RUNTIME_PREFIX=/home/carol/.local/share/sugarplum/prefix
SUGARPLUM_RUNTIME_STATE=/home/carol/.local/state/sugarplum' ]] || fail "the default places: $(places)"
got=$(places XDG_DATA_HOME=/data XDG_STATE_HOME=/state SUGARPLUM_RUNTIME_APPLE=/a)
for want in SUGARPLUM_RUNTIME_PREFIX=/data/sugarplum/prefix SUGARPLUM_RUNTIME_STATE=/state/sugarplum SUGARPLUM_RUNTIME_APPLE=/a; do
    grep -qxF "$want" <<< "$got" || fail "the places lack $want: $got"
done
[[ $(places SUGARPLUM_RUNTIME_STATE=/mine XDG_STATE_HOME=/state) == *SUGARPLUM_RUNTIME_STATE=/mine* ]] || fail 'paths.sh replaces what the caller set'

# --- 3. the daemons -------------------------------------------------------------------------------------------------
payload=$tmp/payload apple=$tmp/apple darling=$tmp/darling
jobs=System/Library/LaunchDaemons
mkdir -p "$tmp/bin" "$payload"/{images,shims} "$apple"/{daemons,apps/TextEdit.app/Contents/MacOS} "$tmp/elsewhere/Calculator.app/Contents/MacOS" "$darling/$jobs"
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
chmod +x "$tmp/bin/id"
printf '/A/One\n/B/Two\n' > "$payload/images/calculator-boundary-selection.txt"
for f in RunningBoard sugarplum-runningboardd libapple-{lsd,db,dock-prefs,filecoordination,icons}-shim.dylib libapple-icons-cache.dylib; do echo "our $f" > "$payload/shims/$f"; done
for f in launchservicesd lsd filecoordinationd iconservicesagent iconservicesd system.sb com.apple.iconservices{agent,d}.sb; do echo "Apple's $f" > "$apple/daemons/$f"; done
# The apps can be links, as in the harness.
echo calculator > "$tmp/elsewhere/Calculator.app/Contents/MacOS/Calculator"
echo textedit > "$apple/apps/TextEdit.app/Contents/MacOS/TextEdit"
ln -s ../../elsewhere/Calculator.app "$apple/apps/Calculator.app"
python3 -I - "$darling/$jobs" "$apple/daemons" <<'PY'
import plistlib, sys
from pathlib import Path
darling, apple = map(Path, sys.argv[1:])
def job(folder, label, **more):
    (folder / (label + ".plist")).write_bytes(plistlib.dumps({"Label": label, **more}))
job(darling, "com.apple.coreservices.launchservicesd", ProgramArguments=["/x"], MachServices={"ls": True})
job(darling, "com.apple.runningboard", Program="/usr/libexec/runningboardd", MachServices={"rb": True})
job(apple, "com.apple.lsd", ProgramArguments=["/usr/libexec/lsd", "runAsRoot"])
job(apple, "com.apple.FileCoordination", Program="/usr/sbin/filecoordinationd", EnablePressuredExit=True,
    MachServices={"com.apple.FileCoordination": True, "com.apple.ProgressReporting": True})
core = "/System/Library/CoreServices/"
job(apple, "com.apple.iconservices.iconservicesd", ProgramArguments=[core + "iconservicesd"], UserName="_iconservices")
job(apple, "com.apple.iconservices.iconservicesagent", ProgramArguments=[core + "iconservicesagent"])
PY
daemons() { # COMMANDS...: runs them with daemons.sh sourced, as a script does; $prefix is there
    env PATH="$tmp/bin:$PATH" SUGARPLUM_RUNTIME_PAYLOAD="$payload" SUGARPLUM_RUNTIME_APPLE="$apple" \
        SUGARPLUM_RUNTIME_DARLING_ROOT="$darling" prefix="$prefix" bash -c 'set -Eeuo pipefail; source "$0/daemons.sh"; eval "$1"' "$runtime" "$1"
}
new_prefix() { # NAME
    prefix=$tmp/$1
    mkdir -p "$prefix/System/Library/CoreServices/CoreTypes.bundle/Contents" "$prefix/private/var/log"
    echo types > "$prefix/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist"
    ln -s private/var "$prefix/var"
}
job_value() { # LABEL KEY: a value of an installed job, or none
    python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get(sys.argv[2], "none"))' "$prefix/$jobs/$1.plist" "$2"
}
libexec=usr/local/libexec
new_prefix desktop
echo old > "$prefix/var/log/apple-filecoordination.stderr"
daemons 'daemons_install "$prefix" 1; daemons_install_desktop "$prefix"' > "$tmp/out" 2>&1 || fail "the desktop's daemons are not installed: $(cat "$tmp/out")"
# Whose the jobs are: the user's who made the prefix, which has no other. Darling's system bootstrap runs the rest as root.
for label in com.apple.runningboard com.apple.iconservices.iconservicesagent; do
    [[ $(job_value "$label" UserName) == carol ]] || fail "$label runs as $(job_value "$label" UserName)"
done
for label in com.apple.iconservices.iconservicesd com.apple.coreservices.launchservicesd com.apple.lsd com.apple.FileCoordination; do
    [[ $(job_value "$label" UserName) == none ]] || fail "$label runs as $(job_value "$label" UserName)"
done
[[ $(job_value com.apple.runningboard ProgramArguments) == "['/$libexec/sugarplum-runningboardd']" && $(job_value com.apple.runningboard Program) == none ]] || fail 'the job of RunningBoard does not start ours'
[[ $(cat "$prefix/$libexec/apple-launchservicesd.sh") == "export DYLD_SHARED_REGION=private
export DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$apple/dyld
export DARLING_DYLD_CACHE_PROBE_IMAGE=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit:/System/Library/PrivateFrameworks/RemoteViewServices.framework/Versions/A/RemoteViewServices:/A/One:/B/Two
export OBJC_DISABLE_PREOPTIMIZATION=YES
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/$libexec/libapple-lsd-shim.dylib
exec /System/Library/CoreServices/launchservicesd" ]] || fail "launchservicesd's wrapper: $(cat "$prefix/$libexec/apple-launchservicesd.sh")"
# filecoordinationd's wrapper has the same environment, but not launchservicesd's library, and the log of an earlier run is gone.
[[ $(tail -2 "$prefix/$libexec/apple-filecoordination.sh") == "export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/$libexec/libapple-filecoordination-shim.dylib
exec /usr/sbin/filecoordinationd" && $(head -4 "$prefix/$libexec/apple-filecoordination.sh") == "$(head -4 "$prefix/$libexec/apple-launchservicesd.sh")" ]] ||
    fail "filecoordinationd's wrapper: $(cat "$prefix/$libexec/apple-filecoordination.sh")"
[[ ! -e $prefix/var/log/apple-filecoordination.stderr ]] || fail 'the log of an earlier filecoordinationd is still there'
[[ $(job_value com.apple.FileCoordination MachServices) == "{'com.apple.FileCoordination': True}" && $(job_value com.apple.FileCoordination EnablePressuredExit) == True &&
    $(job_value com.apple.FileCoordination ProgramArguments) == "['/bin/bash', '/$libexec/apple-filecoordination.sh']" && $(job_value com.apple.FileCoordination Program) == none ]] || fail "filecoordinationd's job"
for f in System/Library/CoreServices/{launchservicesd,iconservicesd,iconservicesagent} usr/libexec/lsd usr/sbin/filecoordinationd; do
    [[ $(cat "$prefix/$f") == "Apple's ${f##*/}" && -x $prefix/$f ]] || fail "$f is not Apple's"
done
for f in "$libexec"/{sugarplum-runningboardd,libapple-{lsd,db,dock-prefs,filecoordination,icons}-shim.dylib,libapple-icons-cache.dylib} \
    System/Library/PrivateFrameworks/RunningBoard.framework/Versions/A/RunningBoard; do
    [[ $(cat "$prefix/$f") == "our ${f##*/}" ]] || fail "$f is not ours"
done
for app in Calculator TextEdit; do
    [[ ! -L $prefix/System/Applications/$app.app && -x $prefix/System/Applications/$app.app/Contents/MacOS/$app ]] || fail "$app is not in the prefix"
done
# A second time it changes nothing. A bundle that somebody changed is replaced, with whatever is in it, so that it stops no login.
daemons 'daemons_install "$prefix" 1; daemons_install_desktop "$prefix"' > /dev/null || fail 'a second install fails'
applications=$prefix/System/Applications
app=$applications/TextEdit.app
inodes=$(stat -c %i "$applications"/*.app)
daemons 'daemons_install_apps "$prefix"' > /dev/null || fail 'the same apps again'
[[ $(stat -c %i "$applications"/*.app) == "$inodes" ]] || fail 'the same apps were installed again'
repaired() { # WHAT
    daemons 'daemons_install_apps "$prefix"' > "$tmp/out" 2>&1 || fail "$1 stops the login: $(cat "$tmp/out")"
    [[ ! -L $app && $(stat -c %a "$app") == 755 ]] && diff -r --no-dereference "$apple/apps/TextEdit.app/." "$app/." > /dev/null || fail "$1 stays"
    [[ $(ls "$applications") == $'Calculator.app\nTextEdit.app' ]] || fail "$1 leaves $(ls "$applications")"
}
echo x > "$app/Contents/.DS_Store"
mkdir -m 500 "$app/Contents/locked"
repaired 'a file that somebody put in TextEdit'
echo changed > "$app/Contents/MacOS/TextEdit"
repaired 'a changed TextEdit'
rm -r "$app"
mkdir "$tmp/linked"
touch "$tmp/linked/file"
ln -s "$tmp/linked" "$app"
repaired 'a link in the place of TextEdit'
[[ -e $tmp/linked/file ]] || fail 'the link was followed'
rm -r "$app"
echo file > "$app"
repaired 'a file in the place of TextEdit'
# A copy that was cut short is not taken for the bundle.
rm -r "$app"
mkdir -p "$app.new-abcdef/junk"
repaired 'a copy that was cut short'

# Without the database a prefix loses the job, and its log, of an earlier run that had it, and nothing else.
touch "$prefix/var/log/apple-db.stderr" "$prefix/var/log/other.stderr"
daemons 'daemons_install "$prefix" 0' > /dev/null
[[ ! -e $prefix/$jobs/com.apple.lsd.plist && ! -e $prefix/var/log/apple-db.stderr && -e $prefix/var/log/other.stderr && -s $prefix/$jobs/com.apple.FileCoordination.plist ]] || fail 'the job of lsd stays without the database'
# The caller's own images come last, for launchservicesd and what copies its wrapper.
daemons 'launchservicesd_extra_images=/X/Extra; daemons_install "$prefix" 1' > /dev/null
[[ $(grep -l ':/B/Two:/X/Extra$' "$prefix/$libexec"/apple-*.sh | wc -l) -eq 3 ]] || fail 'the images of the caller are not in all three wrappers'

# A database is kept until the shim or CoreTypes changes.
store=$prefix/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/0/com.apple.LaunchServices.dv/com.apple.LaunchServices-1.csstore
[[ $(stat -c %a "${store%/*}") == 700 ]] || fail 'others can read the folder of the database'
touch "$store"
daemons 'daemons_install "$prefix" 1' > /dev/null
[[ -e $store ]] || fail 'a database with the same inputs is discarded'
echo 'another shim' > "$payload/shims/libapple-db-shim.dylib"
daemons 'daemons_install "$prefix" 1' > /dev/null
[[ ! -e $store ]] || fail 'a database of another shim is kept'
echo 'our libapple-db-shim.dylib' > "$payload/shims/libapple-db-shim.dylib"
# It goes nowhere but into the prefix: var has to be Darling's link, and there must be no other on the way.
for bad in real out inner; do
    new_prefix "bad-$bad"
    daemons 'daemons_install "$prefix" 0' > /dev/null
    case $bad in
        real) rm "$prefix/var"; mkdir -p "$prefix/var/db" ;;
        out) rm "$prefix/var"; mkdir -p "$tmp/outside"; ln -s ../outside "$prefix/var" ;;
        inner) mkdir -p "$tmp/outside"; ln -s ../../../outside "$prefix/private/var/folders" ;;
    esac
    if daemons 'daemons_install_database "$prefix"' > "$tmp/out" 2>&1; then fail "the database is accepted: $bad"; fi
    grep -q 'is not a link to private/var, or there is a link in' "$tmp/out" || fail "the database is refused for another reason ($bad): $(cat "$tmp/out")"
    [[ -z $(find "$tmp/outside" -name 'com.apple.LaunchServices*' 2>/dev/null) ]] || fail "the database is outside the prefix: $bad"
done

# Apple's two daemons whose layout our libraries rely on have to be Big Sur's own, and nothing may be missing.
if daemons 'daemons_check 0' > /dev/null 2>&1; then fail "another filecoordinationd passes the check"; fi
new_prefix checks
checked() { daemons "sha256sum() { cat; }; daemons_check $1" 2>&1; } # with hashes that are always right
[[ $(checked 0) == *filecoordinationd* && $(checked 0) != *daemons/lsd* && $(checked 1) == *daemons/lsd* ]] || fail "what is checked: $(checked 1)"
for f in "$payload/shims/RunningBoard" "$apple/daemons/launchservicesd" "$apple/daemons/com.apple.lsd.plist"; do
    mv "$f" "$tmp/away"
    if checked 1 > /dev/null; then fail "a missing ${f##*/} passes"; fi
    mv "$tmp/away" "$f"
done

# --- 4. the harness's places ----------------------------------------------------------------------------------------
home=$tmp/home
stage=$home/sugarplum-work/stage
mkdir -p "$stage/payload/runtime"
ln -s "$here"/sugarplum-vm-* "$stage/"
harness() { # NAME=VALUE... COMMANDS: runs them after sugarplum-vm-runtime.sh, as a runner does
    env -i PATH="$PATH" HOME="$home" "${@:1:$#-1}" bash -c 'set -Eeuo pipefail; work=$HOME/sugarplum-work; stage=$work/stage; source "$stage/sugarplum-vm-runtime.sh"; '"${*: -1}"
}
work=$home/sugarplum-work
got=$(harness 'env | grep ^SUGARPLUM_RUNTIME_ | LC_ALL=C sort')
[[ $got == "SUGARPLUM_RUNTIME_APPLE=$work/media
SUGARPLUM_RUNTIME_KEY=$work/secrets/dsmos-key
SUGARPLUM_RUNTIME_OS_LOG_DEBUG=0
SUGARPLUM_RUNTIME_PAYLOAD=$stage/payload
SUGARPLUM_RUNTIME_STATE=$work" ]] || fail "the harness's places: $got"
[[ $(harness SUGARPLUM_HARNESS_OS_LOG_DEBUG=1 SUGARPLUM_HARNESS_APP_LOG=x=trace 'echo $SUGARPLUM_RUNTIME_OS_LOG_DEBUG $SUGARPLUM_RUNTIME_APP_LOG') == '1 x=trace' ]] || fail 'the switches of the harness do not reach the runtime'
[[ -z $(harness 'echo "$aqua_prefix_ensure_hook"') && $(harness SUGARPLUM_HARNESS_IMAGE=a 'echo "$aqua_prefix_ensure_hook"') == image_prefix_ensure ]] || fail 'the hook for the images'
# The staged trees and apps are found through the links, also after the first time.
mkdir -p "$stage"/{bootstrap/ui,media/20G1443/root/System/Applications/Calculator.app,textedit/TextEdit.app}
for f in "$stage"/{bootstrap/ui/a,bootstrap/ui.sig,media/20G1443/root/System/Applications/Calculator.app/a,textedit/TextEdit.app/a}; do echo a > "$f"; done
harness true
for f in ui/a ui.sig apps/Calculator.app/a apps/TextEdit.app/a; do [[ -s $work/media/$f ]] || fail "media/$f does not lead to the staged file"; done
[[ ! -L $stage/bootstrap/ui/ui ]] || fail 'the second time it makes a link inside the tree'
echo 'echo "$# $1 $SUGARPLUM_RUNTIME_STATE"' > "$stage/payload/runtime/a.sh"
[[ $(env -i PATH="$PATH" HOME="$home" bash "$stage/sugarplum-vm-runtime.sh" a.sh 'one two') == "1 one two $work" ]] || fail 'a script of runtime/ that is run through it'
# A script that works on the user's session gets the installed places, whatever its caller has set. $payload is absolute, so
# paths.sh is read through a stand-in for `source`. Nothing is made in ~/sugarplum-work, which need not be there.
mv "$work/media" "$tmp/media"
installed=$(env -i PATH="$PATH" HOME="$home" SUGARPLUM_RUNTIME_STATE=/mine SUGARPLUM_RUNTIME_PREFIX=/mine PATHS="$runtime/paths.sh" bash -c '
        set -Eeuo pipefail
        source() { if [[ $1 == /opt/sugarplum/payload/runtime/paths.sh ]]; then builtin source "$PATHS"; else builtin source "$1"; fi; }
        runtime_installed=1
        builtin source "$HOME/sugarplum-work/stage/sugarplum-vm-runtime.sh"
        echo "$payload $SUGARPLUM_HARNESS_WINDOWSERVER_BIN"
        env | grep ^SUGARPLUM_RUNTIME_ | LC_ALL=C sort')
[[ $installed == "/opt/sugarplum/payload /opt/sugarplum/payload/bin/sugarplum-windowserver
SUGARPLUM_RUNTIME_APPLE=/opt/sugarplum/apple/20G1443
SUGARPLUM_RUNTIME_DARLING_ROOT=/usr/local/libexec/darling
SUGARPLUM_RUNTIME_KEY=/etc/sugarplum/dsmos-key
SUGARPLUM_RUNTIME_OS_LOG_DEBUG=0
SUGARPLUM_RUNTIME_PAYLOAD=/opt/sugarplum/payload
SUGARPLUM_RUNTIME_PREFIX=$home/.local/share/sugarplum/prefix
SUGARPLUM_RUNTIME_STATE=$home/.local/state/sugarplum" ]] || fail "the places of the installed session: $installed"
[[ ! -e $work/media ]] || fail "a script for the installed session makes links in the harness's folder"
echo 'runtime: ok'
