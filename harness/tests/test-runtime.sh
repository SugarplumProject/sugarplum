#!/usr/bin/env bash
# Offline tests (no VM, no Darling) of runtime/, the scripts that the desktop session and the harness have in common:
#  1. nothing in there names the harness, its places on the VM or a user;
#  2. paths.sh has the installed places by default, and leaves what the caller set;
#  3. daemons.sh on a made-up prefix, for a user named carol: the jobs that run as the user, the switches of the daemons, the
#     LaunchServices database, and the prefixes it must refuse.
# What the harness gets from it is in test-vm-install.sh. The launcher and the desktop's script are in test-sddm-session.sh, prefix.sh in test-prefix.sh and what is in
# an image in test-image-builder.sh.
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
SUGARPLUM_RUNTIME_CURRENT=/opt/sugarplum/current
SUGARPLUM_RUNTIME_DARLING_ROOT=/opt/sugarplum/current/libexec/darling
SUGARPLUM_RUNTIME_KEY=/etc/sugarplum/dsmos-key
SUGARPLUM_RUNTIME_PAYLOAD=/opt/sugarplum/payload
SUGARPLUM_RUNTIME_PREFIX=/home/carol/.local/share/sugarplum/prefix
SUGARPLUM_RUNTIME_STATE=/home/carol/.local/state/sugarplum' ]] || fail "the default places: $(places)"
got=$(places XDG_DATA_HOME=/data XDG_STATE_HOME=/state SUGARPLUM_RUNTIME_APPLE=/a)
for want in SUGARPLUM_RUNTIME_PREFIX=/data/sugarplum/prefix SUGARPLUM_RUNTIME_STATE=/state/sugarplum SUGARPLUM_RUNTIME_APPLE=/a; do
    grep -qxF "$want" <<< "$got" || fail "the places lack $want: $got"
done
[[ $(places SUGARPLUM_RUNTIME_STATE=/mine XDG_STATE_HOME=/state) == *SUGARPLUM_RUNTIME_STATE=/mine* ]] || fail 'paths.sh replaces what the caller set'
[[ $(places SUGARPLUM_RUNTIME_CURRENT=/c) == *SUGARPLUM_RUNTIME_DARLING_ROOT=/c/libexec/darling* ]] || fail 'another image does not have its own Darling'
# The image's darling is the first in PATH, once, however often this is sourced.
got=$(env -i PATH=/usr/bin:/bin HOME=/home/carol "$BASH" -c 'source "$1"; "$2" -c "$3" _ "$1"' _ "$runtime/paths.sh" "$BASH" 'source "$1"; echo "$PATH"')
[[ $got == /opt/sugarplum/current/bin:/usr/bin:/bin ]] || fail "paths.sh makes PATH $got"

# --- 3. the daemons -------------------------------------------------------------------------------------------------
image=$tmp/image/libexec/darling
jobs=System/Library/LaunchDaemons
shim=$image/usr/local/libexec/libapple-db-shim.dylib types=$image/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist
mkdir -p "$tmp/bin" "${shim%/*}" "${types%/*}" "$image/usr/share/sugarplum/user-jobs"
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
chmod +x "$tmp/bin/id"
echo shim > "$shim"
echo types > "$types"
python3 -I - "$image/usr/share/sugarplum/user-jobs" <<'PY'
import plistlib, sys
from pathlib import Path
for label in ("com.apple.runningboard", "com.apple.iconservices.iconservicesagent"):
    Path(sys.argv[1], label + ".plist").write_bytes(plistlib.dumps({"Label": label, "ProgramArguments": ["/x"], "MachServices": {"y": True}}))
PY
prepared() { # [NAME=VALUE...]: runs prefix_prepare on $prefix, with daemons.sh sourced as a script does. $commands come before
    env PATH="$tmp/bin:$PATH" SUGARPLUM_RUNTIME_CURRENT="$tmp/image" prefix="$prefix" "$@" bash -c 'set -Eeuo pipefail; source "$0/daemons.sh"; eval "${commands:-}"; prefix_prepare "$prefix"' "$runtime"
}
new_prefix() { # NAME: as Darling makes it
    prefix=$tmp/$1
    mkdir -p "$prefix/private/var/log"
    ln -s private/var "$prefix/var"
}
job_value() { # LABEL KEY: a value of an installed job, or none
    python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get(sys.argv[2], "none"))' "$prefix/$jobs/$1.plist" "$2"
}
new_prefix desktop
touch "$prefix/var/log"/{apple-{launchservicesd,filecoordination,appleeventsd,db,fontd,fontworker,cvmserver,cvmcompiler,cvmcompiler-1,runningboardd},iconservices{d,agent},other}.stderr
mkdir -p "$prefix/var/db/CVMS"
touch "$prefix/var/db/CVMS"/{cvmsCodeSignObjAbCdEf0123456789,other}
prepared > "$tmp/out" 2>&1 || fail "the prefix is not prepared: $(cat "$tmp/out")"
[[ $(ls "$prefix/var/db/CVMS") == other ]] || fail "what a run that was cut short had compiled is still there: $(ls "$prefix/var/db/CVMS")"
rm "$prefix/var/db/CVMS/other"
# Whose the jobs are: the user's who made the prefix, which has no other.
for label in com.apple.runningboard com.apple.iconservices.iconservicesagent; do
    [[ $(job_value "$label" UserName) == carol && $(job_value "$label" ProgramArguments) == "['/x']" && $(job_value "$label" MachServices) == "{'y': True}" &&
        $(stat -c %a "$prefix/$jobs/$label.plist") == 644 ]] || fail "the job $label"
done
[[ $(ls "$prefix/var/log") == other.stderr ]] || fail "the logs of an earlier run are still there: $(ls "$prefix/var/log")"
[[ -d $prefix/var/db/aqua-lsd && -d $prefix/var/db/aqua-icon-cache && -d $prefix/var/db/sugarplum/fonts && -d $prefix/var/db/CVMS ]] || fail 'the folders of the databases'
# The image has /private/tmp as a folder that only root writes in, so the prefix's own is what lets the apps write there.
[[ $(stat -c %a "$prefix/private/tmp") == 1777 ]] || fail "the mode of the apps' /tmp: $(stat -c %a "$prefix/private/tmp")"
chmod 755 "$prefix/private/tmp"
prepared > /dev/null
[[ $(stat -c %a "$prefix/private/tmp") == 1777 ]] || fail "the mode of a /tmp that was there"
# Nothing of the system gets into a prefix.
[[ $(cd "$prefix" && find . -type f | LC_ALL=C sort) == "./$jobs/com.apple.iconservices.iconservicesagent.plist
./$jobs/com.apple.runningboard.plist
./private/var/db/sugarplum/daemons.env
./private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/0/sugarplum-database-inputs
./private/var/log/other.stderr" ]] || fail "what is in the prefix: $(cd "$prefix" && find . -type f)"
# The switches of a run do not stay for the next one.
switches() { bash -c 'unset OS_ACTIVITY_MODE extra_images icon_services_debug; source "$1"; echo "${OS_ACTIVITY_MODE:-} ${extra_images:-} ${icon_services_debug:+icons}"; env | grep -c ^OS_ACTIVITY_MODE= || true' _ "$prefix/private/var/db/sugarplum/daemons.env" | xargs; }
[[ $(switches) == 0 ]] || fail "the switches without any: $(switches)"
prepared SUGARPLUM_RUNTIME_OS_LOG_DEBUG=1 commands=launchservicesd_extra_images=/X/Extra:/Y/More > /dev/null
[[ $(switches) == 'debug /X/Extra:/Y/More 1' ]] || fail "the switches: $(switches)"
prepared commands=icon_services_debug=1 > /dev/null
[[ $(switches) == 'icons 0' ]] || fail "the switch of the icon services: $(switches)"
prepared > /dev/null
[[ $(switches) == 0 ]] || fail "the switches of the run before: $(switches)"

# A database is kept until the shim or CoreTypes of the image changes.
store=$prefix/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/0/com.apple.LaunchServices.dv/com.apple.LaunchServices-1.csstore
[[ $(stat -c %a "${store%/*}") == 700 ]] || fail 'others can read the folder of the database'
touch "$store"
prepared > /dev/null
[[ -e $store ]] || fail 'a database with the same inputs is discarded'
for f in "$shim" "$types"; do
    touch "$store"
    echo 'another one' > "$f"
    prepared > /dev/null
    [[ ! -e $store ]] || fail "a database of another ${f##*/} is kept"
done
# It goes nowhere but into the prefix: var has to be Darling's link, and there must be no other on the way.
mkdir "$tmp/outside"
for bad in real out inner; do
    new_prefix "bad-$bad"
    case $bad in
        real) mv "$prefix/var" "$prefix/link"; mkdir -p "$prefix/var/db" ;;
        out) ln -sfn ../outside "$prefix/var" ;;
        inner) ln -s ../../../outside "$prefix/private/var/folders" ;;
    esac
    if prepared > "$tmp/out" 2>&1; then fail "the database is accepted: $bad"; fi
    grep -q 'is not a link to private/var, or there is a link in' "$tmp/out" || fail "the database is refused for another reason ($bad): $(cat "$tmp/out")"
    [[ -z $(ls "$tmp/outside") ]] || fail "something is outside the prefix: $bad"
done
chmod 755 "$tmp/outside"
new_prefix bad-tmp
ln -s ../../outside "$prefix/private/tmp"
if prepared > "$tmp/out" 2>&1; then fail "a /tmp outside the prefix is accepted"; fi
grep -q 'private/tmp is a link' "$tmp/out" || fail "a /tmp outside the prefix is refused for another reason: $(cat "$tmp/out")"
[[ $(stat -c %a "$tmp/outside") == 755 ]] || fail 'the mode of a folder outside the prefix was changed'
# A failure ends it also if the caller tests for one, which turns errexit off.
new_prefix failure
mv "$types" "$tmp/types"
if prepared > /dev/null 2>&1; then fail 'an image without CoreTypes passes'; fi
[[ ! -e $prefix/$jobs ]] || fail 'it goes on after a failure'

echo 'runtime: ok'
