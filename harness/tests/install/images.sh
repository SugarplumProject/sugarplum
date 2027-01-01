# shellcheck shell=bash
# System images (8 in test-install.sh): an update, a Darling that runs, damaged images, and a run that is cut short.
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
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

cp "$tmp/launcher" "$own"
