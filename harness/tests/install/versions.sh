# shellcheck shell=bash
# The version before (9 in test-install.sh): rollback, exit codes, and tidy.
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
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
    [[ ! -L $opt/payload.previous && ! -L $opt/previous && $(cat "$opt/current/$in_image") == three ]] || fail "without $lost: something is left"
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

give four
late_darling 'a Darling that starts before the switch of an install' install_all
[[ $(stat -c %a "$opt/images/"* | sort | xargs) == '700 700 755' ]] || fail 'the new image can be entered'
aside "$(find "$opt/images" -mindepth 1 -maxdepth 1 -newer "$library")"
is_version 'after that' three two-b
late_darling 'a Darling that starts before the switch of a rollback' rollback
is_version 'after that rollback' three two-b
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
copy_root "$tmp/versions" "$tmp/other"
before=$(listing)
mkdir "$opt/payload.new-abcdef" "$opt/versions/$(version).new-abcdef" "$opt/apple/20G1443.new-abcdef" "$opt/images/$(basename "$(active)").new-abcdef"
put '{"format": 1, "id": "0000000000000000"}' "$opt/images/0000000000000000/image.json"
tidy
((status == 0)) || fail "tidy: status $status"
kept tidy
is_version tidy three two-b
[[ $(images | wc -w) == 2 ]] || fail "tidy leaves the images $(images)"
# The link `payload` decides which version it is.
for cut in 'payload three two-b' 'current four three'; do
    read -r link now past <<< "$cut"
    echo 'if [[ "$*" == */'"$link"'.new-switch ]]; then kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-ln"
    install_all
    rm "$tmp/at-ln"
    [[ $status == 137 && $link == payload ]] || ! matches || fail "cut short before the link $link: status $status"
    tidy
    ((status == 0)) || fail "tidy after a run that was cut short before $link: status $status"
    only_settled=1
    is_version "tidy after a run that was cut short before $link" "$now" "$past"
    only_settled=
    [[ $(images | wc -w) == 2 && $(versions | wc -w) == 2 ]] || fail "tidy leaves the images $(images) and the versions $(versions)"
done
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
