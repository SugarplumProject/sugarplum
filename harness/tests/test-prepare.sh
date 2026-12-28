#!/usr/bin/env bash
# Offline tests (no VM, no Darling) of runtime/prepare.sh, which gets a user's prefix ready at every login, with all the real
# scripts of runtime/ behind it, made-up files for Apple's and ours, and a fake darling, for a user named carol:
#  1. the first login makes the prefix with the daemons, in folders that the user can write in, and the second changes nothing;
#  2. a prefix that is out of date is made anew, with the user's folder of the old one, but for its caches;
#  3. if that folder cannot be taken over, or anything else fails, the old prefix stays as it was;
#  4. a signal ends it at once, with all that it started, and leaves no unfinished prefix, nor does a run that was killed;
#  5. any other prefix is made afresh;
#  6. it has the locks of a session for as long as it or its worker runs, and Darling does not get them;
#  7. an unfinished prefix that cannot be removed, or something in an app's bundle, does not stop a login.
# Needs Bash 5.
# shellcheck disable=SC2016
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'chmod -R u+rwx "${tmp:?}"; rm -rf "${tmp:?}"' EXIT
tmp=$(cd "$tmp" && pwd -P)
fail() { echo "FAIL: $*" >&2; [[ ! -s $tmp/out ]] || tail -20 "$tmp/out" >&2; exit 1; }
unset "${!SUGARPLUM_@}" "${!XDG_@}" DPREFIX
payload=$tmp/payload apple=$tmp/apple darling=$tmp/darling
jobs=System/Library/LaunchDaemons core=System/Library/CoreServices private=System/Library/PrivateFrameworks
export HOME=$tmp/home FAKE=$tmp/fake SUGARPLUM_RUNTIME_PAYLOAD=$payload SUGARPLUM_RUNTIME_APPLE=$apple SUGARPLUM_RUNTIME_DARLING_ROOT=$darling
mkdir -p "$HOME" "$FAKE" "$tmp/bin" "$payload" "$darling/$jobs" "$apple/daemons"

# --- the made-up files ----------------------------------------------------------------------------------------------
put() { mkdir -p "${2%/*}"; echo "$1" > "$2"; } # CONTENT FILE
cp -R "$here/../../runtime" "$payload/"
put /A/One "$payload/images/calculator-boundary-selection.txt"
for f in RunningBoard sugarplum-runningboardd libapple-{lsd,db,dock-prefs,filecoordination,icons}-shim.dylib libapple-icons-cache.dylib; do put "our $f" "$payload/shims/$f"; done
for f in dyld-cache-probe libdyld-cache-probe.dylib iokitd-patched; do put "our $f" "$payload/darling/$f"; done
put 'hash x' "$payload/darling-archive.sha256"
put version "$payload/overlays/$core/SystemVersion.plist"
for f in libsugarplum-{layer-readback,preference-access,mounted-volumes,software-opencl,system-gaps} libdarling_crash_trace libaqua-app-metadata-test; do
    put "$f" "$payload/overlays/usr/lib/$f.dylib"
done
put eligible "$payload/finder-overlay/libsystem_eligibility.dylib"
put 'Not a library on purpose' "$payload/overlays/usr/lib/libgone.dylib"
put a "$apple/ui/$private/GenerationalStorage.framework/Versions/A/Resources/Info.plist"
put a "$apple/opencl/System/Library/Frameworks/OpenCL.framework/Versions/A/Resources/Info.plist"
for f in Finder Dock; do put "$f" "$apple/core/$f.app/Contents/MacOS/$f"; done
for f in IconFoundation IconServices; do put a "$apple/finder-icons/$private/$f.framework/Versions/A/Resources/Info.plist"; done
put a "$apple/finder-icons/$core/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns"
put types "$apple/finder-icons/$core/CoreTypes.bundle/Contents/Info.plist"
for f in CoreGlyphs CoreGlyphsPrivate; do put a "$apple/finder-icons/$core/$f.bundle/Contents/Resources/Assets.car"; done
for f in ui opencl core finder-icons; do put "${f}1" "$apple/$f.sig"; done
for f in launchservicesd lsd filecoordinationd iconservicesagent iconservicesd system.sb com.apple.iconservices{agent,d}.sb; do put "Apple's $f" "$apple/daemons/$f"; done
for f in Calculator TextEdit; do put "$f" "$apple/apps/$f.app/Contents/MacOS/$f"; done
put stock "$darling/usr/lib/dyld"
put stock "$darling/$private/SkyLight.framework/Versions/A/SkyLight"
python3 -I - "$darling/$jobs" "$apple/daemons" <<'PY'
import plistlib, sys
from pathlib import Path
darling, apple = map(Path, sys.argv[1:])
def job(folder, label, **more):
    (folder / (label + ".plist")).write_bytes(plistlib.dumps({"Label": label, **more}))
coordination = {"Program": "/usr/sbin/filecoordinationd", "MachServices": {"com.apple.FileCoordination": True, "com.apple.ProgressReporting": True}}
job(darling, "com.apple.coreservices.launchservicesd", ProgramArguments=["/x"])
job(darling, "com.apple.runningboard", Program="/usr/libexec/runningboardd")
job(darling, "com.apple.FileCoordination", **coordination)
job(apple, "com.apple.FileCoordination", **coordination)
job(apple, "com.apple.lsd", ProgramArguments=["/usr/libexec/lsd", "runAsRoot"])
core = "/System/Library/CoreServices/"
job(apple, "com.apple.iconservices.iconservicesd", ProgramArguments=[core + "iconservicesd"], UserName="_iconservices")
job(apple, "com.apple.iconservices.iconservicesagent", ProgramArguments=[core + "iconservicesagent"])
PY
# The scripts know four of Apple's programs by their hashes. PATTERN has HASH where that is.
known() { # SCRIPT FILE PATTERN
    python3 -I - "$payload/runtime/$1" "$(sha256sum < "$2" | cut -d' ' -f1)" "$3" <<'PY'
import re, sys
path, new, pattern = sys.argv[1:]
text, n = re.subn(pattern.replace("HASH", "[0-9a-f]{64}"), lambda m: re.sub("[0-9a-f]{64}", new, m[0]), open(path).read())
assert n == 1, (path, pattern)
open(path, "w").write(text)
PY
}
known prefix.sh "$apple/core/Finder.app/Contents/MacOS/Finder" 'finder_sha=HASH'
known prefix.sh "$apple/core/Dock.app/Contents/MacOS/Dock" 'dock_sha=HASH'
known daemons.sh "$apple/daemons/lsd" 'HASH  [^ ]*/daemons/lsd"'
known daemons.sh "$apple/daemons/filecoordinationd" 'HASH  [^ ]*/daemons/filecoordinationd"'
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
# Darling makes the prefix, for its user alone, and the user's folder at the first boot, with links to the home. $FAKE/hang makes that boot take forever.
cat > "$tmp/bin/darling" <<'STUB'
#!/usr/bin/env bash
echo "$1 ${DPREFIX#"$HOME"/}" >> "$FAKE/calls"
if [[ -e /dev/fd/8 || -e /dev/fd/9 ]]; then echo "$1" >> "$FAKE/has-a-lock"; fi
[[ $1 == shell ]] || exit 0
if [[ -e $FAKE/hang ]]; then echo "$$" > "$FAKE/hanging"; exec sleep 300; fi
mkdir -m 700 -p "$DPREFIX"
anchors=$DPREFIX/System/Library/Security/Certificates.bundle/Contents/Resources
mkdir -p "$anchors" "$DPREFIX/Library/Keychains" "$DPREFIX/Users/carol/Documents" "$DPREFIX/private/var/log" "$DPREFIX.workdir/work"
echo x | tee "$anchors/certsIndex.data" "$anchors/certsTable.data" > "$DPREFIX/Library/Keychains/System.keychain"
ln -s private/var "$DPREFIX/var"
ln -s "/Volumes/SystemRoot$HOME" "$DPREFIX/Users/carol/LinuxHome"
echo new > "$DPREFIX/Users/carol/new-prefix"
STUB
chmod +x "$tmp/bin/id" "$tmp/bin/darling"
export PATH=$tmp/bin:$PATH
# shellcheck source=harness/tests/stand-ins.sh
source "$here/stand-ins.sh"
stand_in_flock "$tmp/bin"
stand_in_setpriv "$tmp/bin"
# As if the payload was installed. The session's own lock comes from prepare.sh.
install_lock=$tmp/lock user_lock=$HOME/.local/state/sugarplum/session/lock
touch "$install_lock"

prefix=$HOME/.local/share/sugarplum/prefix
user=$prefix/Users/carol
prepare() { status=0; bash "$payload/runtime/prepare.sh" > "$tmp/out" 2>&1 || status=$?; }
beside() { find "${prefix%/*}" -mindepth 1 -maxdepth 1 ! -name prefix ! -name prefix.workdir | LC_ALL=C sort; }
# All that is in the prefix: names, modes, sizes and where the links lead.
listing() { (cd "$prefix" && find . -exec stat -c '%N %a %s' {} +) | LC_ALL=C sort; }

# --- 1. the first and the second login ------------------------------------------------------------------------------
umask 077 # as in the launcher
prepare
((status == 0)) && grep -qE '^prepare: ready after [0-9]+ s$' "$tmp/out" || fail "the first login: status $status"
[[ -s $prefix/.sugarplum-prefix && -s $prefix/$jobs/com.apple.lsd.plist && -s $prefix/usr/local/libexec/sugarplum-runningboardd &&
    -x $prefix/System/Applications/Calculator.app/Contents/MacOS/Calculator ]] || fail 'the first login did not install all'
[[ -d $user/FinderTest && -e $user/new-prefix ]] || fail "the user's folder: $(ls "$user")"
[[ $(stat -c %a "$prefix") == 700 && $(stat -c %a "$prefix/$jobs/com.apple.lsd.plist") == 644 && $(stat -c %a "$prefix/$core") == 755 ]] ||
    fail "the modes in the prefix: $(stat -c '%a %n' "$prefix" "$prefix/$jobs/com.apple.lsd.plist" "$prefix/$core")"
[[ -z $(beside) ]] || fail "the first login left $(beside)"
before=$(listing)
: > "$FAKE/calls"
prepare
((status == 0)) || fail "the second login: status $status"
[[ $(listing) == "$before" ]] || fail "the second login changed $(diff <(echo "$before") <(listing) | head -5)"
[[ $(cat "$FAKE/calls") == 'shutdown .local/share/sugarplum/prefix' ]] || fail "the second login ran Darling: $(cat "$FAKE/calls")"
# The job of the relay of a session that was killed.
put job "$prefix/$jobs/org.sugarplum.mach-relay.plist"
prepare
[[ ! -e $prefix/$jobs/org.sugarplum.mach-relay.plist ]] || fail 'the job of an old relay stays'

# --- 2. a prefix that is out of date --------------------------------------------------------------------------------
round=0
outdate() { round=$((round + 1)); echo "ui-$round" > "$apple/ui.sig"; }
put mine "$user/Documents/a b.txt"
chmod 640 "$user/Documents/a b.txt"
ln -s /Volumes/SystemRoot/elsewhere "$user/link"
put setting "$user/Library/Preferences/com.apple.dock.plist"
put cached "$user/Library/Caches/x"
# What is written to the disk, and what is put in place or removed, in this order.
for program in sync mv rm; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "$FAKE/order"\nexec %q "$@"\n' "$program" "$(command -v "$program")" > "$tmp/bin/$program"
    chmod +x "$tmp/bin/$program"
done
hash -r
mkdir "$user/versions.genstore"
touch "$user/versions.genstore/old"
chmod 500 "$user/versions.genstore"
rm -r "$user/FinderTest" "$user/new-prefix"
put old "$prefix/var/log/system.log"
outdate
prepare
((status == 0)) || fail "a prefix that is out of date: status $status"
order=$(sed -nE "s#$prefix\\.new-[^. ]{6}#NEW#g; s#$prefix#OLD#g; /^sync |--exchange|^rm -rf NEW\$/p" "$FAKE/order")
[[ $order == $'sync -f NEW\nmv --exchange -T NEW OLD\nsync -f OLD\nrm -rf NEW' ]] || fail "the order in which the prefix is replaced: $order"
: > "$FAKE/order"
[[ ! -e $prefix/var/log/system.log ]] || fail 'the prefix was not made anew'
[[ $(cat "$user/Documents/a b.txt") == mine && $(stat -c %a "$user/Documents/a b.txt") == 640 && $(readlink "$user/link") == /Volumes/SystemRoot/elsewhere &&
    $(cat "$user/Library/Preferences/com.apple.dock.plist") == setting && -e $user/versions.genstore/old && $(stat -c %a "$user/versions.genstore") == 500 ]] ||
    fail "the user's files are not all there: $(ls -lR "$user")"
[[ ! -e $user/Library/Caches && ! -e $user/FinderTest && ! -e $user/new-prefix ]] || fail "the new prefix has more than the user had: $(ls "$user" "$user/Library")"
[[ -z $(beside) ]] || fail "left beside the prefix: $(beside)"
# A library alone is replaced in the same prefix.
inode=$(stat -c %i "$prefix")
put newer "$payload/overlays/usr/lib/libdarling_crash_trace.dylib"
prepare
[[ $status == 0 && $(cat "$prefix/usr/lib/libdarling_crash_trace.dylib") == newer && $(stat -c %i "$prefix") == "$inode" ]] || fail 'a newer library'
if grep -q '^sync' "$FAKE/order"; then fail 'a login that makes no prefix waits for the disk'; fi
rm "$tmp/bin/"{sync,mv,rm}
hash -r

# --- 3. failures ----------------------------------------------------------------------------------------------------
kept() { # WHAT: the last run failed, and the prefix is as it was before
    ((status != 0)) && grep -qE '^prepare: failed with status [0-9]+' "$tmp/out" || fail "$1: status $status"
    [[ $(stat -c %i "$prefix") == "$inode" && $(listing) == "$before" ]] || fail "$1: the old prefix changed"
    [[ -z $(beside) ]] || fail "$1: left $(beside)"
}
outdate
if ((EUID != 0)); then
    chmod 000 "$user/Documents/a b.txt"
    before=$(listing)
    prepare
    kept 'a file that cannot be copied'
    grep -q "could not take the user's folder over from $prefix" "$tmp/out" || fail 'the reason is not said'
    chmod 640 "$user/Documents/a b.txt"
fi
mv "$user" "$tmp/real"
ln -s "$tmp/real" "$user"
before=$(listing)
prepare
kept "a link in the place of the user's folder"
rm "$user"
mv "$tmp/real" "$user"
# The new one cannot take the place of the old one.
printf '#!/usr/bin/env bash\n[[ $1 != --exchange ]] || exit 1\nexec %q "$@"\n' "$(command -v mv)" > "$tmp/bin/mv"
chmod +x "$tmp/bin/mv"
before=$(listing)
prepare
rm "$tmp/bin/mv"
hash -r
kept 'an exchange that fails'
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/sync"
chmod +x "$tmp/bin/sync"
prepare
rm "$tmp/bin/sync"
hash -r
kept 'a disk that does not take the new prefix'
echo other > "$apple/core/Finder.app/Contents/MacOS/Finder"
prepare
kept 'another Finder'
echo Finder > "$apple/core/Finder.app/Contents/MacOS/Finder"
prepare
((status == 0)) && [[ $(stat -c %i "$prefix") != "$inode" && $(cat "$user/Documents/a b.txt") == mine ]] || fail "the login after the failures: status $status"
# Another daemon than Big Sur's, with a prefix that is current.
echo other > "$apple/daemons/lsd"
prepare
((status != 0)) || fail 'another lsd passes'
echo "Apple's lsd" > "$apple/daemons/lsd"

# --- 4. signals -----------------------------------------------------------------------------------------------------
inode=$(stat -c %i "$prefix")
before=$(listing)
outdate
interrupted() { # SIGNAL: prepare.sh gets it while Darling makes the new prefix
    local pid _ boot
    rm -f "$FAKE/hanging"
    touch "$FAKE/hang"
    bash "$payload/runtime/prepare.sh" > "$tmp/out" 2>&1 &
    pid=$!
    for _ in {1..200}; do [[ -s $FAKE/hanging ]] && break; sleep .05; done
    boot=$(cat "$FAKE/hanging")
    [[ -n $(beside) ]] || fail 'no prefix is being made'
    if [[ $1 == KILL ]]; then
        # As when the machine goes down: nothing gets to tidy up.
        # shellcheck disable=SC2046 # one word for each
        kill -KILL "$pid" $(pgrep -f "$payload/runtime/pre(pare|fix).sh") "$boot" 2>/dev/null || true
    else
        kill "-$1" "$pid"
    fi
    status=0
    wait "$pid" 2>/dev/null || status=$?
    rm "$FAKE/hang"
    if kill -0 "$boot" 2>/dev/null; then fail "after SIG$1 Darling still runs"; fi
}
for signal in TERM HUP; do
    interrupted "$signal"
    [[ $status == 143 && -z $(beside) && $(stat -c %i "$prefix") == "$inode" && $(listing) == "$before" ]] || fail "after SIG$signal: status $status, $(beside)"
    grep -q '^prepare: stopped by a signal$' "$tmp/out" || fail "SIG$signal is not reported"
done
interrupted KILL
[[ -n $(beside) ]] || fail 'a run that was killed leaves nothing, so the next check shows nothing'
# Only what it makes itself goes, not a folder that the user put there.
mkdir "$prefix.backup" "$prefix.new-ab"
prepare
[[ $status == 0 && $(beside) == "$prefix.backup"$'\n'"$prefix.new-ab" && $(cat "$user/Documents/a b.txt") == mine ]] || fail "the login after one that was killed: status $status, $(beside)"

# --- 5. any other prefix --------------------------------------------------------------------------------------------
other=$HOME/prefix-other
bash "$payload/runtime/prefix.sh" ensure finder "$other" > "$tmp/out" 2>&1 || fail 'another prefix'
put mine "$other/Users/carol/mine"
outdate
bash "$payload/runtime/prefix.sh" ensure finder "$other" > "$tmp/out" 2>&1 || fail 'another prefix that is out of date'
[[ ! -e $other/Users/carol/mine && -e $other/Users/carol/new-prefix ]] || fail "another prefix keeps the user's folder"
[[ $(bash "$payload/runtime/prefix.sh" check finder || true) == stale && $(bash "$payload/runtime/prefix.sh" check finder "$other") == ok ]] ||
    fail "the prefix that is checked by default is not the session's"

# --- 6. the locks ---------------------------------------------------------------------------------------------------
[[ ! -e $FAKE/has-a-lock ]] || fail "Darling got a lock: $(sort "$FAKE/has-a-lock" | uniq -c)"
free() { (exec 7>> "$1"; flock -n 7); } # LOCK: nobody has it, not even shared
free "$user_lock" && free "$install_lock" || fail 'a lock is still taken'
locked_out() { # WORDS
    ((status != 0)) && grep -qF "$1" "$tmp/out" || fail "in spite of the lock: status $status"
    [[ ! -s $FAKE/calls && $(stat -c %i "$prefix") == "$inode" ]] || fail 'in spite of the lock it did something'
}
prepare
inode=$(stat -c %i "$prefix")
: > "$FAKE/calls"
exec 7>> "$user_lock"
flock -n 7
prepare
locked_out 'this user has a session'
exec 7>> "$install_lock"
flock -n 7
prepare
locked_out 'Sugarplum is being installed'
# Not if another session or prepare.sh has it.
flock -s -n 7
prepare
((status == 0)) || fail "beside another user's session: status $status"
exec 7>&-
# As the launcher runs it: the locks are taken, but through the descriptors that it gets.
exec 8< "$install_lock" 9>> "$user_lock"
flock -s -n 8
flock -n 9
prepare
((status == 0)) || fail "with the launcher's locks: status $status"
exec 8<&- 9>&-
# Without a payload that is installed.
mv "$install_lock" "$tmp/aside"
prepare
((status == 0)) || fail "a payload that is not installed: status $status"
mv "$tmp/aside" "$install_lock"

# prepare.sh alone is killed. What its worker started has the locks for as long as it goes on, and then nothing has happened.
outdate
before=$(listing)
until_there() { local _; for _ in {1..200}; do [[ -s $1 ]] && return 0; sleep .05; done; fail "no ${1##*/}"; }
rm -f "$FAKE/hanging"
touch "$FAKE/hang"
bash "$payload/runtime/prepare.sh" > "$tmp/out" 2>&1 &
pid=$!
until_there "$FAKE/hanging"
! free "$user_lock" && ! free "$install_lock" || fail 'the locks are free while the prefix is made'
mapfile -t workers < <(pgrep -f "$payload/runtime/prepare.sh work")
kill -KILL "$pid"
wait "$pid" 2>/dev/null || true
for _ in {1..100}; do kill -0 "${workers[@]}" 2>/dev/null || break; sleep .05; done
if kill -0 "${workers[@]}" 2>/dev/null; then fail 'the worker goes on without prepare.sh'; fi
if free "$user_lock"; then fail 'the lock is free while the prefix is still being made'; fi
: > "$FAKE/calls"
prepare
locked_out 'this user has a session'
rm "$FAKE/hang"
kill "$(cat "$FAKE/hanging")"
for _ in {1..200}; do free "$user_lock" && break; sleep .05; done
free "$user_lock" && [[ $(stat -c %i "$prefix") == "$inode" && $(listing) == "$before" ]] || fail 'the prefix was replaced without prepare.sh'
# Its worker was started, but it was gone before the worker had asked for its end.
: > "$FAKE/calls"
if bash "$payload/runtime/prepare.sh" work 1 > "$tmp/out" 2>&1 || [[ -s $FAKE/calls ]]; then fail 'the worker works for nobody'; fi
# A signal between the start of the worker and the next line, which here comes when the worker is at work.
cat > "$tmp/at-start" <<'EOF'
unset BASH_ENV
trap 'if [[ $BASH_COMMAND == "worker=\$!" ]]; then until [[ -s $FAKE/hanging ]]; do sleep .05; done; kill -TERM $$; fi' DEBUG
EOF
rm -f "$FAKE/hanging"
touch "$FAKE/hang"
status=0
BASH_ENV=$tmp/at-start bash "$payload/runtime/prepare.sh" > "$tmp/out" 2>&1 || status=$?
for _ in {1..40}; do pgrep -f "$payload/runtime/prepare.sh work" > /dev/null || break; sleep .05; done
[[ $status == 143 ]] && ! pgrep -f "$payload/runtime/prepare.sh work" > /dev/null || fail "a signal right after the start: status $status, $(pgrep -fl "$payload/runtime/prepare.sh")"
rm "$FAKE/hang"
if kill -0 "$(cat "$FAKE/hanging")" 2>/dev/null; then fail 'after a signal right after the start Darling still runs'; fi
[[ $(stat -c %i "$prefix") == "$inode" && $(beside) == "$prefix.backup"$'\n'"$prefix.new-ab" ]] || fail "a signal right after the start: $(beside)"

# --- 7. what does not stop a login ----------------------------------------------------------------------------------
mkdir "$prefix.new-stuck1" "$prefix.new-zzzzzz"
printf '#!/usr/bin/env bash\n[[ "$*" != *new-stuck1 ]] || { echo "rm: no" >&2; exit 1; }\nexec %q "$@"\n' "$(command -v rm)" > "$tmp/bin/rm"
chmod +x "$tmp/bin/rm"
hash -r
prepare
((status == 0)) && grep -qF "could not remove all of $prefix.new-stuck1" "$tmp/out" || fail "an unfinished prefix that cannot be removed: status $status"
[[ ! -e $prefix.new-zzzzzz && -e $prefix.new-stuck1 ]] || fail "the other unfinished prefix stays: $(beside)"
/bin/rm "$tmp/bin/rm"
hash -r
touch "$prefix/System/Applications/Calculator.app/Contents/.DS_Store"
prepare
[[ $status == 0 && ! -e $prefix/System/Applications/Calculator.app/Contents/.DS_Store ]] || fail "a file in Calculator: status $status"
[[ ! -e $FAKE/has-a-lock ]] || fail 'Darling got a lock'
echo 'prepare: ok'
