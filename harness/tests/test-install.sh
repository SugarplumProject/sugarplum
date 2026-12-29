#!/usr/bin/env bash
# Offline tests (no VM, no root) of runtime/install.sh with --root, made-up files of ours and of Apple's (image-inputs.sh), and an
# empty file that has the size and the UUID of the shared cache:
#  1. a first install: every file is in its place, for anybody to read and only its owner to write;
#  2. the same again changes nothing, and a changed file replaces only its own tree, without copying the cache again;
#  3. what it must not install is refused, and the installed files stay as they were;
#  4. it refuses while anybody has a session, and nobody gets one while it runs;
#  5. files that belong to a user are read with that user's rights alone;
#  6. uninstall removes what install made, and nothing else;
#  7. the key is never in the output or in the arguments of a program;
#  8. a changed library gives a new image and changes nothing in the old one, which stays as `previous`. Older ones go, but no folder that
#     is not an image of ours. Nothing is switched while a Darling runs, and a run that was cut short leaves a system that is all old or
#     that the next run completes.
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
# a user's rights are what it has (5). A script $tmp/at-PROGRAM is run before it.
for program in cp mv dd stat cmp chmod tr od mktemp python3 rm tar cat test sync flock ln touch; do
    # shellcheck disable=SC2016
    printf '#!%s\nprintf "%%s\\n" "${AS_OWNER:-}%s $*" >> %q\nif [[ -e %q ]]; then source %q; fi\nexec %q "$@"\n' "$BASH" "$program" "$tmp/arguments" "$tmp/at-$program" "$tmp/at-$program" \
        "$(type -P "$program")" > "$tmp/bin/$program"
done
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep" # no SDDM
chmod +x "$tmp/bin/"*

installer() { status=0; PATH=$tmp/bin:$PATH bash "$payload/runtime/install.sh" "$@" > "$tmp/out" 2>&1 || status=$?; cat "$tmp/out" >> "$tmp/output"; }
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
order=$(sed -nE "s#$opt/payload\\.new-[A-Za-z0-9]{6}#NEW#g; s#$opt/images/[0-9a-f]{16}\\.new-[A-Za-z0-9]{6}#IMAGE.new#g; s#$opt/images/[0-9a-f]{16}#IMAGE#g; s#$opt#OPT#g; /^(sync|mv|ln|touch) |^rm -rf -- NEW\$/p" "$tmp/arguments")
[[ $order == 'sync -f IMAGE.new
mv -T -- IMAGE.new IMAGE
sync -f OPT/images
sync -f NEW
mv --exchange -T -- NEW OPT/payload
sync -f OPT
rm -rf -- NEW
touch -- IMAGE/libexec/darling
ln -sfn -- images/'*' OPT/previous.new-switch
mv -fT -- OPT/previous.new-switch OPT/previous
ln -sfn -- images/'*' OPT/current.new-switch
mv -fT -- OPT/current.new-switch OPT/current
sync -f OPT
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
for arguments in '' "install --root $root" "install --payload $payload --apple $apple --root $root" 'install --payload' "remove --root $root" 'install --force yes'; do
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
in_vain 'a locked file' 'a Sugarplum session or another install.sh is running'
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
((status == 0)) || fail "uninstall: status $status"
rm "$tmp/at-rm"
[[ $(xargs < "$tmp/at-the-end") == 'images lock' && ! -e $opt/lock ]] || fail "the lock is not the last to go: $(cat "$tmp/at-the-end")"
left=$(cd "$root" && find . -path ./proc -prune -o -type f -print | LC_ALL=C sort | xargs)
[[ $left == './etc/sddm.conf.d/other.conf ./home/carol/.local/share/sugarplum/prefix/file ./opt/sugarplum/images/1/file' ]] || fail "uninstall leaves: $left"
[[ ! -e $root/etc/sugarplum && ! -e $opt/apple ]] || fail 'uninstall leaves empty folders'
installer uninstall --root "$root"
((status == 0)) || fail 'uninstall twice'
echo 'uninstall ok'

# --- 7. the key -----------------------------------------------------------------------------------------------------
[[ -s $tmp/arguments && -s $tmp/output ]] || fail 'nothing was recorded'
if grep -qF "${secret:0:20}" "$tmp/arguments" "$tmp/output"; then fail 'the key is in the output or in an argument'; fi
echo 'install: ok'
