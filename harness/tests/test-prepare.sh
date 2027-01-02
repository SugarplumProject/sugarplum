#!/usr/bin/env bash
# Offline tests (no VM, no Darling) of runtime/prepare.sh, which gets a user's prefix ready at every login, with all the real
# scripts of runtime/ behind it, an image of made-up files (image-inputs.sh), and a fake darling, for a user named carol:
#  1. the first login makes the prefix, with the user's jobs, in folders that the user can write in, and the second changes nothing;
#  2. after an update of the image the user has the same prefix, with all that was in it, and an old one is converted;
#  3. an image that is not the one of the installed files is refused, and a failure leaves the old prefix as it was;
#  4. a signal ends it at once, with all that it started, and leaves no unfinished prefix, nor does a run that was killed;
#  5. it has the locks of a session for as long as it or its worker runs, and Darling does not get them;
#  6. an unfinished prefix that cannot be removed does not stop a login.
# test-prefix.sh has what is kept and moved in a prefix.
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
payload=$tmp/payload apple=$tmp/apple current=$tmp/current
jobs=System/Library/LaunchDaemons
export HOME=$tmp/home FAKE=$tmp/fake TMPDIR=$tmp SUGARPLUM_RUNTIME_PAYLOAD=$payload SUGARPLUM_RUNTIME_APPLE=$apple SUGARPLUM_RUNTIME_CURRENT=$current
mkdir -p "$HOME" "$FAKE" "$tmp/bin"
# shellcheck source=harness/tests/image-inputs.sh
source "$here/image-inputs.sh"
make_payload "$payload"
make_apple "$apple"
pin "$payload" "$apple"
make_image "$payload" "$apple" "$current"
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
# Darling makes the prefix, for its user alone, and the user's folder at the first boot, with links to the home. $FAKE/hang makes that boot take forever.
cat > "$tmp/bin/darling-stand-in" <<'STUB'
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
chmod +x "$tmp/bin/id" "$tmp/bin/darling-stand-in"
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
mapfile -t own < <(cd "$prefix/$jobs" && LC_ALL=C ls)
[[ ${own[*]} == 'com.apple.FontWorker.plist com.apple.cvmsCompAgent_x86_64.plist com.apple.cvmsCompAgent_x86_64_1.plist com.apple.fontd.useragent.plist com.apple.iconservices.iconservicesagent.plist com.apple.runningboard.plist' && -s $prefix/.sugarplum-image-prefix && -e $user/new-prefix ]] || fail "the first login: ${own[*]}"
[[ $(stat -c %a "$prefix") == 700 && $(stat -c %a "$prefix/$jobs/com.apple.runningboard.plist") == 644 && $(stat -c %a "$prefix/$jobs") == 755 ]] ||
    fail "the modes in the prefix: $(stat -c '%a %n' "$prefix" "$prefix/$jobs/com.apple.runningboard.plist" "$prefix/$jobs")"
[[ -z $(beside) ]] || fail "the first login left $(beside)"
before=$(listing)
: > "$FAKE/calls"
prepare
((status == 0)) || fail "the second login: status $status"
[[ $(listing) == "$before" ]] || fail "the second login changed $(diff <(echo "$before") <(listing) | head -5)"
[[ $(sort -u "$FAKE/calls") == 'shutdown .local/share/sugarplum/prefix' ]] || fail "the second login ran Darling: $(cat "$FAKE/calls")"
# The jobs of the relay and the render server of a session that was killed.
put job "$prefix/$jobs/org.sugarplum.mach-relay.plist"
put job "$prefix/$jobs/org.sugarplum.render-server.plist"
prepare
[[ -z $(find "$prefix/$jobs" -name 'org.sugarplum.*') ]] || fail "the jobs of an old session stay: $(ls "$prefix/$jobs")"

# --- 2. another image -----------------------------------------------------------------------------------------------
round=0
update() { round=$((round + 1)); echo "library $round" > "$payload/overlays/usr/lib/libdarling_crash_trace.dylib"; make_image "$payload" "$apple" "$current"; }
put mine "$user/Documents/a b.txt"
put report "$prefix/Users/Shared/report.txt"
put app "$prefix/Applications/MyApp.app/Contents/MacOS/MyApp"
put old "$prefix/usr/lib/libdarling_crash_trace.dylib"
mine() { [[ $(cat "$user/Documents/a b.txt" "$prefix/Users/Shared/report.txt" "$prefix/Applications/MyApp.app/Contents/MacOS/MyApp" | xargs) == 'mine report app' ]] || fail "$1: a file of the user is lost"; }
inode=$(stat -c %i "$prefix")
update
prepare
[[ $status == 0 && $(stat -c %i "$prefix") == "$inode" && ! -e $prefix/usr/lib/libdarling_crash_trace.dylib && $(beside) == "$prefix.set-aside" ]] || fail "after an update: status $status, $(beside)"
mine 'after an update'
mv "$prefix.set-aside" "$tmp/set-aside"
outdate() { # makes it one of the time when it had the whole system in it, which takes a new prefix
    mv "$prefix/.sugarplum-image-prefix" "$prefix/.sugarplum-prefix"
}
# What is written to the disk, and what is put in place, in this order.
for program in sync mv; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "$FAKE/order"\nexec %q "$@"\n' "$program" "$(command -v "$program")" > "$tmp/bin/$program"
    chmod +x "$tmp/bin/$program"
done
hash -r
outdate
: > "$FAKE/order"
prepare
((status == 0)) || fail "an old prefix: status $status"
order=$(sed -nE "s#$prefix\\.new-[^. ]{6}#NEW#g; s#$prefix#PREFIX#gp" "$FAKE/order")
[[ $order == $'mv --exchange -T NEW PREFIX\nmv -T NEW PREFIX.before-images' ]] && grep -qE "^sync -f $prefix\.new-.{6}$" "$FAKE/order" || fail "the order in which the prefix is replaced: $order"
mine 'an old prefix'
[[ $(beside) == "$prefix.before-images" ]] || fail "beside the prefix: $(beside)"
mv "$prefix.before-images" "$tmp/before-images"
: > "$FAKE/order"
prepare
if grep -q '^sync' "$FAKE/order"; then fail 'a login that makes no prefix waits for the disk'; fi
rm "${tmp:?}/bin/"{sync,mv}
hash -r

# --- 3. failures ----------------------------------------------------------------------------------------------------
inode=$(stat -c %i "$prefix")
outdate
before=$(listing)
kept() { # WHAT: the last run failed, and the prefix is as it was before
    ((status != 0)) && grep -qE '^prepare: failed with status [0-9]+' "$tmp/out" || fail "$1: status $status"
    [[ $(stat -c %i "$prefix") == "$inode" && $(listing) == "$before" ]] || fail "$1: the old prefix changed"
    [[ -z $(beside) ]] || fail "$1: left $(beside)"
}
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/sync"
chmod +x "$tmp/bin/sync"
prepare
rm "${tmp:?}/bin/sync"
hash -r
kept 'a disk that does not take the new prefix'
# An install that was cut short between the payload and the switch, or a payload that no install made.
refused() { # WHAT WORDS
    ((status != 0)) && grep -qF "$2" "$tmp/out" && [[ ! -s $FAKE/calls && $(listing) == "$before" ]] || fail "$1: status $status"
}
mv "$payload/image-id" "$tmp/image-id"
for id in '' 0123456789abcdef; do
    if [[ -n $id ]]; then echo "$id" > "$payload/image-id"; fi
    : > "$FAKE/calls"
    prepare
    refused "the payload's image ID '$id'" 'is not the one of the installed files'
done
mv "$tmp/image-id" "$payload/image-id"
mv "$current" "$tmp/link"
prepare
refused 'no image' 'does not lead to a system image'
mv "$tmp/link" "$current"
prepare
((status == 0)) && [[ $(stat -c %i "$prefix") != "$inode" ]] || fail "the login after the failures: status $status"
mine 'after the failures'
mv "$prefix.before-images" "$tmp/before-images-2"

# --- 4. signals -----------------------------------------------------------------------------------------------------
inode=$(stat -c %i "$prefix")
outdate
before=$(listing)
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
[[ $status == 0 && $(beside) == "$prefix.backup"$'\n'"$prefix.before-images"$'\n'"$prefix.new-ab" && $(cat "$user/Documents/a b.txt") == mine ]] || fail "the login after one that was killed: status $status, $(beside)"
mv "$prefix.before-images" "$tmp/before-images-3"

# --- 5. the locks ---------------------------------------------------------------------------------------------------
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

# --- 6. what does not stop a login ----------------------------------------------------------------------------------
mkdir "$prefix.new-stuck1" "$prefix.new-zzzzzz"
printf '#!/usr/bin/env bash\n[[ "$*" != *new-stuck1 ]] || { echo "rm: no" >&2; exit 1; }\nexec %q "$@"\n' "$(command -v rm)" > "$tmp/bin/rm"
chmod +x "$tmp/bin/rm"
hash -r
prepare
((status == 0)) && grep -qF "could not remove all of $prefix.new-stuck1" "$tmp/out" || fail "an unfinished prefix that cannot be removed: status $status"
[[ ! -e $prefix.new-zzzzzz && -e $prefix.new-stuck1 ]] || fail "the other unfinished prefix stays: $(beside)"
/bin/rm "$tmp/bin/rm"
hash -r
[[ ! -e $FAKE/has-a-lock ]] || fail 'Darling got a lock'
echo 'prepare: ok'
