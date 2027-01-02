# shellcheck shell=bash
# The files (1 to 5 in test-install.sh): a first install, the same again, refusals, sessions and the lock, and whose rights read
# what is given.
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
# --- 1. the first install -------------------------------------------------------------------------------------------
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
printf 'if [[ "$*" == "-I - check"* ]]; then stat -c %%a %q/*.new-* >> %q; fi\n' "$opt/versions" "$tmp/modes" > "$tmp/at-python3"
install_all
rm "$tmp/at-python3"
((status == 0)) && [[ $(cat "$tmp/modes") == 700 ]] || fail "the mode of the copy: status $status, $(cat "$tmp/modes")"
order=$(sed -nE "s#$opt/versions/[0-9a-f]{12}\\.new-[A-Za-z0-9]{6}#VERSION.new#g; s#versions/[0-9a-f]{12}#VERSION#g; s#$opt/images/[0-9a-f]{16}\\.new-[A-Za-z0-9]{6}#IMAGE.new#g; s#images/[0-9a-f]{16}#IMAGE#g; s#$opt/#OPT/#g; s#$opt\$#OPT#; /^(sync|mv|ln|touch) |^chmod .* OPT.IMAGE/p" "$tmp/arguments")
[[ $order == 'sync -f IMAGE.new
mv -T -- IMAGE.new OPT/IMAGE
sync -f OPT/images
sync -f VERSION.new
touch -- OPT/IMAGE/libexec/darling
chmod 0700 -- OPT/IMAGE
mv -T -- VERSION.new OPT/VERSION
sync -f OPT/versions
touch -- OPT/VERSION
ln -sfn -- VERSION OPT/payload.before.new-switch
mv -fT -- OPT/payload.before.new-switch OPT/payload.before
ln -sfn -- VERSION OPT/payload.new-switch
mv -fT -- OPT/payload.new-switch OPT/payload
sync -f OPT
mv -fT -- OPT/payload.before OPT/payload.previous
ln -sfn -- IMAGE OPT/current.new-switch
mv -fT -- OPT/current.new-switch OPT/current
sync -f OPT
chmod 0755 -- OPT/IMAGE
sync -f OPT/images
ln -sfn -- IMAGE OPT/previous.new-switch
mv -fT -- OPT/previous.new-switch OPT/previous
mv -T -- OPT/VERSION VERSION.new
mv -T -- OPT/IMAGE IMAGE.new' ]] || fail "the order in which the payload and the image are replaced: $order"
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
mkdir "$opt/"{payload.new-abcdef,versions/0123456789ab.new-abcdef,payload.new-by-hand}
ln -s versions/0123456789ab "$opt/versions/0123456789ab"
leftovers=("$root"/{etc/sugarplum/dsmos-key,usr/local/bin/sugarplum-session,usr/local/share/wayland-sessions/sugarplum.desktop,etc/sddm.conf.d/sugarplum.conf}.new-abcdef)
touch "${leftovers[@]}"
install_all
[[ $status == 0 && $(stat -c %s "$into/$cache") == 2449473536 && ! -e $opt/payload.new-abcdef && $(versions) =~ ^[0-9a-f]{12}\ [0-9a-f]{12}$ && -z $(ls -d "${leftovers[@]}" 2>/dev/null || true) && -d $opt/payload.new-by-hand ]] ||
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
during() {
    install_all
    refused "during a session: $1" 'session is running (pid 4711)'
    installer uninstall --root "$root"
    refused "uninstall during a session: $1" 'session is running (pid 4711)'
}
process "$compositor" sugarplum-windowserver --tty
during compositor
process /opt/sugarplum/versions/0123456789ab/bin/sugarplum-windowserver sugarplum-windowserver --tty
during 'compositor of a version'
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
    cp "$payload/runtime/cache.py" "$tmp/"
    cat > "$tmp/bin/setpriv" <<EOF
#!$BASH
[[ "\$1 \$2 \$3 \$5 \$6 \$7" == "--reuid $EUID --regid --clear-groups --no-new-privs --" ]] || { echo "setpriv: \$*" >&2; exit 2; }
[[ ! -e /dev/fd/8 ]] || touch "$tmp/has-the-lock"
AS_OWNER=@ exec "\${@:8}"
EOF
    chmod +x "$tmp/bin/setpriv"
    aside "$into"
    aside "$opt/payload"
    aside "$opt/versions"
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
