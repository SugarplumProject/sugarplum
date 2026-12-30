#!/usr/bin/env bash
# Offline tests (no VM, no root) of runtime/install.sh with --root, made-up files of ours and of Apple's (image-inputs.sh), and an
# empty file that has the size and the UUID of the shared cache:
#  1. a first install: every file is in its place, for anybody to read and only its owner to write;
#  2. the same again changes nothing, and a changed file replaces only its own tree, without copying the cache again;
#  3. what it must not install is refused, and the installed files stay as they were;
#  4. it refuses while anybody has a session, and nobody gets one while it runs. It says who has the lock;
#  5. files that belong to a user are read with that user's rights alone;
#  6. uninstall removes what install and a setup made, also damaged images and what a run that was cut short left, and nothing else. If
#     something of that stays, it fails;
#  7. the key is never in the output or in the arguments of a program;
#  8. a changed library gives a new image and changes nothing in the old one, which stays as `previous`. Older ones go, but no folder that
#     is not an image of ours. Nothing is switched while a Darling runs, and a run that was cut short leaves a system that is all old or
#     that the next run completes;
#  9. rollback goes to the version before and back again, also if both have the same image. Only the image in use can be entered by others.
#     A run that is killed or stopped at any step of a switch leaves one of the two versions, or what the next run completes: this looks
#     at what is there before each change that it makes. An installation from before there was a
#     payload.previous is updated. Each reason to refuse that a user can do something about has its own exit code, and is the last line.
#     What a run that was cut short left takes no space from the next one;
# 10. --repair makes a damaged image that is in use again, with the same ID, from what is installed. Nothing damaged is taken over, and the
#     version before stays as it is. A run that is killed or stopped leaves the damaged one or the whole one;
# 11. with --development the installed payload says from which folder it is. That goes with it in a rollback, and is no other version.
# Needs Bash 5. If it is run as root, on Linux, 5 is done with a real other user too. After a change to how install.sh reads files,
# run it so in a container with python3 and zstd:
#   docker run --rm --init -v "$PWD:/repo:ro" IMAGE bash /repo/harness/tests/test-install.sh
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'chmod -R u+rwx "${tmp:?}"; rm -rf "${tmp:?}"' EXIT
tmp=$(cd "$tmp" && pwd -P)
fail() { echo "FAIL: $*" >&2; [[ ! -s $tmp/out ]] || tail -20 "$tmp/out" >&2; exit 1; }
root=$tmp/root payload=$tmp/given/payload apple=$tmp/given/apple key=$tmp/given/key
opt=$root/opt/sugarplum
into=$opt/apple/20G1443
cache=dyld/dyld_shared_cache_x86_64
mkdir -p "$root/proc" "$payload" "$apple/dyld" "$tmp/bin" "$tmp/aside"
# Takes a file or a folder away. Nothing is deleted before the end.
aside() { mv -T -- "$1" "$(mktemp -d "$tmp/aside/XXXXXX")/x"; }

# --- what is installed ----------------------------------------------------------------------------------------------
export TMPDIR=$tmp
# shellcheck source=harness/tests/image-inputs.sh
source "$here/image-inputs.sh"
make_payload "$payload"
make_apple "$apple"
pin "$payload" "$apple"
put compositor "$payload/bin/sugarplum-windowserver"
put library "$payload/overlays/usr/lib/liba.dylib"
chmod 775 "$payload/bin/"* "$payload/overlays"
chmod 660 "$payload/overlays/usr/lib/liba.dylib"
for t in ui opencl core finder-icons apps/Calculator.app apps/TextEdit.app; do put "file of $t" "$apple/$t/Versions/A/file"; ln -s A "$apple/$t/Versions/Current"; done
ln -s ../Versions/nowhere "$apple/ui/Versions/dangling"
sign_trees "$apple"
put 'not in the list' "$apple/daemons/other"
make_cache() { # FILE SIZE UUID-BYTES
    truncate -s "$2" "$1"
    # shellcheck disable=SC2059 # the bytes
    printf "$3" | dd of="$1" bs=1 seek=88 conv=notrunc status=none
}
uuid='\x18\x9a\x60\x52\xc4\x84\x3f\xd5\x80\xef\x60\xe6\x74\x77\x35\xc8'
make_cache "$apple/$cache" 2449473536 "$uuid"
secret=$(printf 'Kq7%.0s' {1..21})Z
printf '%s\n' "$secret" > "$key"
# shellcheck source=harness/tests/stand-ins.sh
source "$here/stand-ins.sh"
mkdir "$tmp/stand-ins"
stand_in_flock "$tmp/stand-ins"
export PATH=$PATH:$tmp/stand-ins
# Every program that the installer starts leaves its arguments in $tmp/arguments, as far as this can see them, with an @ in front if
# a user's rights are what it has (5). The scripts $tmp/at-any and $tmp/at-PROGRAM are run before it.
wrap_programs() { # PROGRAM...
    local program
    for program in "$@"; do
        # shellcheck disable=SC2016
        printf '#!%s\nprintf "%%s\\n" "${AS_OWNER:-}%s $*" >> %q\nprogram=%s\nif [[ -e %q ]]; then source %q; fi\nif [[ -e %q ]]; then source %q; fi\nexec %q "$@"\n' "$BASH" "$program" "$tmp/arguments" "$program" "$tmp/at-any" "$tmp/at-any" "$tmp/at-$program" "$tmp/at-$program" \
            "$(type -P "$program")" > "$tmp/bin/$program"
    done
    printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep" # no SDDM
    printf '#!/bin/sh\n' > "$tmp/bin/sleep" # /proc here is never late
    chmod +x "$tmp/bin/"*
    # With `plain` the installer has only these in front of the real ones if there is no script to run. That takes half the time.
    mkdir "$tmp/plain"
    cp "$tmp/bin/pgrep" "$tmp/bin/sleep" "$tmp/plain"
}
wrap_programs cp mv dd stat cmp chmod tr od mktemp python3 rm tar cat test sync flock ln touch

# shellcheck disable=SC2016
installer() {
    local programs=$tmp/bin:$tmp/plain hooks=("$tmp"/at-*)
    status=0
    if [[ -n ${plain:-} && ! -e ${hooks[0]} ]]; then programs=$tmp/plain; fi
    # Bash says here if it was killed.
    { PATH=$programs:$PATH bash -c 'echo $$ > "$0"; exec bash "$@"' "$tmp/pid" "$payload/runtime/install.sh" "$@" > "$tmp/out" 2>&1 || status=$?; } 2> /dev/null
    cat "$tmp/out" >> "$tmp/output"
}
install_all() { installer install --payload "$payload" --apple "$apple" --key "$key" --root "$root"; }
# Every file and folder, with what a replacement or a change of it would alter. The times only of files.
listing() {
    (cd "$root" && find . -path ./proc -prune -o -exec stat -c '%N %i %a %s %u' {} + && find . -path ./proc -prune -o -type f -exec stat -c '%n %Y' {} +) | LC_ALL=C sort
}

# --- 1. the first install -------------------------------------------------------------------------------------------
umask 077 # does not matter
install_all
((status == 0)) || fail "the first install: status $status"
[[ $(cat "$opt/payload/bin/sugarplum-windowserver") == compositor && $(cat "$into/ui/Versions/Current/file") == 'file of ui' && -L $into/ui/Versions/dangling &&
    $(sha256sum < "$into/daemons/lsd") == "$(sha256sum < "$apple/daemons/lsd")" && $(cat "$root/etc/sugarplum/dsmos-key") == "$secret" ]] || fail 'a file is not in its place'
[[ $(stat -c %s "$into/$cache") == 2449473536 ]] || fail 'the cache'
[[ ! -e $into/daemons/other ]] || fail "a file of Apple's that nothing needs was installed"
cmp -s "$root/usr/local/bin/sugarplum-session" "$payload/runtime/session/sugarplum-session.sh" &&
    cmp -s "$root/usr/local/share/wayland-sessions/sugarplum.desktop" "$payload/runtime/session/sddm/sugarplum.desktop" &&
    cmp -s "$root/etc/sddm.conf.d/sugarplum.conf" "$payload/runtime/session/sddm/sugarplum-sddm.conf" || fail 'the login session'
odd=$(find "$root" -path "$root/proc" -prune -o ! -type l ! -path "$root" ! -perm 755 ! -perm 644 ! -path '*/images/*/bin/darling' -exec stat -c '%a %n' {} +)
[[ -z $odd ]] || fail "modes: $odd"
[[ $(stat -c %a "$opt/payload/bin/sugarplum-windowserver" "$opt/payload/overlays/usr/lib/liba.dylib" "$root/etc/sugarplum/dsmos-key" "$root/usr/local/bin/sugarplum-session" |
    paste -sd' ' -) == '755 644 644 755' ]] || fail 'which files can be run'
[[ -z $(find "$root" -name '*.new-*') ]] || fail 'something is left over'
[[ -f $opt/lock ]] || fail 'there is no lock for the sessions'
builder() { python3 -I "$payload/runtime/image.py" "$@"; }
id=$(builder id --payload "$payload" --apple "$apple")
[[ $(readlink "$opt/current") == "images/$id" && $(cat "$opt/payload/image-id") == "$id" && ! -e $opt/previous && $(stat -c %a "$opt/images/$id") == 755 &&
    $(cat "$opt/current/libexec/darling/usr/lib/dyld") == 'our dyld-cache-probe' ]] && builder verify "$opt/current" || fail 'the image'
# Not the same file as one that the user can still write to.
[[ $(stat -c %h "$opt/payload/overlays/usr/lib/liba.dylib" "$into/$cache" "$into/daemons/lsd" | sort -u) == 1 ]] || fail 'a file has a second name'
echo 'first install ok'

# --- 2. again -------------------------------------------------------------------------------------------------------
before=$(listing)
sleep 1 # so that a new file would have another time
touch "$payload/bin/sugarplum-windowserver" "$payload/runtime/session/sddm/sugarplum-sddm.conf"
install_all
((status == 0)) && [[ $(listing) == "$before" ]] || fail "the same again: status $status, $(diff <(echo "$before") <(listing) | head -5)"
[[ $(grep -c '^unchanged ' "$tmp/out") == 8 ]] && ! grep -q '^installed ' "$tmp/out" || fail 'what it says about the same again'
inode() { stat -c %i "$1"; }
old=$(inode "$into/$cache") old_apple=$(inode "$into") old_payload=$(inode "$opt/payload")
aside "$payload/overlays/usr/lib/liba.dylib"
put new "$payload/overlays/usr/lib/libb.dylib"
install_all
[[ $status == 0 && ! -e $opt/payload/overlays/usr/lib/liba.dylib && $(cat "$opt/payload/overlays/usr/lib/libb.dylib") == new &&
    $(inode "$into") == "$old_apple" && $(inode "$opt/payload") != "$old_payload" ]] || fail 'a payload that has changed'
# Nobody else can enter the copy until it is as it has to be, whatever the modes of the given files. And after a power loss either
# the old files or the new ones are all there.
chmod 777 "$payload" "$payload/bin"
echo new >> "$payload/bin/sugarplum-mach-relay"
: > "$tmp/arguments"
# shellcheck disable=SC2016
printf 'if [[ "$*" == "-I - check"* ]]; then stat -c %%a %q.new-* >> %q; fi\n' "$opt/payload" "$tmp/modes" > "$tmp/at-python3"
install_all
rm "$tmp/at-python3"
((status == 0)) && [[ $(cat "$tmp/modes") == 700 ]] || fail "the mode of the copy: status $status, $(cat "$tmp/modes")"
order=$(sed -nE "s#$opt/payload\\.new-[A-Za-z0-9]{6}#NEW#g; s#$opt/images/[0-9a-f]{16}\\.new-[A-Za-z0-9]{6}#IMAGE.new#g; s#$opt/images/[0-9a-f]{16}#IMAGE#g; s#$opt#OPT#g; /^(sync|mv|ln|touch) |^chmod .* IMAGE|^rm -rf -- NEW\$/p" "$tmp/arguments")
[[ $order == 'sync -f IMAGE.new
mv -T -- IMAGE.new IMAGE
sync -f OPT/images
sync -f NEW
touch -- IMAGE/libexec/darling
chmod 0700 -- IMAGE
mv --exchange -T -- NEW OPT/payload
sync -f OPT
ln -sfn -- images/'*' OPT/previous.new-switch
mv -fT -- OPT/previous.new-switch OPT/previous
ln -sfn -- images/'*' OPT/current.new-switch
mv -fT -- OPT/current.new-switch OPT/current
sync -f OPT
mv --exchange -T -- NEW OPT/payload.previous
sync -f OPT
chmod 0755 -- IMAGE
sync -f OPT/images
rm -rf -- NEW
mv -T -- IMAGE '* ]] || fail "the order in which the payload and the image are replaced: $order"
put newer "$apple/core/Versions/A/file"
sign_trees "$apple"
: > "$tmp/arguments"
install_all
[[ $status == 0 && $(cat "$into/core/Versions/A/file") == newer && $(inode "$into") != "$old_apple" && $(inode "$into/$cache") == "$old" && $(stat -c %h "$into/$cache") == 1 ]] ||
    fail "Apple's files that have changed"
if grep -q "$apple/$cache" "$tmp/arguments"; then fail 'the cache was read again'; fi
# Somebody changed an installed file, or its mode.
echo changed > "$into/daemons/lsd"
chmod 666 "$opt/payload/bin/sugarplum-mach-relay" "$root/etc/sugarplum/dsmos-key"
echo changed > "$root/usr/local/bin/sugarplum-session"
install_all
[[ $status == 0 && $(tail -c 8 "$into/daemons/lsd") != changed && $(stat -c %a "$opt/payload/bin/sugarplum-mach-relay" "$root/etc/sugarplum/dsmos-key" | xargs) == '755 644' ]] &&
    cmp -s "$root/usr/local/bin/sugarplum-session" "$payload/runtime/session/sugarplum-session.sh" || fail 'installed files that were changed'
# An installed cache of another size, and what a run that was killed left.
truncate -s 4096 "$into/$cache"
mkdir "$opt/payload.new-abcdef" "$opt/payload.new-by-hand"
leftovers=("$root"/{etc/sugarplum/dsmos-key,usr/local/bin/sugarplum-session,usr/local/share/wayland-sessions/sugarplum.desktop,etc/sddm.conf.d/sugarplum.conf}.new-abcdef)
touch "${leftovers[@]}"
install_all
[[ $status == 0 && $(stat -c %s "$into/$cache") == 2449473536 && ! -e $opt/payload.new-abcdef && -z $(ls -d "${leftovers[@]}" 2>/dev/null || true) && -d $opt/payload.new-by-hand ]] ||
    fail 'a broken cache and leftovers'
aside "$opt/payload.new-by-hand"
# The harness has some of Apple's trees, a signature and the cache behind links.
mv "$apple/ui" "$apple/ui.sig" "$apple/$cache" "$tmp/"
ln -s "$tmp/ui" "$apple/ui"
ln -s "$tmp/ui.sig" "$apple/ui.sig"
ln -s "$tmp/${cache##*/}" "$apple/$cache"
before=$(listing)
install_all
[[ $status == 0 && $(listing) == "$before" ]] || fail "the same trees behind links: status $status"
aside "$into"
install_all
[[ $status == 0 && -d $into/ui && ! -L $into/ui && ! -L $into/ui.sig && ! -L $into/$cache && $(stat -c %s "$into/$cache") == 2449473536 ]] || fail 'trees behind links were not copied'
echo 'again ok'

# --- 3. refusals ----------------------------------------------------------------------------------------------------
before=$(listing)
refused() { # WHAT WORDS
    ((status != 0)) && grep -qF -- "$2" "$tmp/out" || fail "$1: status $status"
    [[ $(listing) == "$before" ]] || fail "$1: changed $(diff <(echo "$before") <(listing) | head -5)"
}
echo private > "$tmp/private"
bad() { # WORDS COMMAND...: COMMAND makes the file $bad
    "${@:2}"
    install_all
    refused "$*" "$1"
    aside "$bad"
}
bad=$apple/core/Versions/A/bad
bad 'leads out of its tree' ln -s "$tmp/private" "$bad"
bad 'leads out of its tree' ln -s ../../../../../private "$bad"
bad 'leads out of its tree' ln -s ../../../ui.sig "$bad"
bad 'leads out of its tree' ln -s /System/Library "$bad"
bad 'neither a file nor a folder' mkfifo "$bad"
bad=$payload/bad
bad 'is a link' ln -s bin/sugarplum-windowserver "$bad"
bad 'neither a file nor a folder' mkfifo "$bad"
swapped() { # WORDS FILE COMMAND...: COMMAND makes another FILE, or none
    mv -T "$2" "$tmp/kept"
    "${@:3}"
    install_all
    refused "$*" "$1"
    if [[ -e $2 || -L $2 ]]; then aside "$2"; fi
    mv -T "$tmp/kept" "$2"
}
write() { printf '%b' "$2" > "$1"; } # FILE CONTENT
swapped 'is a link' "$apple/daemons/lsd" ln -s "$tmp/private" "$apple/daemons/lsd"
swapped 'is missing' "$apple/daemons/lsd" true
swapped 'is not the signature of a tree' "$apple/core.sig" ln -s "$tmp/private" "$apple/core.sig"
swapped 'is not our payload' "$payload/bin/sugarplum-mach-relay" true
swapped 'cannot read the key' "$key" ln -s "$tmp/ui.sig" "$key"
swapped 'cannot read the key' "$key" true
swapped 'is not a DSMOS key' "$key" mkfifo "$key"
swapped 'is not a DSMOS key' "$key" cp "$tmp/private" "$key"
swapped 'is not a DSMOS key' "$key" write "$key" "$(printf 'k%.0s' {1..65})\n"
swapped 'is not a DSMOS key' "$key" write "$key" "$(printf 'k%.0s' {1..63})\t\n"
mv "$into/$cache" "$tmp/installed-cache"
before=$(listing)
swapped 'is not the shared cache of Big Sur' "$apple/$cache" make_cache "$apple/$cache" 2449473535 "$uuid"
swapped 'is not the shared cache of Big Sur' "$apple/$cache" make_cache "$apple/$cache" 2449473536 '\x01'
swapped 'is missing' "$apple/$cache" true
mv "$tmp/installed-cache" "$into/$cache"
chmod 775 "$opt"
before=$(listing)
install_all
refused 'a folder that others can write in' 'can be changed by others than root'
chmod 755 "$opt"
mv "$root/etc/sugarplum" "$tmp/etc-sugarplum"
ln -s "$tmp/etc-sugarplum" "$root/etc/sugarplum"
before=$(listing)
install_all
refused 'a link in the place of a folder' 'is not a folder'
aside "$root/etc/sugarplum"
mv "$tmp/etc-sugarplum" "$root/etc/sugarplum"
before=$(listing)
for arguments in '' "install --root $root" "install --apple $apple --key $key --root $root" 'install --payload' "remove --root $root" 'install --force yes' \
    "install --development --root $root" {rollback,uninstall,tidy,in-use}" --development --root $root"; do
    read -ra words <<< "$arguments"
    installer "${words[@]}"
    refused "the arguments '$arguments'" 'usage: '
done
if ((EUID != 0)); then
    for arguments in "install --payload $payload --apple $apple --key $key" uninstall; do
        read -ra words <<< "$arguments"
        installer "${words[@]}"
        refused 'without root' 'has to be run as root'
    done
fi
echo 'refusals ok'

# --- 4. sessions ----------------------------------------------------------------------------------------------------
process() { # EXE ARGUMENT...
    mkdir -p "$root/proc/4711"
    ln -sfn "$1" "$root/proc/4711/exe"
    printf '%s\0' "${@:2}" > "$root/proc/4711/cmdline"
}
kept() { # WHAT: all is as it was, but there can be a new image, and something left over in the folders of our files, which changes their size
    local gone
    gone=$(LC_ALL=C comm -23 <(echo "$before") <(listing) | grep -vE "^'?\./(opt/sugarplum(/images|/apple)?|etc/sugarplum)'? " || true)
    [[ -z $gone ]] || fail "$1: changed $gone"
}
compositor=/opt/sugarplum/payload/bin/sugarplum-windowserver launcher=/usr/local/bin/sugarplum-session
during() {
    install_all
    refused "during a session: $1" 'session is running (pid 4711)'
    installer uninstall --root "$root"
    refused "uninstall during a session: $1" 'session is running (pid 4711)'
}
process "$compositor" sugarplum-windowserver --tty
during compositor
process "$compositor (deleted)" sugarplum-windowserver
during 'compositor of before'
process /usr/bin/bash bash "$launcher"
during launcher
no_session() {
    process "$@"
    install_all
    ((status == 0)) && [[ $(listing) == "$before" ]] || fail "$* counts as a session"
}
no_session /usr/bin/less less "$launcher"
no_session /usr/bin/bash bash "$launcher.old"
no_session /home/me/bin/sugarplum-windowserver sugarplum-windowserver
aside "$root/proc/4711"
# A session has the lock, also one that /proc does not show.
in_vain() { # WHAT WORDS
    install_all
    refused "$1" "$2"
    installer uninstall --root "$root"
    refused "uninstall: $1" "$2"
}
exec 7< "$opt/lock"
flock -s -n 7
in_vain 'a locked file' '/opt/sugarplum/lock is locked. A Sugarplum session and another install.sh do that'
# Who it is. Another program has the file open too, and one has another file with a lock.
opens() { # PID NAME FILE [LOCK]
    mkdir -p "$root/proc/$1/fd" "$root/proc/$1/fdinfo"
    ln -s "$3" "$root/proc/$1/fd/5"
    ln -s "$3" "$root/proc/$1/fd/6" # the same open file, twice
    printf '%s\n' "$2" > "$root/proc/$1/comm"
    printf 'pos:\t0\nflags:\t0100000\n%b' "${4:-}" | tee "$root/proc/$1/fdinfo/5" > "$root/proc/$1/fdinfo/6"
}
its_lock='lock:\t1: FLOCK  ADVISORY  READ 77 fe:01:1234 0 EOF\n'
me=$(stat -c %U "$root/proc")
opens 4720 reader "$opt/lock"
opens 4721 other "$key" "$its_lock"
opens 4722 $'sl\033eep' "$opt/lock" "$its_lock"
in_vain 'a lock that somebody has' "lock is locked by sleep (pid 4722, user $me). A"
opens 4723 b "$opt/lock" "$its_lock"
opens 4724 c "$opt/lock" "$its_lock"
opens 4725 d "$opt/lock" "$its_lock"
in_vain 'a lock that many have' "lock is locked by sleep (pid 4722, user $me), b (pid 4723, user $me), c (pid 4724, user $me) and others. A"
for pid in 472{0..5}; do aside "$root/proc/$pid"; done
if [[ $(uname -s) == Linux ]]; then
    # What the system itself says. The flock that took the lock has ended.
    ln -s "/proc/$$" "$root/proc/$$"
    in_vain 'a lock that this has' "lock is locked by $(< /proc/$$/comm) (pid $$, user "
    rm "$root/proc/$$"
    echo 'who has the lock ok'
fi
exec 7<&-
# An uninstall removes the file after it was opened. The next one makes another.
printf 'mv %q %q\n' "$opt/lock" "$tmp/lock" > "$tmp/at-flock"
for after in '' "touch $opt/lock"; do
    echo "$after" >> "$tmp/at-flock"
    install_all
    ((status != 0)) && grep -q 'was being removed' "$tmp/out" || fail "a lock that is gone: status $status"
    if [[ -e $opt/lock ]]; then aside "$opt/lock"; fi
    mv "$tmp/lock" "$opt/lock"
done
rm "$tmp/at-flock"
[[ $(listing) == "$before" ]] || fail 'a lock that is gone: something was changed'
# While it copies, no session can take the lock, and one that did not know the lock stops it. What it had not replaced stays.
echo more >> "$payload/bin/sugarplum-mach-relay"
cat > "$tmp/at-sync" <<EOF
if (exec 7< "$opt/lock"; "$(type -P flock)" -s -n 7); then echo free > "$tmp/free"; fi
mkdir -p "$root/proc/4711"
ln -sfn "$compositor" "$root/proc/4711/exe"
EOF
install_all
((status != 0)) && grep -qF 'session is running (pid 4711). Log out first. /opt/sugarplum/payload stays as it was' "$tmp/out" || fail "a session that starts while it copies: status $status"
kept 'a session that starts while it copies'
[[ ! -e $tmp/free ]] || fail 'the lock was free while it copied'
rm "$tmp/at-sync"
aside "$root/proc/4711"
install_all
((status == 0)) || fail "after the session: status $status"
echo 'sessions ok'

# --- 5. the owner's rights --------------------------------------------------------------------------------------------
# Without root nothing is read as somebody else, so this looks at the script as root would run it: setpriv only notes what it runs.
if ((EUID != 0)); then
    sed '/^set_reader() {/,/^}/s/((EUID))/false/' "$payload/runtime/install.sh" > "$tmp/as-root.sh"
    cat > "$tmp/bin/setpriv" <<EOF
#!$BASH
[[ "\$1 \$2 \$3 \$5 \$6 \$7" == "--reuid $EUID --regid --clear-groups --no-new-privs --" ]] || { echo "setpriv: \$*" >&2; exit 2; }
[[ ! -e /dev/fd/8 ]] || touch "$tmp/has-the-lock"
AS_OWNER=@ exec "\${@:8}"
EOF
    chmod +x "$tmp/bin/setpriv"
    aside "$into"
    aside "$opt/payload"
    aside "$root/etc/sugarplum/dsmos-key"
    : > "$tmp/arguments"
    status=0
    PATH=$tmp/bin:$PATH bash "$tmp/as-root.sh" install --payload "$payload" --apple "$apple" --key "$key" --root "$root" > "$tmp/out" 2>&1 || status=$?
    ((status == 0)) || fail "with the owner's rights: status $status"
    for each in "@tar -c -f - --sparse -C $payload " "@tar -c -f - --sparse -C $apple/ui " "@tar -c -f - --sparse -C $apple -h $cache" "@dd if=$key " \
        "@python3 -I - list --no-links $payload" "@python3 -I - list $apple"; do
        grep -qF -- "$each" "$tmp/arguments" || fail "not with the owner's rights: $each"
    done
    # set_reader itself only looks at whose the folders are.
    left=$(grep -F "$tmp/given/" "$tmp/arguments" | grep -v '^@' | grep -vxE "python3 -I - $tmp/given/[a-z]+" || true)
    [[ -z $left ]] || fail "root reads given files: $left"
    [[ ! -e $tmp/has-the-lock ]] || fail "the user's programs have the lock"
fi
if ((EUID == 0)) && [[ $(uname -s) == Linux ]]; then
    chmod 711 "$tmp"
    mkdir -m 700 "$tmp/root-only"
    put 'only for root' "$tmp/root-only/file"
    put 'only for root' "$tmp/root-only/payload/file"
    chmod 755 "$tmp/root-only/payload"
    chown -R --no-dereference 12345 "$tmp/given" "$tmp/ui" "$tmp/ui.sig" "$tmp/${cache##*/}"
    chmod 600 "$key"
    chmod 666 "$tmp/arguments"
    install_all
    [[ $status == 0 && $(grep -c '^unchanged ' "$tmp/out") == 8 ]] || fail "the same files, but a user's: status $status"
    echo user >> "$payload/bin/sugarplum-mach-relay"
    install_all
    [[ $status == 0 && $(tail -1 "$opt/payload/bin/sugarplum-mach-relay") == user && -z $(find "$root" ! -user 0) ]] || fail "a user's files: status $status"
    before=$(listing)
    swapped 'Permission denied' "$apple/ui" ln -s "$tmp/root-only" "$apple/ui"
    swapped 'Permission denied' "$apple/core/Versions" mkdir -m 0 "$apple/core/Versions"
    # The file itself is root's, but the way there is the user's.
    ln -s "$tmp/root-only" "$tmp/given/way"
    chown --no-dereference 12345 "$tmp/given/way"
    for arguments in "--payload $tmp/given/way/payload --apple $apple --key $key" "--payload $payload --apple $tmp/given/way/payload --key $key" \
        "--payload $payload --apple $apple --key $tmp/given/way/file"; do
        read -ra words <<< "$arguments"
        installer install "${words[@]}" --root "$root"
        ((status != 0)) && [[ $(listing) == "$before" ]] || fail "$arguments: status $status"
        ! grep -q 'has 64 characters' "$tmp/out" || fail 'root has read the file in the place of the key'
    done
    echo "with a user's rights ok"
fi
echo "owner's rights ok"

# --- 8. images ------------------------------------------------------------------------------------------------------
active() { readlink "$opt/current"; }
library=$payload/overlays/usr/lib/libdarling_crash_trace.dylib
in_image=libexec/darling/usr/lib/libdarling_crash_trace.dylib
# All that an update could change in an image: the content, mode, time and inode of each file. A switch changes the time of one folder.
image_files() { (cd "$opt/$1" && find . -type f -exec stat -c '%n %a %s %Y %i' {} + -exec sha256sum {} + && find . -type l -exec stat -c '%N %Y' {} +) | LC_ALL=C sort; }
images() { (cd "$opt/images" && LC_ALL=C && echo *); }
install_all
((status == 0)) || fail 'before the images'
one=$(active) files=$(image_files "$(active)")
mkdir -p "$opt/images/by-hand"
put 'not ours' "$opt/images/0123456789abcdef/image.json"
put '{"format": 1, "id": "aaaaaaaaaaaaaaaa"' "$opt/images/bbbbbbbbbbbbbbbb/image.json"
sleep 1 # so that a file that was written would have another time
echo two > "$library"
install_all
two=$(active)
[[ $status == 0 && $two != "$one" && $(readlink "$opt/previous") == "$one" && $(cat "$opt/current/$in_image") == two && $(cat "$opt/payload/image-id") == "${two#images/}" ]] || fail "an update: status $status"
[[ $(image_files "$one") == "$files" ]] || fail "an update changed the old image: $(diff <(echo "$files") <(image_files "$one") | head -5)"
[[ "$opt/$one/libexec/darling/usr/lib/dyld" -ef "$opt/current/libexec/darling/usr/lib/dyld" ]] || fail 'the images do not share their files'
echo three > "$library"
install_all
three=$(active)
[[ $status == 0 && $(readlink "$opt/previous") == "$two" && ! -e $opt/$one ]] || fail 'the oldest image stays'
[[ $(images) == "$(printf '%s\n' 0123456789abcdef bbbbbbbbbbbbbbbb by-hand "${two#images/}" "${three#images/}" | LC_ALL=C sort | xargs)" ]] || fail "the images that are left: $(images)"
# Back to the one before, which is there. Darling has to see that the system is another one.
touch -d 2020-01-01 "$opt/$two/libexec/darling"
echo two > "$library"
install_all
[[ $status == 0 && $(active) == "$two" && $(readlink "$opt/previous") == "$three" && $(stat -c %Y "$opt/current/libexec/darling") -gt 1600000000 ]] && grep -qx "unchanged /opt/sugarplum/$two" "$tmp/out" ||
    fail "back to the image before: status $status"

# A Darling of any user keeps the image. The same files again do not matter to it.
before=$(listing)
process "/opt/sugarplum/$two/bin/darlingserver" darlingserver
install_all
((status == 0)) && [[ $(listing) == "$before" ]] || fail 'the same files again, while Darling runs'
echo four > "$library"
install_all
refused 'an update while Darling runs' 'Darling is running (pid 4711), and has the image in use. Shut it down first'
# Its server says whose it is. Another program of it, which comes first in /proc, does not.
mkdir "$root/proc/4710"
ln -s "/opt/sugarplum/$two/libexec/darling/usr/libexec/darling/mldr" "$root/proc/4710/exe"
process "/opt/sugarplum/$two/bin/darlingserver" darlingserver "/home/carol/my prefix" "$EUID" 1000 5 0
install_all
refused "an update while a user's Darling runs" "Darling is running (pid 4711) for the user $(id -un) with the prefix '/home/carol/my prefix', and"
grep -qF "as that user: DPREFIX='/home/carol/my prefix' /opt/sugarplum/current/bin/darling shutdown. " "$tmp/out" || fail 'it does not say how to shut that Darling down'
aside "$root/proc/4710"
installer uninstall --root "$root"
refused 'uninstall while Darling runs' 'Darling is running (pid 4711)'
process /usr/local/libexec/darling/usr/libexec/darling/mldr mldr
# It starts as the image is being made.
rm "$root/proc/4711/exe"
printf 'mkdir -p %q; ln -sfn %q %q\n' "$root/proc/4711" "/opt/sugarplum/$two/bin/darlingserver" "$root/proc/4711/exe" > "$tmp/at-sync"
install_all
((status != 0)) && grep -q 'Darling is running (pid 4711)' "$tmp/out" && kept 'a Darling that starts while it copies' || fail "a Darling that starts while it copies: status $status"
rm "$tmp/at-sync"
aside "$root/proc/4711"

# An image that is there and not in use is only used again if nothing in it is damaged. The one in use is not read.
back_to() { echo "$1" > "$library"; install_all; }
damage() { printf '\1' | dd of="$opt/$1/libexec/darling/usr/sbin/iokitd" bs=1 seek=2 conv=notrunc status=none; }
back_to three
back_to two
three=$(readlink "$opt/previous")
# A name of its own, or the damage would be in both images.
cp "$opt/$three/libexec/darling/usr/sbin/iokitd" "$tmp/iokitd"
mv "$tmp/iokitd" "$opt/$three/libexec/darling/usr/sbin/iokitd"
damage "$three"
back_to three
[[ $status == 0 && $(active) == "$three" ]] && grep -qF "/opt/sugarplum/$three is damaged, and is made again" "$tmp/out" && grep -q 'usr/sbin/iokitd: has another content' "$tmp/out" &&
    builder verify "$opt/current" || fail "back to a damaged image: status $status"
damage "$three"
back_to three
((status == 0)) && grep -qx "unchanged /opt/sugarplum/$three" "$tmp/out" || fail "the image in use is read again: status $status"
# Its damage is in the file that both have. The next image has neither.
back_to two
[[ $status == 0 && $(active) == "$two" ]] && builder verify "$opt/current" || fail "an image after a damaged one: status $status"
# One that has lost its record, as the next one and as the one in use.
: > "$opt/$three/image.json"
back_to three
[[ $status == 0 && $(active) == "$three" ]] && builder verify "$opt/current" || fail "back to an image without a record: status $status"
: > "$opt/$three/image.json"
back_to two
[[ $status == 0 && $(active) == "$two" ]] && builder verify "$opt/current" || fail "from an image without a record: status $status"
echo '{"format": 1, "id": "'"${two#images/}"'", ' > "$opt/$two/image.json"
back_to five
((status == 0)) && grep -q 'taking nothing from the image before' "$tmp/out" && builder verify "$opt/current" || fail "from an image with half a record: status $status"
# Without a record it is not known to be ours, so nothing removes it.
[[ -e $opt/$three ]] || fail 'an image without a record was removed'
aside "$opt/$three"
# A link in its place is not followed.
echo six > "$library"
id=$(builder id --payload "$payload" --apple "$into")
ln -s "$tmp/ui" "$opt/images/$id"
before=$(listing)
install_all
refused 'a link in the place of the image' 'is there, but is not a folder'
aside "$opt/images/$id"
# When only Apple's files are others, the payload is a copy of the installed one, and not of what somebody makes of the given one meanwhile.
install_all
((status == 0)) || fail "before Apple's other files: status $status"
echo another >> "$apple/apps/TextEdit.app/Contents/MacOS/TextEdit"
sign_trees "$apple"
printf 'if [[ "$*" == *"image.py build"* ]]; then echo meanwhile > %q; fi\n' "$payload/overlays/usr/lib/libmeanwhile.dylib" > "$tmp/at-python3"
install_all
rm "$tmp/at-python3"
[[ $status == 0 && -e $payload/overlays/usr/lib/libmeanwhile.dylib && ! -e $opt/payload/overlays/usr/lib/libmeanwhile.dylib && $(cat "$opt/payload/image-id") == "$(basename "$(active)")" &&
    $(builder id --payload "$opt/payload" --apple "$into") == "$(basename "$(active)")" ]] || fail "Apple's files that are others: status $status"
aside "$payload/overlays/usr/lib/libmeanwhile.dylib"

# Cut short: before, in and after each step. Until the switch all that is in use is the old system.
cut_short() { # WHAT PROGRAM ARGUMENTS [after]: it is killed as it runs PROGRAM with arguments like these, or after that
    local what=$1
    echo "$what" > "$library"
    before=$(listing)
    {
        echo "if [[ \"\$*\" == $3 ]]; then"
        if [[ ${4:-} == after ]]; then echo "$(type -P "$2") \"\$@\""; fi
        echo 'kill -KILL "$PPID"; exit 1; fi'
    } > "$tmp/at-$2"
    install_all
    rm "$tmp/at-$2"
    ((status == 137)) || fail "cut short $what: status $status"
}
completes() { # WHAT
    install_all
    [[ $status == 0 && $(cat "$opt/current/$in_image") == "$1" && $(cat "$opt/payload/image-id") == "$(basename "$(active)")" && -z $(find "$opt" -maxdepth 2 -name '*.new-*') ]] ||
        fail "after a run that was cut short $1: status $status, $(find "$opt" -maxdepth 2 -name '*.new-*')"
    builder verify "$opt/current" || fail "the image after a run that was cut short $1"
}
cut_short 'as the image is made' python3 '*image.py\ build*'
kept 'as the image is made'
completes 'as the image is made'
cut_short 'before the image has its name' mv '-T\ --\ */images/*'
kept 'before the image has its name'
completes 'before the image has its name'
cut_short 'after the image has its name' mv '-T\ --\ */images/*' after
kept 'after the image has its name'
completes 'after the image has its name'
# Between the payload and the switch they do not match, which prepare.sh refuses.
old=$(active)
cut_short 'before the switch' ln '*current.new-switch'
[[ $(active) == "$old" && $(cat "$opt/payload/image-id") != "${old#images/}" ]] || fail 'before the switch'
completes 'before the switch'
old=$(active)
cut_short 'in the switch' mv '*current.new-switch*'
[[ $(active) == "$old" ]] && builder verify "$opt/current" || fail 'in the switch'
completes 'in the switch'
cut_short 'as an old image goes' rm '*.new-remove'
completes 'as an old image goes'
aside "$opt/images/by-hand"
aside "$opt/images/0123456789abcdef"
aside "$opt/images/bbbbbbbbbbbbbbbb"
echo 'images ok'

# --- 9. the version before ------------------------------------------------------------------------------------------
# It works in folders of its own, which take the names of the one above.
first_root=$root
use() { root=$1 opt=$1/opt/sugarplum; }
# The same files under other names, which is enough: no file is changed, only replaced.
copy_root() { rm -rf -- "${2:?}"; cp -al -- "$1" "$2"; use "$2"; } # FROM TO
own=$payload/runtime/session/sugarplum-session.sh
cp "$own" "$tmp/launcher"
# The compositor and the launcher are in no image, so a payload can be another one without another image.
give() { # VERSION: `two-b` and `two` have the same image
    echo "$1" > "$payload/bin/sugarplum-windowserver"
    { cat "$tmp/launcher"; echo "# $1"; } > "$own"
    echo "${1%-?}" > "$library"
}
rollback() { installer rollback --root "$root"; }
last() { tail -n 1 "$tmp/out"; }
fails() { # CODE WORDS WHAT: with that as the last line
    [[ $status == "$1" && $(last) == "install.sh: "*"$2"* ]] || fail "$3: status $status, $(last)"
}
matches() { [[ $(cat "$opt/payload/image-id") == "$(basename "$(active)")" ]]; }
# Everything belongs together, and nothing is left over. BEFORE is the other version, or empty if there is none.
is_version() { # WHAT VERSION BEFORE
    local found before='' image
    found="$(cat "$opt/payload/bin/sugarplum-windowserver") $(cat "$opt/current/$in_image") $(tail -n 1 "$root/usr/local/bin/sugarplum-session")"
    [[ $found == "$2 ${2%-?} # $2" ]] && matches || fail "$1: not $2, but $found"
    if [[ -L $opt/previous || -e $opt/payload.previous ]]; then
        before="$(cat "$opt/payload.previous/bin/sugarplum-windowserver") $(cat "$opt/previous/$in_image")"
        [[ $(cat "$opt/payload.previous/image-id") == "$(basename "$(readlink "$opt/previous")")" ]] || fail "$1: the payload before is not the one of its image"
    fi
    [[ $before == "${3:+$3 ${3%-?}}" ]] || fail "$1: the version before is not '$3', but '$before'"
    for image in "$opt"/images/*; do
        if [[ -n ${was_stopped:-} && $image == *.new-remove ]]; then continue; fi
        [[ $image =~ /[0-9a-f]{16}$ ]] || fail "$1: $image is left"
        [[ $(stat -c %a "$image") == "$([[ $image -ef $opt/current ]] && echo 755 || echo 700)" ]] || fail "$1: the mode of $image is $(stat -c %a "$image")"
    done
    # A run that was stopped can leave a link beside its place, and an image that was to go.
    [[ -n ${was_stopped:-} || -z $(find "$root" -name '*.new-*') ]] || fail "$1: $(find "$root" -name '*.new-*' | head -3) is left"
}
plain=1
use "$tmp/versions"
mkdir -p "$root/proc"
chmod 755 "$root"
rollback
fails 6 'not installed' 'a rollback of nothing'
give one
install_all
((status == 0)) || fail "the version one: status $status"
is_version 'the first version' one ''
rollback
fails 6 'there is no version before' 'a rollback of the first version'
is_version 'after a refused rollback' one ''
give two
install_all
is_version 'the second version' two one
one=$(readlink "$opt/previous") two=$(active)
# But for the folder that a switch touches.
files=$(image_files "$one"; image_files "$two")
for version in one two one two; do
    rollback
    ((status == 0)) || fail "a rollback to $version: status $status"
    is_version "a rollback to $version" "$version" "$([[ $version == one ]] && echo two || echo one)"
done
[[ $(image_files "$one"; image_files "$two") == "$files" ]] || fail 'a rollback changed a file of an image'
builder verify "$opt/$one" && builder verify "$opt/$two" || fail 'the images after the rollbacks'
# As another user, for whom only the image in use is there. Root can always enter both.
if ((EUID == 0)) && [[ $(uname -s) == Linux ]]; then
    chmod 711 "$tmp"
    other() { setpriv --reuid 65534 --regid 65534 --clear-groups -- "$@"; }
    other test -r "$opt/$(active)/$in_image" || fail 'a user cannot read the image in use'
    for path in "$(readlink "$opt/previous")/$in_image" "previous/$in_image" previous/bin/darling; do
        if other test -e "$opt/$path"; then fail "a user can reach $path"; fi
    done
    echo 'another user ok'
fi
# An update of a file that is in no image, and back and forth. No Darling minds it, but a session does.
give two-b
process "/opt/sugarplum/$two/bin/darlingserver" darlingserver /home/carol/prefix "$EUID" 1000 5 0
install_all
is_version 'another payload with the same image' two-b two
[[ $(active) == "$two" && $(readlink "$opt/previous") == "$two" ]] || fail 'another payload with the same image: the links'
for version in two two-b; do
    rollback
    ((status == 0)) || fail "a rollback to $version while Darling runs: status $status"
    is_version "a rollback to $version" "$version" "$([[ $version == two ]] && echo two-b || echo two)"
done
aside "$root/proc/4711"
# An image goes only when no Darling runs.
[[ -d $opt/$one ]] || fail 'the older image was removed while Darling runs'
install_all
[[ ! -e $opt/$one ]] || fail 'the older image stays'
before=$(listing)
install_all
[[ $status == 0 && $(listing) == "$before" ]] || fail 'an install that changes nothing changes the version before'
chmod 600 "$opt/payload/bin/sugarplum-mach-relay"
install_all
[[ $(stat -c %a "$opt/payload/bin/sugarplum-mach-relay") == 755 ]] || fail 'a mode that somebody changed'
is_version 'a repair, which is no other version' two-b two
before=$(listing)
process "$compositor" sugarplum-windowserver
rollback
fails 3 'session is running (pid 4711)' 'a rollback of our files during a session'
aside "$root/proc/4711"
[[ $(listing) == "$before" ]] || fail 'a rollback of our files during a session changed something'
# Its image is in use whatever is in it, but the payload has to be whole.
copy_root "$tmp/versions" "$tmp/other"
aside "$opt/payload.previous/bin/sugarplum-mach-relay"
rollback
fails 9 'the version before is damaged' 'a payload with the same image that lacks a file'
use "$tmp/versions"

# What is installed already need not be given again.
give three
installer install --payload "$payload" --root "$root"
((status == 0)) || fail "only a payload: status $status"
is_version 'only a payload' three two-b
copy_root "$tmp/versions" "$tmp/other"
damaged_install() { # CODE WORDS PATH COMMAND...
    copy_root "$tmp/versions" "$tmp/other"
    mv -T "$root/$3" "$tmp/kept"
    "${@:4}"
    installer install --payload "$payload" --root "$root"
    fails "$1" "$2" "without $3 ($4)"
    is_version "without $3 ($4)" three two-b
    rm -rf "$tmp/kept"
}
damaged_install 1 'Say where they are with --apple' "opt/sugarplum/apple/20G1443/$cache" true
damaged_install 1 'Say where they are with --apple' "opt/sugarplum/apple/20G1443/$cache" make_cache "$tmp/other/opt/sugarplum/apple/20G1443/$cache" 2449473536 '\x01'
damaged_install 1 'Say where they are with --apple' opt/sugarplum/apple/20G1443/core true
damaged_install 8 'Give one with --key' etc/sugarplum/dsmos-key true
damaged_install 8 'Give one with --key' etc/sugarplum/dsmos-key put short "$tmp/other/etc/sugarplum/dsmos-key"

# A version before that is damaged is no way back.
damaged_before() { # WHAT COMMAND...
    copy_root "$tmp/versions" "$tmp/other"
    "${@:2}"
    before=$(listing)
    rollback
    fails 9 'the version before is damaged' "$1"
    [[ $(listing) == "$before" ]] || fail "$1: something was changed"
}
damage_before() { local file=$opt/previous/libexec/darling/usr/sbin/iokitd; cp "$file" "$tmp/file"; mv "$tmp/file" "$file"; damage "$(readlink "$opt/previous")"; }
damaged_before 'a damaged image' damage_before
grep -q 'usr/sbin/iokitd: has another content' "$tmp/out" || fail 'it does not say what is damaged'
damaged_before 'a payload that lacks a file' rm "$tmp/other/opt/sugarplum/payload.previous/bin/sugarplum-mach-relay"
# Without its record or its payload it is no version at all.
for lost in payload.previous/image-id previous/image.json payload.previous; do
    copy_root "$tmp/versions" "$tmp/other"
    aside "$opt/$lost"
    rollback
    fails 6 'there is no version before' "without $lost"
    [[ ! -e $opt/payload.previous && ! -L $opt/previous && $(cat "$opt/current/$in_image") == three ]] || fail "without $lost: something is left"
done
# The link only says what the payload says too.
copy_root "$tmp/versions" "$tmp/other"
aside "$opt/previous"
rollback
is_version 'without the link previous' two-b three

# Without one in use there is nothing to go back from.
for lost in current payload/image-id current/image.json; do
    copy_root "$tmp/versions" "$tmp/other"
    aside "$opt/$lost"
    if [[ $lost == current ]]; then aside "$opt/payload/image-id"; fi
    before=$(listing | grep -v ' [0-9]* 7[05][05] ')
    rollback
    fails 1 'Install Sugarplum again' "a rollback without $lost"
    [[ $(listing | grep -v ' [0-9]* 7[05][05] ') == "$before" ]] || fail "a rollback without $lost: something was changed"
    install_all
    ((status == 0)) && matches || fail "an install without $lost: status $status"
done

# A Darling that starts as the image is closed: at any earlier time it is found before. All stays, and the image is open again.
give four
late_darling() { # WHAT COMMAND...
    copy_root "$tmp/versions" "$tmp/other"
    printf 'if [[ "$*" == "0700 -- "* ]]; then stat -c %%a %q > %q; mkdir -p %q; ln -sfn %q %q; fi\n' "$opt/$(active)" "$tmp/mode" "$root/proc/4711" "/opt/sugarplum/$(active)/bin/darling" "$root/proc/4711/exe" > "$tmp/at-chmod"
    "${@:2}"
    rm "$tmp/at-chmod"
    fails 4 'Darling is running (pid 4711)' "$1"
    [[ $(cat "$tmp/mode") == 755 && $(stat -c %a "$opt/$(active)") == 755 ]] || fail "$1: the image is closed"
    aside "$root/proc/4711"
}
late_darling 'a Darling that starts before the switch of an install' install_all
[[ $(stat -c %a "$opt/images/"* | sort | xargs) == '700 700 755' ]] || fail 'the new image can be entered'
aside "$(find "$opt/images" -mindepth 1 -maxdepth 1 -newer "$library")"
is_version 'after that' three two-b
late_darling 'a Darling that starts before the switch of a rollback' rollback
is_version 'after that rollback' three two-b
uninstall() { installer uninstall --root "$root"; }
late_darling 'a Darling that starts before an uninstall' uninstall
is_version 'after that uninstall' three two-b

# The kinds of failures that a user can do something about, and what `in-use` says.
in_use() { # CODE OUTPUT
    installer in-use --root "$root"
    [[ $status == "$1" && $(cat "$tmp/out") == "$2" ]] || fail "in-use: status $status instead of $1"
}
before=$(listing)
me=$(stat -c %U "$root/proc")
in_use 0 ''
process "$compositor" sugarplum-windowserver
in_use 3 $'session\t4711\t'"$me"
rollback
fails 3 'session is running (pid 4711)' 'a rollback during a session'
install_all
fails 3 'session is running (pid 4711)' 'an install during a session'
mkdir "$root/proc/4712"
ln -s "/opt/sugarplum/$(active)/bin/darlingserver" "$root/proc/4712/exe"
printf '%s\0' darlingserver $'/home/carol/a\tb' "$EUID" 1000 5 0 > "$root/proc/4712/cmdline"
in_use 3 $'session\t4711\t'"$me"$'\ndarling\t4712\t'"$(id -un)"$'\t/home/carol/a?b'
aside "$root/proc/4711"
in_use 4 $'darling\t4712\t'"$(id -un)"$'\t/home/carol/a?b'
rollback
fails 4 'Darling is running (pid 4712)' 'a rollback while Darling runs'
aside "$root/proc/4712"
exec 7< "$opt/lock"
flock -s -n 7
rollback
fails 5 'is locked' 'a rollback while the lock is taken'
exec 7<&-
[[ $(listing) == "$before" ]] || fail 'a refused rollback changed something'
installer install --payload "$payload" --apple "$apple" --key "$tmp/private" --root "$root"
fails 8 'is not a DSMOS key' 'another file than a key'
installer install --root "$root"
fails 2 'usage: ' 'wrong arguments'
printf '#!%s\necho; echo "disk 9 9 $(<%q) 0%% /"\n' "$BASH" "$tmp/free" > "$tmp/plain/df"
chmod +x "$tmp/plain/df"
echo 1 > "$tmp/free"
install_all
fails 7 'MB are free' 'a disk that is full'
is_version 'a disk that is full' three two-b
# It fills up meanwhile.
echo 9999999 > "$tmp/free"
echo 'if [[ "$*" == *"image.py build"* ]]; then echo 0 > '"$tmp/free; echo 'no space left' >&2; exit 1; fi" > "$tmp/at-python3"
install_all
rm "$tmp/at-python3" "$tmp/plain/df"
fails 7 'not enough disk space' 'a disk that fills up'
is_version 'a disk that fills up' three two-b
# Images that nothing uses any more, from a run that was cut short, make no install fail.
put rest "$opt/images/0000000000000000/libexec/file"
put '{"format": 1, "id": "0000000000000000"}' "$opt/images/0000000000000000/image.json"
printf '#!%s\necho; if [[ -e %q ]]; then echo "disk 9 9 1 0%%%% /"; else echo "disk 9 9 99999999 0%%%% /"; fi\n' "$BASH" "$opt/images/0000000000000000" > "$tmp/plain/df"
chmod +x "$tmp/plain/df"
install_all
((status == 0)) || fail "a disk that is full of an old image: status $status"
is_version 'a disk that is full of an old image' four three
rm "$tmp/plain/df"

# tidy: what a run that was cut short left goes, and nothing else.
tidy() { installer tidy --root "$root"; }
copy_root "$tmp/versions" "$tmp/other"
before=$(listing)
mkdir "$opt/payload.new-abcdef" "$opt/apple/20G1443.new-abcdef" "$opt/images/$(basename "$(active)").new-abcdef"
put '{"format": 1, "id": "0000000000000000"}' "$opt/images/0000000000000000/image.json"
tidy
((status == 0)) || fail "tidy: status $status"
kept tidy
is_version tidy three two-b
[[ $(images | wc -w) == 2 ]] || fail "tidy leaves the images $(images)"
echo 'if [[ "$*" == *previous.new-switch ]]; then kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-ln"
install_all
rm "$tmp/at-ln"
[[ $status == 137 ]] && ! matches || fail "cut short before the switch: status $status"
tidy
((status == 0)) || fail "tidy after a run that was cut short: status $status"
is_version 'tidy after a run that was cut short' three two-b
[[ $(images | wc -w) == 2 ]] || fail "tidy leaves the images $(images)"
before=$(listing)
process "$compositor" sugarplum-windowserver
tidy
fails 3 'session is running (pid 4711)' 'tidy during a session'
aside "$root/proc/4711"
exec 7< "$opt/lock"
flock -s -n 7
tidy
fails 5 'is locked' 'tidy while the lock is taken'
exec 7<&-
[[ $(listing) == "$before" ]] || fail 'a refused tidy changed something'
use "$tmp/nothing"
mkdir -p "$root/proc"
tidy
[[ $status == 0 && ! -e $root/opt ]] || fail "tidy of nothing: status $status"
copy_root "$tmp/versions" "$tmp/other"
steps() { sed -n 's/^step //p' "$tmp/out" | xargs; }
installer install --payload "$payload" --root "$root" --progress
[[ $status == 0 && $(steps) == 'check apple key payload image switch session clean' ]] || fail "the steps of an install: $(steps)"
installer rollback --progress --root "$root"
[[ $status == 0 && $(steps) == 'check verify switch session' ]] || fail "the steps of a rollback: $(steps)"
rollback
[[ $status == 0 && -z $(steps) ]] || fail 'steps without --progress'
installer uninstall --root "$root" --progress
[[ $status == 0 && $(steps) == 'check remove' && ! -e $opt ]] || fail "the steps of an uninstall: $(steps), $(ls "$opt" 2>/dev/null)"
echo 'the version before ok'

# --- 11. a development version --------------------------------------------------------------------------------------
# `development` in the payload says so, and from where. It goes with its payload.
develop() { installer install --payload "${1:-$payload}" --root "$root" --development; } # [FOLDER]
says() { # WHAT NOW BEFORE: what the two files say, where - is none
    local file found=()
    for file in "$opt"/payload{,.previous}/development; do
        if [[ -e $file ]]; then found+=("$(cat "$file")"); else found+=(-); fi
    done
    [[ ${found[*]} == "$2 $3" ]] || fail "$1: the payloads say '${found[*]}'"
}
copy_root "$tmp/versions" "$tmp/other"
says 'without the option' - -
give four
develop
((status == 0)) || fail "a development version: status $status"
is_version 'a development version' four three
says 'a development version' "$payload" -
[[ $(stat -c %a "$opt/payload/development") == 644 && $(wc -l < "$opt/payload/development") -eq 1 ]] || fail 'the file is not as it should be'
rollback
is_version 'from a development version' three four
says 'from a development version' - "$payload"
rollback
is_version 'back to a development version' four three
says 'back to a development version' "$payload" -
before=$(listing)
develop
[[ $status == 0 && $(listing) == "$before" ]] || fail "the same development version again: status $status"
# Whoever is not root could not read it, and would be told to update again and again.
chmod 600 "$opt/payload/development"
develop
[[ $status == 0 && $(listing) == "$before" ]] || fail "a closed file: status $status"
# The same files from another place, or from the package: only the file changes, and that is no other version.
all_but_the_mark() { listing | grep -vE "/payload(/development)?'? "; }
only_the_mark() { # WHAT NOW COMMAND...
    local before
    before=$(all_but_the_mark)
    "${@:3}"
    ((status == 0)) || fail "$1: status $status"
    [[ $(all_but_the_mark) == "$before" ]] || fail "$1: more was changed: $(diff <(echo "$before") <(all_but_the_mark) | head -5)"
    is_version "$1" four three
    says "$1" "$2" -
}
elsewhere="$tmp/else where"
cp -R "$payload" "$elsewhere"
only_the_mark 'the same files from another folder' "$elsewhere" develop "$elsewhere"
only_the_mark 'the same files from the package' - install_all
only_the_mark 'the same files from a folder' "$payload" develop
# A folder with the files of an installed payload gives the same version, and its own two files count for nothing.
cp -R "$opt/payload/." "$elsewhere"
printf 'other\n' | tee "$elsewhere/image-id" > "$elsewhere/development"
only_the_mark 'a copy of an installed payload' "$elsewhere" develop "$elsewhere"
only_the_mark 'a copy of an installed payload, but not for development' - installer install --payload "$elsewhere" --root "$root"
echo five > "$elsewhere/bin/sugarplum-windowserver"
installer install --payload "$elsewhere" --root "$root"
[[ $status == 0 && $(cat "$opt/payload/bin/sugarplum-windowserver") == five ]] && matches || fail "a new version from a copy of an installed payload: status $status"
says 'a new version from a copy of an installed payload' - -
# If only Apple's files are others, the new payload is a copy of the installed one. It says how this run was, and not the one before.
copy_root "$tmp/versions" "$tmp/other"
give three
develop
says 'the version that is installed' "$payload" -
kept=$(cat "$apple/core/Versions/A/file")
put newest "$apple/core/Versions/A/file"
sign_trees "$apple"
install_all
[[ $status == 0 && $(cat "$opt/payload.previous/bin/sugarplum-windowserver") == three ]] || fail "other files of Apple's: status $status"
says "other files of Apple's" - "$payload"
put "$kept" "$apple/core/Versions/A/file"
sign_trees "$apple"
# A name cannot make a second line.
broken=$tmp/new$'\n'line
cp -R "$payload" "$broken"
develop "$broken"
((status == 0)) || fail "a name with a line break: status $status"
says 'a name with a line break' "$tmp/new?line" "$payload"
# Something else in the place of the file.
aside "$opt/payload/development"
mkdir -p "$opt/payload/development/folder"
develop
((status == 0)) || fail "a folder in the place of the file: status $status"
says 'a folder in the place of the file' "$payload" "$payload"
# Killed before the new file has its name.
echo 'if [[ "$*" == */payload/development ]]; then kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-mv"
develop "$broken"
aside "$tmp/at-mv"
[[ $status == 137 && -n $(find "$opt" -maxdepth 1 -name 'development.new-*') ]] || fail "killed before the new file has its name: status $status"
says 'killed before the new file has its name' "$payload" "$payload"
tidy
[[ $status == 0 && -z $(find "$opt" -name '*.new-*') ]] || fail "a new file without its name is left: status $status"
# What is given can have the ID of the image in use, as a copy of an installed payload. If the installed one has lost its own, a copy that
# was cut short must not be taken for it.
copy_root "$tmp/versions" "$tmp/other"
basename "$(active)" > "$elsewhere/image-id"
aside "$opt/payload/image-id"
echo 'if [[ "$*" == *" check --no-links "*/payload.new-* ]]; then mv -T -- "${@: -3:1}/bin" "'"$tmp"'/aside/half"; kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-python3"
develop "$elsewhere"
aside "$tmp/at-python3"
[[ $status == 137 && -e $tmp/aside/half/sugarplum-windowserver && -n $(find "$opt" -maxdepth 1 -name 'payload.new-*') ]] || fail "killed as the payload is copied: status $status"
tidy
[[ $status == 0 && -z $(find "$opt" -name '*.new-*') && $(cat "$opt/payload/bin/sugarplum-windowserver") == three ]] || fail "half a payload is taken for the installed one: status $status, $(ls "$opt/payload")"
develop "$elsewhere"
((status == 0)) && matches || fail "after half a payload: status $status"
says 'after half a payload' "$elsewhere" -
echo 'a development version ok'

# From before there was a payload.previous: `previous` is there without one, and every image can be entered.
as_before() {
    rm -r "${opt:?}/payload.previous"
    chmod 755 "$opt/images/"*
}
copy_root "$tmp/versions" "$tmp/old"
as_before
rollback
fails 6 'there is no version before' 'a rollback of an old installation'
[[ $(stat -c %a "$opt/images/"* | sort | xargs) == '700 755' ]] || fail 'the images of an old installation stay open'
for version in three three-b four; do
    copy_root "$tmp/versions" "$tmp/old"
    as_before
    give "$version"
    install_all
    ((status == 0)) || fail "an old installation: status $status"
    is_version "an old installation, and the version $version" "$version" "$([[ $version == three ]] || echo three)"
done
rollback
is_version 'a rollback to an old installation' three four
# One that was cut short between the payload and the link.
for links in current 'current previous'; do
    copy_root "$tmp/versions" "$tmp/old"
    as_before
    rm -r "$opt/payload"
    cp -R "$payload" "$opt/payload"
    id=$(builder id --payload "$payload" --apple "$opt/apple/20G1443")
    echo "$id" > "$opt/payload/image-id"
    builder build --payload "$payload" --apple "$opt/apple/20G1443" --out "$opt/images/$id" > /dev/null
    if [[ $links == *previous ]]; then ln -sfn "$(active)" "$opt/previous"; fi
    install_all
    ((status == 0)) || fail "an old installation that was cut short ($links): status $status"
    is_version "an old installation that was cut short ($links)" four ''
done
echo 'old installations ok'

# A run is killed or stopped before the first, the second ... change that it makes from the switch on. A kill leaves what is there then,
# so a run that is not killed shows them all: this keeps a copy of each. (8 really kills it.) There is one of the two versions, or no
# session starts, and an install and a rollback both have to find their way from there. A signal that it can act on leaves one of the
# two, whole, and one before it.
cat > "$tmp/at" <<'EOF'
case $program in
    mv | ln | chmod | touch | rm) changes=1 ;;
    *) changes= ;;
esac
if [[ -n $changes ]] && [[ -e $tmp/count || "$program $*" == 'chmod 0700 -- '* || "$program $*" == 'mv --exchange '* ]]; then
    count=0
    if [[ -e $tmp/count ]]; then count=$(< "$tmp/count"); fi
    echo $((++count)) > "$tmp/count"
    if [[ $at == each ]]; then
        "$real_cp" -al "$tmp/cut" "$tmp/state-$count"
        echo "$program ${*##*/}" > "$tmp/state-$count.txt"
    elif ((count == at)); then
        kill -TERM "$(< "$tmp/pid")"
    fi
fi
EOF
both() { echo "$(cat "$opt/payload/bin/sugarplum-windowserver"),$(cat "$opt/payload.previous/bin/sugarplum-windowserver" 2>/dev/null || true)"; }
one_of() { # WHAT VERSION,BEFORE...
    local found pair
    found=$(both)
    for pair in "${@:2}"; do
        if [[ $found == "$pair" ]]; then is_version "$1" "${pair%,*}" "${pair#*,}"; return 0; fi
    done
    fail "$1: $found, and not one of ${*:2}"
}
run_at() { # FOLDER AT COMMAND: on a copy of the folder
    copy_root "$1" "$tmp/cut"
    if [[ -e $tmp/count ]]; then aside "$tmp/count"; fi
    { printf 'tmp=%q at=%q real_cp=%q\n' "$tmp" "$2" "$(type -P cp)"; cat "$tmp/at"; } > "$tmp/at-any"
    "$3"
    aside "$tmp/at-any"
}
# STOPS says if it is stopped by the signal at each step too. In LOST of the states the new version is in use and the one before it is still BEFORE, and not FROM.
interrupt() { # WHAT COMMAND FROM BEFORE NEW LOST STOPS
    local what=$1 command=$2 from=$3 before=$4 new=$5 lost=$6 stops=$7 at states state outcome='' result found=0 folder=$tmp/start was_stopped=''
    give "$new"
    run_at "$folder" each "$command"
    ((status == 0)) || fail "$what: status $status"
    is_version "$what" "$new" "$from"
    states=$(< "$tmp/count")
    for ((at = 1; at <= states; at++)); do
        state="$what, killed at step $at ($(cat "$tmp/state-$at.txt"))"
        use "$tmp/state-$at"
        result=none
        if matches; then
            result=$(cat "$opt/payload/bin/sugarplum-windowserver")
            # The file goes with its version at each step.
            if [[ $command == develop_copy ]]; then
                [[ $(cat "$opt/payload/development" 2>/dev/null) == "$([[ $result != "$new" ]] || echo "$payload")" ]] || fail "$state: the file development is not the one of $result"
            fi
            [[ $(cat "$opt/current/$in_image") == "${result%-?}" ]] || fail "$state: a mixture"
            if [[ $(stat -c %a "$opt/$(active)") == 700 ]]; then result+=-closed; fi
        fi
        if [[ $outcome != *" $result" ]]; then outcome+=" $result"; fi
        copy_root "$tmp/state-$at" "$tmp/more"
        install_all
        ((status == 0)) || fail "$state, then installed: status $status"
        one_of "$state, then installed" "$new,$from" "$new,$before"
        if [[ $(both) != "$new,$from" ]]; then found=$((found + 1)); fi
        use "$tmp/state-$at"
        rollback
        ((status == 0)) || fail "$state, then rolled back: status $status"
        # From the old version to the one before it, or from the new one to the old.
        one_of "$state, then rolled back" "$before,$from" "$from,$new" "$before,$new"
    done
    ((found == lost)) || fail "$what: the version before is an older one after $found of $states steps, not $lost"
    for ((at = 1; stops; at++)); do
        run_at "$folder" "$at" "$command"
        if ((status == 0)); then break; fi
        ((status == 143)) && [[ $(last) == *'stopped by a signal' ]] || fail "$what, stopped at step $at: status $status"
        # The launcher comes after the switch.
        cp "$opt/payload/runtime/session/sugarplum-session.sh" "$tmp/own-launcher"
        mv "$tmp/own-launcher" "$root/usr/local/bin/sugarplum-session"
        was_stopped=1
        one_of "$what, stopped at step $at" "$from,$before" "$new,$from" "$new,$before"
        was_stopped=
        # From here on the image is there already, and need not be made for each step.
        if [[ $at == 1 && $(both) == "$from,$before" ]]; then
            copy_root "$root" "$tmp/early"
            folder=$tmp/early
        fi
    done
    ((at > 2 || !stops)) || fail "$what: only $at steps"
    echo "$what: ok at each of $states steps:$outcome"
}
# What is given has the two files of an installed payload, with the ID of the image in use.
develop_copy() {
    basename "$(active)" > "$payload/image-id"
    echo /elsewhere > "$payload/development"
    develop
}
# Several at the same time, as they take long: each has what it changes in a folder of its own.
rounds=0
at_once() { # START ARGUMENT...: of interrupt
    rounds=$((rounds + 1))
    (
        umask 022 # as root, the owner of the given files runs some of it (5)
        main=$tmp tmp=$tmp/round-$rounds
        mkdir -p "$tmp/bin" "$tmp/aside"
        cp -R "$payload" "$tmp/payload"
        cp "$main"/{launcher,at} "$tmp"
        cp -al "$main/$1" "$tmp/start"
        # Not the same file as that of the others, who lock it too.
        cp "$main/$1/opt/sugarplum/lock" "$tmp/lock"
        mv "$tmp/lock" "$tmp/start/opt/sugarplum/lock"
        : > "$tmp/arguments"
        chmod 666 "$tmp/arguments"
        own=$tmp/payload/${own#"$payload/"} library=$tmp/payload/${library#"$payload/"} payload=$tmp/payload
        # The others need none, which saves time.
        wrap_programs mv ln chmod touch rm
        interrupt "${@:2}"
        touch "$tmp/passed"
    ) &
}
use "$tmp/start-two"
mkdir -p "$root/proc"
give one
install_all
give two
install_all
is_version 'the start' two one
copy_root "$root" "$tmp/start-two-b"
give two-b
install_all
is_version 'the other start' two-b two
at_once start-two 'an update' install_all two one three 0 1
at_once start-two 'an install of the version before' install_all two one one 0 1
at_once start-two 'a rollback' rollback two one one 0 1
at_once start-two 'an update to a development version' develop_copy two one three 0 1
at_once start-two 'an update of our files' install_all two one two-b 2 1
at_once start-two-b 'a second update of our files' install_all two-b two two-c 3 0
at_once start-two-b 'an update after one of our files' install_all two-b two three 1 0
at_once start-two-b 'a rollback of our files' rollback two-b two two 0 1
wait
# What failed has said so.
for ((; rounds; rounds--)); do [[ -e $tmp/round-$rounds/passed ]] || exit 1; done

# --- 10. a damaged image in use -------------------------------------------------------------------------------------
# Without Apple's files or the key.
repair() { installer install --payload "$payload" --repair --root "$root"; }
daemon=libexec/darling/usr/sbin/iokitd
# The folders of the test have links to the same files, so what is damaged is always a new one.
spoil() { # IMAGE...: the same damaged file in each
    local image
    cp -p -- "$opt/$1/$daemon" "$tmp/spoiled"
    printf '\1' | dd of="$tmp/spoiled" bs=1 seek=2 conv=notrunc status=none
    for image; do ln -f -- "$tmp/spoiled" "$opt/$image/$daemon"; done
    rm -- "$tmp/spoiled"
}
differences() { builder verify "$opt/$1" 2>&1 || true; }
# All but the image in use.
others() { [[ $opt/previous -ef $opt/current ]] || image_files "$(readlink "$opt/previous")"; (cd "$opt" && find payload payload.previous apple -type f -exec stat -c '%n %a %i %Y' {} + | LC_ALL=C sort); readlink "$opt/current" "$opt/previous"; }
repairs() { # START WORDS WHAT COMMAND...: what the command does to the image is repaired. WORDS are what is said about it
    local kept
    copy_root "$tmp/$1" "$tmp/other"
    "${@:4}"
    [[ $(differences current) == *"$2"* ]] || fail "$3: the test does no damage: $(differences current)"
    kept=$(others)
    repair
    [[ $status == 0 && -z $(differences current) ]] && grep -qxF "repaired /opt/sugarplum/$(active)" "$tmp/out" && grep -qF -- "$2" "$tmp/out" || fail "$3: status $status, $(differences current)"
    [[ $(others) == "$kept" ]] || fail "$3: more was changed: $(diff <(echo "$kept") <(others) | head -5)"
}
in_json() { # PYTHON FILE: changes the JSON file x of an image
    python3 -I -c "import json, sys; x = json.load(open(sys.argv[1])); $1; json.dump(x, open(sys.argv[1] + '.other', 'w'))" "$2"
    mv -- "$2.other" "$2"
}
give two
two=$(readlink "$tmp/start-two/opt/sugarplum/current") one=$(readlink "$tmp/start-two/opt/sugarplum/previous")
image=$tmp/other/opt/sugarplum/$two
repairs start-two 'iokitd: has another content' 'a changed file' spoil "$two"
is_version 'a changed file' two one
rollback
is_version 'a rollback after a repair' one two
repairs start-two 'iokitd is missing' 'a missing file' rm "$image/$daemon"
is_version 'a missing file' two one
repairs start-two 'extra.dylib is not in image.json' 'an extra file' put extra "$image/libexec/darling/usr/lib/extra.dylib"
is_version 'an extra file' two one
repairs start-two 'has the mode 0700' 'another mode of a folder' chmod 700 "$image/libexec/darling/usr/lib"
repairs start-two 'Data/Users: leads to' 'another link' ln -sfn /nowhere "$image/libexec/darling/System/Volumes/Data/Users"
# What the next image would take folders and links from.
repairs start-two 'image-inputs.json: has another content' 'other lists' in_json 'next(e for l in x["listings"].values() for e in l["entries"].values() if e["type"] == "link")["target"] = "nowhere"' "$image/image-inputs.json"
# In the file that both have. The one before is not changed, also not for the better, and so there is no way back to it.
repairs start-two 'iokitd: has another content' 'a changed file of both images' spoil "$two" "$one"
[[ $(differences "$one") == *'iokitd: has another content' ]] || fail 'the version before was changed'
rollback
fails 9 'the version before is damaged' 'a rollback to the same damage'
is_version 'after that' two one
# With half a record it takes nothing from the damaged one.
half_a_record() { head -c 1000 "$image/image.json" > "$tmp/half"; mv "$tmp/half" "$image/image.json"; }
repairs start-two 'is not an image of ours' 'half a record' half_a_record
is_version 'half a record' two one
# The version before has the same image.
give two-b
repairs start-two-b 'iokitd: has another content' 'an image of both versions' spoil "$two"
is_version 'an image of both versions' two-b two
rollback
is_version 'a rollback in the repaired image' two two-b

# Nothing to repair, and nothing that is asked for.
give two
copy_root "$tmp/start-two" "$tmp/other"
before=$(listing)
repair
[[ $status == 0 && $(listing) == "$before" ]] || fail "a repair of nothing: status $status"
spoil "$two"
install_all
[[ $status == 0 && $(differences current) == *iokitd* ]] || fail "without --repair: status $status"
installer rollback --repair --root "$root"
((status == 2)) || fail "a rollback with --repair: status $status"
before=$(listing)
unchanged() { # CODE WORDS WHAT
    fails "$@"
    [[ $(listing) == "$before" ]] || fail "$3: something was changed: $(diff <(echo "$before") <(listing) | head -5)"
}
process /opt/sugarplum/payload/bin/sugarplum-windowserver
repair
unchanged 3 'session is running' 'a repair in a session'
process "/opt/sugarplum/$two/bin/darling"
repair
unchanged 4 'The image stays as it was' 'a repair while a Darling runs'
aside "$root/proc/4711"
# The damaged one stays if there can be no other: the disk is full, or one of Apple's files is damaged too.
printf '#!/bin/sh\necho; echo "disk 9 9 1 0%% /"\n' > "$tmp/plain/df"
chmod +x "$tmp/plain/df"
repair
rm "$tmp/plain/df"
unchanged 7 'The system image needs' 'a repair on a full disk'
echo damaged > "$tmp/spoiled"
mv "$tmp/spoiled" "$opt/apple/20G1443/finder-icons/Versions/A/file"
rm "$opt/$two/libexec/darling/Versions/A/file"
before=$(listing)
repair
unchanged 1 'could not make the image' "a repair with a damaged file of Apple's"
give three
spoil_and_repair() { spoil "$(active)"; repair; }
late_darling 'a Darling that starts before the end of a repair' spoil_and_repair
[[ $(differences current) == *iokitd* ]] || fail 'the image was exchanged under a Darling'
is_version 'a Darling that starts before the end of a repair' three two-b

# Killed: as the image is made, and before each change from the one on that closes the damaged one.
give two
copy_root "$tmp/start-two" "$tmp/damaged"
spoil "$two" "$one"
copy_root "$tmp/damaged" "$tmp/other"
echo 'if [[ "$*" == *"image.py build"* ]]; then mkdir -p "${@: -3:1}/half"; kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-python3"
before=$(others)
repair
rm "$tmp/at-python3"
[[ $status == 137 && $(differences current) == *iokitd* && $(others) == "$before" ]] || fail "killed as the image is made: status $status"
repair
[[ $status == 0 && -z $(differences current) && $(others) == "$before" ]] || fail "after that: status $status"
is_version 'after that' two one
run_at "$tmp/damaged" each repair
((status == 0)) || fail "a repair: status $status"
states=$(< "$tmp/count") outcome=''
for ((at = 1; at <= states; at++)); do
    state="a repair, killed at step $at ($(cat "$tmp/state-$at.txt"))"
    use "$tmp/state-$at"
    found=$(differences current)
    case $found in
        '') result=whole ;;
        *iokitd*) result=damaged; [[ $(wc -l <<< "$found") == 1 ]] || fail "$state: $found" ;;
        *) fail "$state: $found" ;;
    esac
    matches && [[ $(others) == "$before" ]] || fail "$state: more than the image was changed"
    if [[ $(stat -c %a "$opt/$two") == 700 ]]; then result+=-closed; fi
    if [[ $outcome != *" $result" ]]; then outcome+=" $result"; fi
    repair
    [[ $status == 0 && -z $(differences current) && $(others) == "$before" ]] || fail "$state, then again: status $status, $(differences current)"
    is_version "$state, then again" two one
done
[[ $outcome == ' damaged damaged-closed whole-closed whole' ]] || fail "a repair goes through$outcome"
for ((at = 1; ; at++)); do
    run_at "$tmp/damaged" "$at" repair
    if ((status == 0)); then break; fi
    ((status == 143)) && [[ $(last) == *'stopped by a signal' ]] || fail "a repair, stopped at step $at: status $status"
    found=$(differences current)
    [[ -z $found || $found == *'iokitd: has another content' ]] || fail "a repair, stopped at step $at: $found"
    is_version "a repair, stopped at step $at" two one
    [[ $(others) == "$before" ]] || fail "a repair, stopped at step $at: more than the image was changed"
done
((at > 2)) || fail "a repair: only $at steps"
echo "a repair: ok at each of $states steps:$outcome"
plain=
use "$first_root"
cp "$tmp/launcher" "$own"

# --- 6. restart-needed and uninstall --------------------------------------------------------------------------------
# SDDM has read the setting if it started later.
installer restart-needed --root "$root"
((status != 0)) || fail 'an SDDM that does not run needs a restart'
printf '#!/bin/sh\necho 4712\n' > "$tmp/bin/pgrep"
for wanted in '0 2020-01-01' '1 2090-01-01'; do
    printf '#!/bin/sh\necho "%s"\n' "${wanted#* }" > "$tmp/bin/ps"
    chmod +x "$tmp/bin/ps"
    installer restart-needed --root "$root"
    [[ $status == "${wanted% *}" ]] || fail "SDDM of ${wanted#* }: status $status"
done
put image "$opt/images/1/file"
put prefix "$root/home/carol/.local/share/sugarplum/prefix/file"
put other "$root/etc/sddm.conf.d/other.conf"
mkdir "$opt/payload.new-abcdef" "$into.new-abcdef"
touch "${leftovers[@]}"
printf 'if [[ "$*" == *%q ]]; then ls %q > %q; fi\n' "$opt/lock" "$opt" "$tmp/at-the-end" > "$tmp/at-rm"
installer uninstall --root "$root"
((status == 0)) && [[ $(last) == "NOTE: /opt/sugarplum stays, because there is something in it that is not Sugarplum's: images/1/file" ]] || fail "uninstall: status $status"
rm "$tmp/at-rm"
[[ $(xargs < "$tmp/at-the-end") == 'images lock' && ! -e $opt/lock ]] || fail "the lock is not the last to go: $(cat "$tmp/at-the-end")"
left=$(cd "$root" && find . -path ./proc -prune -o -type f -print | LC_ALL=C sort | xargs)
[[ $left == './etc/sddm.conf.d/other.conf ./home/carol/.local/share/sugarplum/prefix/file ./opt/sugarplum/images/1/file' ]] || fail "uninstall leaves: $left"
[[ ! -e $root/etc/sugarplum && ! -e $opt/apple ]] || fail 'uninstall leaves empty folders'
installer uninstall --root "$root"
((status == 0)) || fail 'uninstall twice'

# Whatever is there of ours. Only the lists of things in the other folders say if something was forgotten.
plain=1
use "$tmp/rest"
mkdir -p "$root/proc" "$root/opt"
chmod 755 "$root" "$root/opt"
gone() { # WHAT
    ((status == 0)) || fail "$1: status $status"
    left=$(find "$root" -path "$root/proc" -prune -o ! -type d -print; find "$root/opt" "$root/etc" -mindepth 1 -name '*sugarplum*' 2>/dev/null || true)
    [[ -z $left && $(last) == removed* ]] || fail "$1 leaves: $left"
}
put half "$opt/setup/apple.partial/dyld/file"
chmod 700 "$opt/setup"
uninstall
gone 'an uninstall of what a first setup left'
put file "$opt/setup/apple/ui/file"
put half "$opt/images/0123456789abcdef.new-remove/lib/file"
uninstall
gone 'an uninstall of leftovers'
damage_all() {
    copy_root "$tmp/start-two" "$tmp/other"
    aside "$opt/previous/image.json"
    : > "$tmp/empty"
    mv "$tmp/empty" "$opt/current/image.json"
    put file "$opt/setup/apple/ui/file"
    put file "$opt/payload.new-abcdef/bin/file"
    put file "$opt/images/0123456789abcdef.new-abcdef/bin/file"
    put file "$opt/images/0123456789abcdef/bin/file"
    ln -s /nowhere "$opt/images/00000000000000ff"
    touch "$root/etc/sugarplum/dsmos-key.new-abcdef"
}
damage_all
uninstall
gone 'an uninstall with damaged images'
damage_all
aside "$opt/current"
put file "$opt/current/file" # which should be a link
uninstall
gone 'an uninstall without a link'
for step in mv rm; do
    damage_all
    echo 'if [[ "$*" == *.new-remove ]]; then kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-$step"
    uninstall
    rm "$tmp/at-$step"
    [[ $status == 137 && -d $opt/images && ! -e $opt/payload ]] || fail "an uninstall that is killed at an image ($step): status $status"
    uninstall
    gone "an uninstall after one that was killed at an image ($step)"
done
# Never with something left and nobody told.
damage_all
printf 'if [[ "$*" == *%q* ]]; then mkdir -p %q; ln -sfn %q %q; fi\n' "$opt/payload" "$root/proc/4711" "/opt/sugarplum/images/0123456789abcdef/bin/darling" "$root/proc/4711/exe" > "$tmp/at-rm"
uninstall
rm "$tmp/at-rm"
fails 4 'Some of Sugarplum is removed already' 'a Darling that starts in an uninstall'
[[ -e $opt/lock ]] || fail 'the lock is gone, but an image is not'
aside "$root/proc/4711"
if ((EUID != 0)); then
    chmod 500 "$opt/images/0123456789abcdef/bin"
    uninstall
    [[ $status == 1 && -e $opt/lock ]] || fail "an image that cannot be removed: status $status"
    chmod 700 "$opt/images/"*/bin
fi
uninstall
gone 'an uninstall in the end'
plain=
echo 'uninstall ok'

# --- 7. the key -----------------------------------------------------------------------------------------------------
[[ -s $tmp/arguments && -s $tmp/output ]] || fail 'nothing was recorded'
if grep -qF "${secret:0:20}" "$tmp/arguments" "$tmp/output" "$tmp"/round-*/{arguments,output}; then fail 'the key is in the output or in an argument'; fi
echo 'install: ok'
