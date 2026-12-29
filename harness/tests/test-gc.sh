#!/usr/bin/env bash
# Offline test of sugarplum-vm-gc.sh against a fake work directory and a stub ps. Runs on macOS and Linux.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
work=$tmp/work
mkdir -p "$tmp/bin" "$tmp/tmp" "$work"/{logs,stage,session,media,bin,backup-x,secrets}
printf '#!/bin/sh\ncat "%s/ps"\n' "$tmp" >"$tmp/bin/ps"
# The lock itself is tested by test-vm-lock.sh. Here it is taken if $tmp/locked exists.
printf '#!/bin/sh\n[ ! -e "%s/locked" ]\n' "$tmp" >"$tmp/bin/flock"
chmod +x "$tmp/bin/ps" "$tmp/bin/flock"
: >"$tmp/ps"
export HOME=$tmp PATH=$tmp/bin:$PATH SUGARPLUM_HARNESS_WORK=$work SUGARPLUM_HARNESS_GC_TMP=$tmp/tmp SUGARPLUM_HARNESS_GC_KEEP_RUNS=1

fail() { echo "FAIL: $*" >&2; exit 1; }
gone() { for f; do [[ ! -e $work/$f ]] || fail "kept $f"; done; }
kept() { for f; do [[ -e $work/$f ]] || fail "deleted $f"; done; }
file() { mkdir -p "$(dirname "$work/$1")"; echo x >"$work/$1"; }
age() { find "$work" -exec touch -t 202001010000 {} +; }

file logs/dock-20200101-000000.aaaaaa/harness.log
file logs/dock-20200102-000000.bbbbbb/harness.log
file logs/finder-20200101-000000.cccccc/harness.log
file logs/native-events-20200101-000000.dddddd/incomplete-prefix/System/x
file prefix-apple-desktop/var/log/libtrace_messages.log
file prefix-apple-db/var/log/libtrace_messages.log
file prefix-apple-db/var/log/asl/a.asl
file prefix-apple-db/var/log/apple-db.stderr
file prefix-apple-db/System/x
# As newer Darling makes a prefix, and one whose var leads out of it.
file prefix-calculator-vm/private/var/log/libtrace_messages.log
file prefix-calculator-vm/private/var/log/asl/a.asl
ln -s private/var "$work/prefix-calculator-vm/var"
file elsewhere/log/system.log
file prefix-memory-entry/System/x
ln -s ../elsewhere "$work/prefix-memory-entry/var"
file prefix-apple-lsd/System/x
file prefix-apple-lsd.workdir/x
file prefix-mine/.keep
file prefix-mixed-skylight/System/x
file prefix-apple-skylight/System/x
file check.AbC123/prefix/x
# Of the runners on the system image. What an update moved out of a prefix, and an old prefix, can be the user's.
file prefix-finder/var/log/system.log
file prefix-finder.set-aside/0123456789abcdef/usr/lib/libmine.dylib
file prefix-finder.set-aside-2/0123456789abcdef/usr/lib/libmine.dylib
file prefix-finder.before-images/var/log/system.log
file stage/darling.tar.zst
file stage/SkyLight.pre69
file stage/mine
file stage/finder-images.txt
file media/dyld/cache
# The user's own session: only old logs go, and never the latest session's.
state=../.local/state/sugarplum prefix=../.local/share/sugarplum/prefix
file $state/logs/session-20200101-000000.aaaaaa/session.log
file $state/logs/session-20200102-000000.bbbbbb/session.log
file $state/logs/session-20200103-000000.cccccc/session.log
mkdir -p "$work/$state/session"
ln -s ../logs/session-20200101-000000.aaaaaa "$work/$state/session/current"
file $prefix/var/log/system.log
file $prefix/Users/me/Documents/system.log
file $prefix.set-aside/0123456789abcdef/usr/lib/libmine.dylib
file $prefix.before-images/var/log/system.log
age
find "$tmp/.local" -exec touch -t 202001010000 {} +
touch -t 202001030000 "$work/$state/logs/session-20200103-000000.cccccc"
touch "$work/check.AbC123" "$work/check.AbC123/prefix"
touch -t 202001020000 "$work/logs/dock-20200102-000000.bbbbbb"
touch -t 202001010000 "$work/logs/dock-20200101-000000.aaaaaa"
file logs/session-20200101-000000.eeeeee/session.log
file logs/session-20990101-000000.ffffff/session.log
mkdir -p "$tmp/tmp/sugarplum/logs"
echo x >"$tmp/tmp/sugarplum/logs/layer-readback-1.log"

bash "$here/sugarplum-vm-gc.sh" >/dev/null
kept logs/dock-20200101-000000.aaaaaa prefix-apple-lsd stage/darling.tar.zst

# The desktop session's scripts count too.
for process in 'darlingserver /x 1000' 'bash /home/u/sugarplum-work/stage/sugarplum-vm-dock.sh' 'bash /opt/sugarplum/payload/runtime/desktop.sh /l' \
    'python3 /opt/sugarplum/payload/runtime/keyboard-layout.py us /p' '/bin/bash /usr/local/bin/sugarplum-session'; do
    echo "$process" >"$tmp/ps"
    rc=0; bash "$here/sugarplum-vm-gc.sh" --apply >/dev/null 2>&1 || rc=$?
    [[ $rc == 3 ]] || fail "with '$process' the exit status is $rc"
done
kept prefix-apple-lsd prefix-apple-db/var/log/libtrace_messages.log

echo 'bash -c bash sugarplum-vm-gc.sh --apply' >"$tmp/ps"
touch "$tmp/locked"
printf 'token\tagent=Somebody\tcommand=just vm-test paired\n' >"$tmp/.sugarplum-vm.lock"
rc=0; out=$(bash "$here/sugarplum-vm-gc.sh" --apply 2>&1) || rc=$?
[[ $rc == 3 && $out == *'agent=Somebody, command=just vm-test paired'* ]] || fail "a taken lock: exit status $rc, $out"
kept prefix-apple-lsd prefix-apple-db/var/log/libtrace_messages.log
rm "$tmp/locked"
bash "$here/sugarplum-vm-gc.sh" --apply >/dev/null
gone logs/dock-20200101-000000.aaaaaa logs/native-events-20200101-000000.dddddd/incomplete-prefix \
    prefix-apple-db/var/log/libtrace_messages.log prefix-apple-db/var/log/asl/a.asl \
    prefix-calculator-vm/private/var/log/libtrace_messages.log prefix-calculator-vm/private/var/log/asl/a.asl \
    prefix-apple-lsd prefix-apple-lsd.workdir prefix-mixed-skylight check.AbC123 stage/darling.tar.zst stage/SkyLight.pre69
kept elsewhere/log/system.log prefix-calculator-vm prefix-memory-entry logs/dock-20200102-000000.bbbbbb logs/finder-20200101-000000.cccccc logs/native-events-20200101-000000.dddddd \
    logs/session-20200101-000000.eeeeee logs/session-20990101-000000.ffffff prefix-apple-db/System/x \
    prefix-apple-desktop/var/log/libtrace_messages.log prefix-apple-db/var/log/apple-db.stderr prefix-mine prefix-apple-skylight/System/x stage/mine stage/finder-images.txt media/dyld/cache
gone $state/logs/session-20200102-000000.bbbbbb $prefix/var/log/system.log
gone prefix-finder/var/log/system.log
kept prefix-finder prefix-finder.set-aside/0123456789abcdef/usr/lib/libmine.dylib prefix-finder.set-aside-2/0123456789abcdef/usr/lib/libmine.dylib \
    prefix-finder.before-images/var/log/system.log $prefix.set-aside/0123456789abcdef/usr/lib/libmine.dylib $prefix.before-images/var/log/system.log
kept $state/logs/session-20200101-000000.aaaaaa $state/logs/session-20200103-000000.cccccc $prefix/Users/me/Documents/system.log
[[ ! -e $tmp/tmp/sugarplum/logs/layer-readback-1.log ]] || fail 'kept a log in /tmp'
echo 'sugarplum-vm-gc: OK'
