#!/usr/bin/env bash
# Offline checks (any host with GNU coreutils) of runtime/prefix.sh, with an image of made-up files (image-inputs.sh) and a fake darling:
#  1. a prefix is made if there is none, and one that has nothing to move is left alone;
#  2. an update of the image keeps every file of the user. What hides a file of the image is moved aside, also with the same image;
#  3. a prefix of the time when it had the whole system in it is converted. The old one stays, untouched;
#  4. a failure or an interruption at any point leaves the old prefix, and the next run goes on;
#  5. what it refuses: other folders, paths that are no prefix, a session that runs, a missing image.
# Also when the LaunchServices database is discarded (daemons.sh), and how the OpenCL files are
# chosen from the installer and prepared for the image (the second on macOS).
# Needs Bash 5, zstd and GNU tar. The extended attributes and the files that an overlay has for deleted ones are only tested on Linux, the
# latter only as root and on a file system that takes them:
#   docker run --rm --tmpfs /t:exec -e TMPDIR=/t -v "$PWD:/repo:ro" IMAGE bash /repo/harness/tests/test-prefix.sh
# shellcheck disable=SC2016
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
runtime=$(cd "$here/../../runtime" && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'chmod -R u+rwx "${tmp:?}"; rm -rf "${tmp:?}"' EXIT
fail() { echo "FAIL: $*" >&2; [[ ! -s $tmp/out ]] || tail -20 "$tmp/out" >&2; exit 1; }
unset "${!SUGARPLUM_@}" "${!XDG_@}" DPREFIX
work=$tmp/home/state payload=$tmp/payload apple=$tmp/apple current=$tmp/current
export HOME=$tmp/home FAKE=$tmp/fake TMPDIR=$tmp SUGARPLUM_RUNTIME_STATE=$work SUGARPLUM_RUNTIME_PAYLOAD=$payload SUGARPLUM_RUNTIME_APPLE=$apple SUGARPLUM_RUNTIME_CURRENT=$current
mkdir -p "$tmp/bin" "$work" "$FAKE" "$tmp/gone"
# Takes a file or a folder away. Nothing is deleted before the end.
aside() { mv -T -- "$1" "$(mktemp -d "$tmp/gone/XXXXXX")/x"; }
# shellcheck source=harness/tests/image-inputs.sh
source "$here/image-inputs.sh"
make_payload "$payload"
make_apple "$apple"
pin "$payload" "$apple"
make_image "$payload" "$apple" "$current"
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
# What Darling writes in a prefix at its first boot, and on top of the image at every boot. $FAKE/hang makes that take forever, and
# $FAKE/fail makes it fail.
cat > "$tmp/bin/darling-stand-in" <<'SH'
#!/usr/bin/env bash
echo "$1 $DPREFIX" >> "$FAKE/calls"
if [[ -e /dev/fd/8 || -e /dev/fd/9 ]]; then echo "$1" >> "$FAKE/has-a-lock"; fi
[[ $1 == shell ]] || exit 0
[[ ! -e $FAKE/fail ]] || exit 1
a=$DPREFIX/System/Library/Security/Certificates.bundle/Contents/Resources
mkdir -p "$a" "$DPREFIX"/{Library/{Keychains,Preferences},Applications,Volumes,usr/local/share,private/{etc,var/{db,log,tmp}},System/Library/CoreServices,Users/carol/{Documents,Library/Preferences},Users/Shared} "$DPREFIX.workdir/work"
echo x | tee "$a/certsIndex.data" "$a/certsTable.data" "$DPREFIX/Library/Keychains/System.keychain" "$DPREFIX/.init" > "$DPREFIX/private/etc/hosts"
echo booted | tee "$DPREFIX/System/Library/CoreServices/SystemVersion.plist" > "$DPREFIX/Library/Preferences/.GlobalPreferences.plist"
echo new > "$DPREFIX/Users/carol/new-prefix"
ln -sfn private/var "$DPREFIX/var"
if [[ -e $FAKE/hang ]]; then echo "$$" > "$FAKE/hanging"; exec sleep 300; fi
exit 0
SH
chmod +x "$tmp/bin/"*
export PATH=$tmp/bin:$PATH
# shellcheck source=runtime/prefix.sh
source "$runtime/prefix.sh"
prefix=$work/prefix-test

# --- the LaunchServices database --------------------------------------------------------------------------------------
# shellcheck source=runtime/daemons.sh
source "$runtime/daemons.sh"
db=$tmp/database
# A database is kept until the shim or CoreTypes changes, and one of unknown origin is not. Nothing else is deleted.
vault=$db/0/com.apple.LaunchServices.dv
store=$vault/com.apple.LaunchServices-2549-v2.csstore
mkdir -p "$vault"
echo shim1 > "$db/shim"; echo info1 > "$db/info"
echo keep | tee "$vault/other.csstore" "$vault/com.apple.LaunchServices-notes.txt" "$db/0/com.apple.LaunchServices-1.csstore" > /dev/null
renewed() { # yes or no: whether a database that is there now is discarded
    touch "$store" "$vault/com.apple.LaunchServices-2549-v2(1~).csstore"
    discard_old_database "$vault" "$db/shim" "$db/info" > /dev/null
    if [[ -e $store || -e "$vault/com.apple.LaunchServices-2549-v2(1~).csstore" ]]; then echo no; else echo yes; fi
}
[[ $(renewed) == yes ]] || fail 'a database without a record of its inputs is kept'
[[ $(renewed) == no ]] || fail 'a database with the same inputs is discarded'
echo shim2 > "$db/shim"
[[ $(renewed) == yes && $(renewed) == no ]] || fail 'another shim does not discard the database once'
echo info2 > "$db/info"
[[ $(renewed) == yes && $(renewed) == no ]] || fail 'another CoreTypes does not discard the database once'
[[ $(ls "$vault" | grep -c -e '^other.csstore$' -e '^com.apple.LaunchServices-notes.txt$') == 2 && -s $db/0/com.apple.LaunchServices-1.csstore ]] || fail 'more than the database was deleted'
[[ $(ls "$vault" | wc -l) -eq 4 ]] || fail 'the record of the inputs is in the vault'
if (rm "$db/info"; discard_old_database "$vault" "$db/shim" "$db/info") > /dev/null 2>&1; then fail 'a missing CoreTypes is accepted'; fi
[[ -e $store ]] || fail 'a missing CoreTypes discards the database'

# --- 1. a new prefix, and the same image ------------------------------------------------------------------------------
ensure() { status=0; prefix_ensure "$prefix" > "$tmp/out" 2>&1 || status=$?; }
state_of() { prefix_state "${1:-$prefix}" "$(prefix_image)" 2>/dev/null || true; }
# But for Darling's own folder, which has to stay.
beside() { (cd "$work" && find . -mindepth 1 -maxdepth 1 -name 'prefix-test.*' ! -name prefix-test.workdir | LC_ALL=C sort | xargs); }
# Everything about the files of a folder.
listing() { (cd "$1" && find . -exec stat -c '%N %a %s %Y %i' {} + && find . -type f -exec sha256sum {} +) | LC_ALL=C sort; }
# The same without the marker, which also changes the time of the folder it is in.
without_marker() { listing "$prefix" | grep -vE "image-prefix|^'?\.'? "; }
[[ $(state_of) == missing ]] || fail 'the state of a missing prefix'
ensure
((status == 0)) || fail "a new prefix: status $status"
[[ $(cat "$prefix/.sugarplum-image-prefix") == "version 1"$'\n'"image $(prefix_image)" && $(state_of) == ok && $(stat -c %a "$prefix") == 700 && -z $(beside) ]] || fail "the new prefix: $(ls -la "$prefix") $(beside)"
[[ ! -e $prefix/usr/lib && ! -e $prefix/System/Applications ]] || fail 'there is a part of the system in the prefix'
[[ $(cut -d' ' -f1 "$FAKE/calls" | xargs) == 'shell shutdown' ]] || fail "what Darling was asked: $(cat "$FAKE/calls")"
before=$(listing "$prefix")
: > "$FAKE/calls"
ensure
[[ $status == 0 && $(listing "$prefix") == "$before" && $(cat "$FAKE/calls") == "shutdown $prefix" && ! -s $tmp/out && -z $(beside) ]] || fail 'a prefix of the same image was touched'
[[ $(bash "$runtime/prefix.sh" check "$prefix") == ok && $(bash "$runtime/prefix.sh" check || true) == missing ]] || fail 'prefix.sh check'

# --- 2. an update -----------------------------------------------------------------------------------------------------
# The files that were lost when an update made the prefix anew.
mine() { # PREFIX: the user's files in there
    put 'a report' "$1/Users/Shared/report.txt"
    put 'an app' "$1/Applications/MyApp.app/Contents/MacOS/MyApp"
    chmod 755 "$1/Applications/MyApp.app/Contents/MacOS/MyApp"
    put 'a setting' "$1/Library/Preferences/org.example.plist"
    put 'a letter' "$1/Users/carol/Documents/a b.txt"
    chmod 640 "$1/Users/carol/Documents/a b.txt"
    put 'a tool' "$1/usr/local/bin/tool"
    put 'an option' "$1/opt/thing/file"
    put 'a plugin' "$1/Library/Audio Plug-Ins/x/y"
}
still_mine() { # PREFIX WHAT
    [[ $(cat "$1/Users/Shared/report.txt" "$1/Applications/MyApp.app/Contents/MacOS/MyApp" "$1/Library/Preferences/org.example.plist" "$1/Users/carol/Documents/a b.txt" \
        "$1/usr/local/bin/tool" "$1/opt/thing/file" "$1/Library/Audio Plug-Ins/x/y") == $'a report\nan app\na setting\na letter\na tool\nan option\na plugin' &&
        $(stat -c %a "$1/Users/carol/Documents/a b.txt" "$1/Applications/MyApp.app/Contents/MacOS/MyApp" | xargs) == '640 755' ]] || fail "$2: a file of the user is lost or changed"
}
update() { echo "library $1" > "$payload/overlays/usr/lib/libdarling_crash_trace.dylib"; make_image "$payload" "$apple" "$current"; } # TEXT
broken() { # PROGRAM CONDITION: it fails then
    printf '#!/usr/bin/env bash\nif %s; then exit 1; fi\nexec %q "$@"\n' "$2" "$(type -P "$1")" > "$tmp/bin/$1"
    chmod +x "$tmp/bin/$1"
    hash -r
}
whole() { command -p rm "${tmp:?}/bin/$1"; hash -r; }
mine "$prefix"
jobs=System/Library/LaunchDaemons
declared=("$jobs"/{com.apple.runningboard,com.apple.iconservices.iconservicesagent,org.sugarplum.{mach-relay,render-server}}.plist private/var/db/file System/Library/Caches/x)
for f in "${declared[@]}"; do put declared "$prefix/$f"; done
before=$(without_marker)
update 1
[[ $(state_of) == 'other image' ]] || fail "the state after an update: $(state_of)"
ensure
[[ $status == 0 && $(state_of) == ok && $(without_marker) == "$before" && -z $(beside) ]] || fail "an update: $(diff <(echo "$before") <(without_marker))"
still_mine "$prefix" 'an update'
# Files that hide one of the image.
hiding=(usr/lib/libdarling_crash_trace.dylib System/Library/CoreServices/Finder.app/Contents/MacOS/Finder "$jobs/com.apple.lsd.plist")
for image in 'the same image' 'another image'; do
    for f in "${hiding[@]}"; do put "old $f" "$prefix/$f"; done
    put 'a file where the image has a folder' "$prefix/System/Library/Keyboard Layouts"
    mkdir -p "$prefix/usr/libexec/lsd" # and the other way around
    put 'in the same folder, but nothing of the image' "$prefix/usr/lib/mine.dylib"
    ln -s /elsewhere "$prefix/usr/share"
    if [[ $image == another* ]]; then update 2; fi
    : > "$FAKE/calls"
    ensure
    aside=$prefix.set-aside/$(prefix_image)
    ((status == 0)) && [[ $(state_of) == ok && $(cat "$FAKE/calls") == "shutdown $prefix" ]] || fail "files that hide one of $image: status $status"
    for f in "${hiding[@]}"; do [[ ! -e $prefix/$f && $(cat "$aside/$f") == "old $f" ]] && grep -qF "moved $f, which hid" "$tmp/out" || fail "$image: $f was not moved aside"; done
    [[ -f "$aside/System/Library/Keyboard Layouts" && -d $aside/usr/libexec/lsd && -L $aside/usr/share && ! -e $prefix/usr/libexec/lsd && ! -L $prefix/usr/share ]] || fail "$image: files of another type"
    [[ $(cat "$prefix/usr/lib/mine.dylib") == 'in the same folder'* && $(grep -c moved "$tmp/out") == 6 ]] || fail "$image: too much was moved: $(cat "$tmp/out")"
    for f in "${declared[@]}"; do [[ $(cat "$prefix/$f") == declared ]] || fail "$f was moved aside, though the prefix may have it"; done
    [[ $(cat "$prefix/System/Library/CoreServices/SystemVersion.plist") == booted ]] || fail "Darling's own file was moved aside"
    still_mine "$prefix" "files that hide one of $image"
done
before=$(listing "$prefix")
ensure
[[ $status == 0 && $(listing "$prefix") == "$before" && ! -s $tmp/out ]] || fail 'a prefix that has nothing to move any more was touched'
# One that cannot be moved does not stop the user, and is tried again.
put stuck "$prefix/usr/lib/dyld"
put other "$prefix/usr/sbin/iokitd"
update 3
if ((EUID != 0)); then
    chmod 500 "$prefix/usr/lib"
    ensure
    [[ $status == 0 && $(state_of) == 'other image' && -e $prefix/usr/lib/dyld && ! -e $prefix/usr/sbin/iokitd ]] && grep -q 'could not move usr/lib/dyld' "$tmp/out" || fail "a file that cannot be moved: status $status"
    chmod 755 "$prefix/usr/lib"
fi
ensure
[[ $status == 0 && $(state_of) == ok && ! -e $prefix/usr/lib/dyld ]] || fail 'the file is not moved the next time'
# A folder that cannot be read does not keep the rest from being moved, before it and after it.
if ((EUID != 0)); then
    unreadable() { # STATE
        mkdir -p "$prefix/usr/libexec/lsd"
        put before "$prefix/usr/lib/libdarling_crash_trace.dylib"
        put after "$prefix/usr/sbin/iokitd"
        chmod 000 "$prefix/usr/libexec"
        ensure
        chmod 755 "$prefix/usr/libexec"
        [[ $status == 0 && $(state_of) == "$1" && ! -e $prefix/usr/lib/libdarling_crash_trace.dylib && ! -e $prefix/usr/sbin/iokitd && -e $prefix/usr/libexec/lsd ]] &&
            grep -q 'could not look at usr/libexec: Permission denied' "$tmp/out" && grep -q "going on with $prefix" "$tmp/out" || fail "a folder that cannot be read: status $status"
    }
    unreadable ok
    update unreadable
    unreadable 'other image'
    ensure
    [[ $status == 0 && $(state_of) == ok && ! -e $prefix/usr/libexec/lsd ]] || fail 'the folder is not looked at the next time'
fi
# What a power loss can leave of the marker says nothing about the prefix.
for left in '' '\0\0\0\0' 'version' 'something else\n'; do
    # shellcheck disable=SC2059 # the bytes
    printf "$left" > "$prefix/.sugarplum-image-prefix"
    [[ $(state_of) == 'other image' ]] || fail "the state with the marker '$left': $(state_of)"
    ensure
    [[ $status == 0 && $(state_of) == ok ]] || fail "the marker '$left': status $status"
done
# The new marker gets its name only when it is on the disk.
before=$(cat "$prefix/.sugarplum-image-prefix")
update marker
broken sync true
ensure
whole sync
[[ $status != 0 && $(cat "$prefix/.sugarplum-image-prefix") == "$before" ]] || fail "a disk that does not take the marker: status $status"
ensure
((status == 0)) || fail 'the marker the next time'
# The same image a second time, after another: what was moved aside for it the first time is not overwritten.
put stuck "$prefix/usr/lib/dyld"
ensure
put again "$prefix/usr/lib/dyld"
echo "version 1"$'\n'"image 0123456789abcdef" > "$prefix/.sugarplum-image-prefix"
ensure
[[ $status == 0 && $(cat "$prefix.set-aside/$(prefix_image)/usr/lib/dyld" "$prefix.set-aside/$(prefix_image)-2/usr/lib/dyld" | xargs) == 'stuck again' ]] || fail 'a file that was moved aside before is lost'
if ((EUID == 0)) && [[ $(uname -s) == Linux ]] && mknod "$tmp/whiteout" c 0 0 2>/dev/null; then
    mv "$tmp/whiteout" "$prefix/usr/sbin/iokitd"
    ensure
    [[ $status == 0 && ! -e $prefix/usr/sbin/iokitd && -c $prefix.set-aside/$(prefix_image)/usr/sbin/iokitd ]] || fail 'a deleted file of the image stays deleted'
    mknod "$prefix/usr/lib/dyld" c 0 0
    update whiteout
    ensure
    [[ $status == 0 && ! -e $prefix/usr/lib/dyld && -c $prefix.set-aside/$(prefix_image)/usr/lib/dyld ]] || fail 'a deleted file stays deleted after an update'
    mknod "$prefix/usr/lib/not-in-the-image" c 0 0
    ensure
    [[ $status == 0 && -c $prefix/usr/lib/not-in-the-image && ! -s $tmp/out ]] || fail 'the mark of a file that the image lacks was moved'
    echo 'whiteout ok'
fi
echo 'update ok'

# --- 3. an old prefix -------------------------------------------------------------------------------------------------
clear_away() { local each; for each in "$prefix" "$prefix".*; do if [[ -e $each ]]; then aside "$each"; fi; done; }
old_prefix() { # as prefix.sh made them: the whole system, and the user's files
    DPREFIX=$prefix darling-stand-in shell uname
    aside "$prefix/Users/carol/new-prefix"
    echo 'layer=finder version=3' > "$prefix/.sugarplum-prefix"
    put 'an old library' "$prefix/usr/lib/libdarling_crash_trace.dylib"
    put 'an old wrapper' "$prefix/usr/local/libexec/apple-launchservicesd.sh"
    put 'an old layout' "$prefix/System/Library/Keyboard Layouts/German.keylayout"
    put 'an old app' "$prefix/System/Applications/Calculator.app/Contents/MacOS/Calculator"
    mine "$prefix"
    echo 'my setting' > "$prefix/Library/Preferences/.GlobalPreferences.plist"
    put cache "$prefix/Users/carol/Library/Caches/x"
    put cache "$prefix/Library/Caches/x"
    put 'not a cache' "$prefix/Users/carol/Documents/Library/Caches/x"
    put log "$prefix/private/var/log/system.log"
    ln -s /Volumes/SystemRoot/elsewhere "$prefix/Users/carol/link"
    ln "$prefix/Users/Shared/report.txt" "$prefix/Users/carol/same report.txt"
    mkdir "$prefix/Users/carol/versions.genstore"
    touch "$prefix/Users/carol/versions.genstore/old"
    chmod 500 "$prefix/Users/carol/versions.genstore"
    touch -d '2021-02-03 04:05:06' "$prefix/Users/Shared/report.txt" "$prefix/Users/carol/Documents"
}
clear_away
old_prefix
# Python has these only on Linux.
attribute() { python3 -I -c 'import os, sys; path, *value = sys.argv[1:]; print(os.setxattr(path, "user.test", value[0].encode()) if value else os.getxattr(path, "user.test").decode())' "$@" 2>/dev/null; }
has_attributes=0
if attribute "$prefix/Users/Shared/report.txt" value > /dev/null; then has_attributes=1; fi
[[ $(state_of) == old ]] || fail "the state of an old prefix: $(state_of)"
before=$(listing "$prefix")
ensure
((status == 0)) && [[ $(state_of) == ok && -f $prefix/.sugarplum-image-prefix && ! -e $prefix/.sugarplum-prefix ]] || fail "an old prefix: status $status"
still_mine "$prefix" 'an old prefix'
[[ $(listing "$prefix.before-images") == "$before" ]] || fail "the old prefix was changed: $(diff <(echo "$before") <(listing "$prefix.before-images") | head -5)"
[[ $(beside) == ./prefix-test.before-images ]] || fail "beside the prefix: $(beside)"
[[ ! -e $prefix/usr/lib && ! -e $prefix/usr/local/libexec && ! -e $prefix/System/Applications && ! -e "$prefix/System/Library/Keyboard Layouts" ]] || fail 'the old system came along'
[[ $(cat "$prefix/Library/Preferences/.GlobalPreferences.plist") == 'my setting' ]] || fail 'the old setting does not win'
[[ ! -e $prefix/Users/carol/Library/Caches && ! -e $prefix/Library/Caches && ! -e $prefix/private/var/log/system.log && ! -e $prefix/Users/carol/new-prefix ]] || fail 'the new prefix has more than it should'
[[ -s $prefix/Users/carol/Documents/Library/Caches/x && $(readlink "$prefix/Users/carol/link") == /Volumes/SystemRoot/elsewhere && -e $prefix/Users/carol/versions.genstore/old &&
    $(stat -c %a "$prefix/Users/carol/versions.genstore") == 500 && $(stat -c %y "$prefix/Users/Shared/report.txt" "$prefix/Users/carol/Documents" | cut -c1-19 | sort -u) == '2021-02-03 04:05:06' &&
    "$prefix/Users/Shared/report.txt" -ef "$prefix/Users/carol/same report.txt" && ! "$prefix/Users/Shared/report.txt" -ef "$prefix.before-images/Users/Shared/report.txt" ]] || fail 'modes, times or links'
if ((has_attributes)); then [[ $(attribute "$prefix/Users/Shared/report.txt") == value ]] || fail 'an extended attribute is lost'; echo 'attributes ok'; fi
for words in 'carried over Users/Shared' 'carried over Applications/MyApp.app' "the old prefix is $prefix.before-images" 'such as private/var and private/etc, is only in the old one'; do grep -qF "$words" "$tmp/out" || fail "it does not say: $words"; done
# The name is taken.
aside "$prefix"
old_prefix
ensure
[[ $status == 0 && -d $prefix.before-images && -d $prefix.before-images-2 ]] || fail 'a second old prefix'
echo 'conversion ok'

# --- 4. failures ------------------------------------------------------------------------------------------------------
fresh_old() { clear_away; old_prefix; before=$(listing "$prefix"); }
untouched() { [[ $status != 0 && $(listing "$prefix") == "$before" && $(state_of) == old && -z $(beside) ]] || fail "$1: status $status, $(beside), $(diff <(echo "$before") <(listing "$prefix") | head -3)"; }
fresh_old
touch "$FAKE/fail"
ensure
untouched 'Darling does not start'
aside "$FAKE/fail"
if ((EUID != 0)); then
    chmod 000 "$prefix/Users/Shared/report.txt"
    before=$(listing "$prefix" 2>/dev/null || true)
    ensure
    [[ $status != 0 && $(listing "$prefix" 2>/dev/null || true) == "$before" && -z $(beside) ]] &&
        grep -qF "cannot read $prefix/Users/Shared/report.txt: Permission denied. Make it readable, or move it out of $prefix, and log in again" "$tmp/out" || fail 'a file that cannot be read'
    chmod 644 "$prefix/Users/Shared/report.txt"
fi
for folder in Users/carol Users; do
    mv "$prefix/$folder" "$tmp/real"
    ln -s "$tmp/real" "$prefix/$folder"
    before=$(listing "$prefix")
    ensure
    untouched "a link in the place of $folder"
    grep -q 'is not a folder' "$tmp/out" || fail "a link in the place of $folder: the reason is not said"
    aside "$prefix/$folder"
    mv "$tmp/real" "$prefix/$folder"
done
before=$(listing "$prefix")
broken mv '[[ $1 == --exchange ]]'
ensure
whole mv
untouched 'an exchange that fails'
broken sync true
ensure
whole sync
untouched 'a disk that does not take the new prefix'
# It is killed as Darling makes the new prefix. The next run removes that one.
touch "$FAKE/hang"
bash -c 'source "$1"; prefix_ensure "$2"' _ "$runtime/prefix.sh" "$prefix" > "$tmp/out" 2>&1 &
pid=$!
for _ in {1..200}; do [[ -s $FAKE/hanging ]] && break; sleep .05; done
# shellcheck disable=SC2046 # one word for each
kill -KILL "$pid" $(pgrep -f "$runtime/prefix.sh fill $prefix") "$(cat "$FAKE/hanging")" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
aside "$FAKE/hang"
[[ $(listing "$prefix") == "$before" && $(beside) == *prefix-test.new-* ]] || fail 'a run that was killed'
# It is killed between the exchange and the new name for the old prefix, which has the name of an unfinished one then.
broken mv '[[ $1 == -T && $3 == *.before-images ]]'
ensure
whole mv
((status == 0)) && [[ $(state_of) == ok ]] || fail "without the new name: status $status"
stranded=$(cd "$work" && ls -d prefix-test.new-??????/.sugarplum-prefix)
[[ $(wc -l <<< "$stranded") -eq 1 ]] || fail "the old prefix is not where it was put: $stranded"
prefix_remove_copies "$prefix" 2> "$tmp/out"
[[ $(beside) == ./prefix-test.before-images && $(listing "$prefix.before-images") == "$before" ]] || fail "the old prefix is lost: $(beside)"
still_mine "$prefix" 'after the failures'
[[ ! -e $FAKE/has-a-lock ]] || fail 'Darling got a lock'
echo 'failures ok'

# --- 5. refusals ------------------------------------------------------------------------------------------------------
refused() { [[ $status != 0 && $(listing "$prefix") == "$before" ]] && grep -qF "$2" "$tmp/out" || fail "$1: status $status"; } # WHAT WORDS
busy() { # COMMAND...: while a session runs
    local session
    mkdir -p "$work/session"
    sleep 30 &
    session=$!
    echo "$session" > "$work/session/windowserver.pid"
    "$@"
    kill "$session"
    aside "$work/session/windowserver.pid"
}
before=$(listing "$prefix")
busy ensure
((status == 0)) || fail 'a session does not matter to a prefix that is ready'
# Darling has the prefix then, and it is not looked at.
put old "$prefix/usr/lib/dyld"
: > "$FAKE/calls"
busy ensure
[[ $status == 0 && -e $prefix/usr/lib/dyld && ! -s $FAKE/calls && ! -s $tmp/out ]] || fail "the prefix of a session that runs was touched: status $status"
ensure
[[ $status == 0 && ! -e $prefix/usr/lib/dyld ]] || fail 'the file after the session'
before=$(listing "$prefix")
update 4
busy ensure
refused 'an update during a session' 'a Sugarplum session is running'
ensure
((status == 0)) || fail 'the update after the session'
fresh_old
busy ensure
refused 'an old prefix during a session' 'a Sugarplum session is running'
aside "$prefix/.sugarplum-prefix"
before=$(listing "$prefix")
ensure
refused 'a folder of unknown origin' 'was not made by prefix.sh'
[[ $(state_of) == unknown ]] || fail 'the state of a folder of unknown origin'
echo 'version 2' > "$prefix/.sugarplum-image-prefix"
before=$(listing "$prefix")
ensure
refused 'a prefix of a later version' 'was made by another version of Sugarplum'
# Only an absolute path to a folder with a name for a prefix is one.
ln -s "$prefix" "$work/prefix-link"
for bad in prefix-relative /etc "$work/session" "$work/prefix-link"; do
    if out=$(prefix_ensure "$bad" 2>&1) || [[ $out != *'refusing prefix path'* ]]; then fail "the path $bad: $out"; fi
done
aside "$current"
ensure
refused 'no image' 'does not lead to a system image'
echo 'refusals ok'

# --- the installer's files --------------------------------------------------------------------------------------------
storage=System/Library/PrivateFrameworks/GenerationalStorage.framework
# The folders of the frameworks: what is on disk beside the cache, without the daemons in Support.
eval "$(sed -n '/^framework_pattern() {/,/^}/p' "$here/../tools/extract-bootstrap-media.sh")"
wanted=("$storage"/{Resources,Versions/Current,Versions/A/Resources/Info.plist})
got=$(printf '%s\n' "${wanted[@]}" "$storage"/Versions/A/{Support/revisiond,_CodeSignature/CodeResources} | grep -E "$(framework_pattern)")
[[ $got == "$(printf '%s\n' "${wanted[@]}")" ]] || fail "the files of GenerationalStorage: $got"

# What the installer's OpenCL files are chosen with, on paths as ipsw lists them. The files of the CPU and the frameworks' links:
eval "$(sed -n '/^opencl_pattern() {/,/^}/p' "$here/../tools/extract-bootstrap-media.sh")"
cl=System/Library/Frameworks/OpenCL.framework gl=System/Library/Frameworks/OpenGL.framework
wanted=("$cl"/{Libraries,Resources,Versions/Current} "$gl"/{Libraries,Resources,Versions/Current}
    "$cl"/Versions/A/Libraries/{ImageFormats/float_i,ImageFormats/unorm8_bgra,libCLVMCPUPlugin,Vectorizer}.dylib
    "$cl"/Versions/A/Resources/{Info.plist,version.plist,cl_kernel.x86_64.pch,cl_kernel.x86_64.fmath.pch,runtime.x86_64.bc}
    "$cl"/Versions/A/lib/clang/3.2/include/cl_kernel{,_shared}.h
    "$gl"/Versions/A/{Resources/cvmsConfig.plist,Libraries/3425AMD/libCoreVMClient.mono.dylib})
unwanted=("$cl"/Versions/A/Libraries/{openclc,AMDil.dylib,libCLVMAMDilPlugin.dylib,libCLVMIGCPlugin.dylib,NVPTX.dylib}
    "$cl"/Versions/A/Resources/{cl_kernel.i386.pch,cl_kernel.amd64.pch,runtime.arm64.bc,runtime.igil64.bc,BridgeSupport/OpenCL.bridgesupport}
    "$cl"/Versions/A/{OpenCL,_CodeSignature/CodeResources} "$gl"/Versions/A/Libraries/{CVMServer,3600/libCoreVMClient.mono.dylib,3425AMD/CVMCompiler}
    "$gl"/Versions/A/Resources/Info.plist System/Library/LaunchDaemons/com.apple.cvmsServ.plist "Other/$cl/Libraries")
chosen=$(printf '%s\n' "${wanted[@]}" "${unwanted[@]}" | grep -E "$(opencl_pattern)")
[[ $chosen == "$(printf '%s\n' "${wanted[@]}")" ]] || fail "the OpenCL files are chosen wrongly: $(diff <(printf '%s\n' "${wanted[@]}") - <<< "$chosen")"

# OpenGL's client without a daemon goes where the framework opens it, and links the LLVM that OpenCL uses.
clt=/Library/Developer/CommandLineTools/usr/bin
if [[ -x $clt/install_name_tool ]]; then
    prepared() { # MEDIA TREE: in a shell of its own, because die ends it
        bash -c 'set -Eeuo pipefail; here=$1 root=$1; die() { echo "$*" >&2; exit 1; }; . "$1/../vm/vm-trees.sh"; prepare_opencl "$2" "$3"' _ "$here" "$@" 2>/dev/null
    }
    libraries=$gl/Versions/A/Libraries media=$tmp/media
    client_linking() { # LIBRARY: a client that links an LLVM with this install name
        rm -rf "$media" "$tmp/tree"
        mkdir -p "$media/$libraries/3425AMD"
        echo 'int llvm(void) { return 0; }' > "$tmp/llvm.c"
        echo 'int llvm(void); int client(void) { return llvm(); }' > "$tmp/client.c"
        local cc=("$clt/clang" -arch x86_64 -mmacosx-version-min=11.0 -isysroot "$clt/../../SDKs/MacOSX.sdk" -dynamiclib)
        "${cc[@]}" -install_name "$1" -o "$tmp/llvm.dylib" "$tmp/llvm.c"
        "${cc[@]}" -o "$media/$libraries/3425AMD/libCoreVMClient.mono.dylib" "$tmp/client.c" "$tmp/llvm.dylib"
    }
    client_linking "/$libraries/3425AMD/libLLVMContainer.dylib"
    before=$(sha256sum < "$media/$libraries/3425AMD/libCoreVMClient.mono.dylib")
    prepared "$media" "$tmp/tree" || fail 'the OpenCL files were not prepared'
    links=$("$clt/otool" -L "$tmp/tree/$libraries/libCoreVMClient.mono.dylib")
    [[ $links == *"/$libraries/libLLVMContainer.dylib "* && $links != *3425AMD/libLLVMContainer* ]] || fail "the client links: $links"
    [[ ! -e $tmp/tree/$libraries/3425AMD ]] || fail 'the folder that the client came from is left'
    [[ $(sha256sum < "$media/$libraries/3425AMD/libCoreVMClient.mono.dylib") == "$before" ]] || fail 'the extracted client was changed'
    client_linking "/$libraries/3600/libLLVMContainer.dylib"
    if prepared "$media" "$tmp/tree"; then fail 'a client that links another LLVM was accepted'; fi
    rm -r "$media" "$tmp/tree"
    mkdir -p "$media/$libraries/3425AMD"
    if prepared "$media" "$tmp/tree"; then fail 'OpenCL files without the client were accepted'; fi
fi
echo 'prefix: ok'
