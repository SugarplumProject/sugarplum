# shellcheck shell=bash
# Named and temporary versions (12 in test-install.sh): which ones stay, switch, back and remove, and what each refuses.
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_named
steps() { sed -n 's/^step //p' "$tmp/out" | xargs; }
# The compositors of all versions.
contents() { cat "$opt"/versions/*/bin/sugarplum-windowserver | LC_ALL=C sort | xargs; }
# Every file of each version and image, which no switch may touch.
files() { (cd "$opt" && find versions images -type f -exec stat -c '%n %i %a %s %Y' {} + | LC_ALL=C sort); }
version_with() { # CONTENT: the newest version
    local folder
    while read -r _ folder; do
        if [[ $(cat "$folder/bin/sugarplum-windowserver") == "$1" ]]; then echo "${folder##*/}"; return 0; fi
    done < <(stat -c '%.9Y %n' "$opt"/versions/*/image-id | LC_ALL=C sort -rn | sed 's|/image-id$||')
}
unchanged() { # CODE WORDS WHAT
    fails "$@"
    [[ $(listing) == "$before" ]] || fail "$3: something was changed: $(diff <(echo "$before") <(listing) | head -5)"
}

# --- which ones stay ------------------------------------------------------------------------------------------------
use "$tmp/start-named"
# The one without a name is gone. two-b has the image of two.
[[ $(contents) == 'three two two-b' && $(images | wc -w) == 2 ]] || fail "three named versions: $(contents), $(images)"
[[ $(cat "$opt/payload/name") == n-three && $(stat -c %a "$opt/payload/name") == 644 ]] || fail 'the name'
# Darling's archive is one file in all of them, but not the given one.
[[ $(stat -c %i "$opt"/versions/*/darling/darling.tar.zst | sort -u | wc -l) -eq 1 && $(contents | wc -w) == 3 ]] || fail 'the versions do not share their files'
[[ ! $payload/darling/darling.tar.zst -ef $opt/payload/darling/darling.tar.zst && $(stat -c %h "$payload/darling/darling.tar.zst") == 1 ]] || fail 'a version shares a file with what was given'

# --- switch ---------------------------------------------------------------------------------------------------------
copy_root "$tmp/start-named" "$tmp/other"
before=$(files)
echo : > "$tmp/at-any" # so that the programs write down that they ran
: > "$tmp/arguments"
switch n-one --progress
[[ $status == 0 && $(steps) == 'check verify switch session' ]] || fail "a switch: status $status, $(steps)"
is_state 'a switch' two-b,three,
[[ $(files) == "$before" ]] || fail 'a switch changed a file'
grep -q 'image.py verify' "$tmp/arguments" && ! grep -qE 'image.py build|^tar ' "$tmp/arguments" || fail 'a switch copies or builds something'
# The same image. It is in use, and so it is not read again.
: > "$tmp/arguments"
switch n-two
is_state 'a switch in the same image' two,two-b,
if grep -q 'image.py' "$tmp/arguments"; then fail 'a switch in the same image reads it'; fi
aside "$tmp/at-any"
rollback
is_state 'a rollback after a switch' two-b,two,
switch "$(version_with three)"
is_state 'a switch to an ID' three,two-b,
before=$(listing)
switch n-three
[[ $status == 0 && $(listing) == "$before" ]] || fail "a switch to the version in use: status $status"
switch n-none
unchanged 10 'there is no installed version n-none' 'a switch to what is not there'
switch 0123456789ab
unchanged 10 'there is no installed version 0123456789ab' 'a switch to an ID that is not there'
for words in switch 'switch --progress' 'switch -n' 'switch n/../*' remove 'switch n-one --name n-two' 'rollback --name n-two' 'back --temporary'; do
    read -ra arguments <<< "$words"
    installer "${arguments[@]}" --root "$root"
    unchanged 2 'usage: ' "the arguments '$words'"
done
for name in '' -n .n 'n two' $'n\ntwo' n\;two "$(printf 'n%.0s' {1..101})" 0123456789ab; do
    named "$name"
    unchanged 2 'usage: ' "the name '$name'"
done
process "/opt/sugarplum/versions/$(version)/bin/sugarplum-windowserver" sugarplum-windowserver
for command in 'switch n-one' back 'try n-try' 'remove n-two'; do
    read -ra arguments <<< "$command"
    "${arguments[@]}"
    unchanged 3 'session is running (pid 4711)' "$command during a session"
done
process "/opt/sugarplum/$(active)/bin/darling"
switch n-one
unchanged 4 'This version stays' 'a switch while a Darling runs'
aside "$root/proc/4711"
switch n-one
process "/opt/sugarplum/$(active)/bin/darling"
switch n-two
is_state 'a switch in the image of a Darling' two,two-b,
aside "$root/proc/4711"
copy_root "$tmp/start-named" "$tmp/versions"
switch_one() { switch n-one; }
late_darling 'a Darling that starts before a switch' switch_one
is_state 'a Darling that starts before a switch' three,two,

# --- an installed version that is used again --------------------------------------------------------------------------
copy_root "$tmp/start-named" "$tmp/other"
give two-b
before=$(files) id=$(version_with two-b)
named n-one
[[ $status == 0 && $(files) == "$before" && $(version) == "$id" ]] || fail "an install of what is there: status $status"
is_state 'an install of what is there' two-b,three,
# The same files under another name are another version, but not another file.
named n-copy
[[ $status == 0 && $(version) != "$id" && $(images | wc -w) == 2 && $opt/payload/bin/sugarplum-windowserver -ef $opt/versions/$id/bin/sugarplum-windowserver ]] || fail "another name: status $status"
is_state 'another name' two-b,two-b,
[[ $(contents) == 'three two two-b two-b' ]] || fail "another name: $(contents)"
install_all
[[ $status == 0 && ! -e $opt/payload/name ]] || fail "without a name: status $status"
# A newer one of the same name takes the place of the old one, which is still there for a rollback.
give five
named n-one
is_state 'a newer version of a name' five,two-b,
[[ $(contents) == 'five three two two-b two-b' ]] || fail "a newer version of a name: $(contents)"
give three
named n-three
is_state 'an install of an older one' three,five,
[[ $(contents) == 'five three two two-b' ]] || fail "what an install removes: $(contents)"
switch n-one
is_state 'a switch to the newest of a name' five,three,
# Damage stays where it is, and a file with other rights is another one.
copy_root "$tmp/start-named" "$tmp/other"
part=overlays/usr/lib/liba.dylib
damaged=$opt/versions/$(version_with three)/$part
tr a-z A-Z < "$damaged" > "$tmp/file"
chmod 644 "$tmp/file"
mv "$tmp/file" "$damaged"
other=$opt/versions/$(version_with two)
cp "$other/$part" "$tmp/file"
chmod 600 "$tmp/file"
mv "$tmp/file" "$other/$part"
give three
named n-three
[[ $status == 0 && $(stat -c %a "$opt/payload/$part") == 644 ]] && cmp -s "$opt/payload/$part" "$payload/$part" || fail 'a damaged file got into a new version'
[[ ! $opt/payload/$part -ef $damaged && ! $opt/payload/$part -ef $other/$part && $opt/payload/darling/darling.tar.zst -ef $other/darling/darling.tar.zst ]] || fail 'which files are shared'

# --- temporary versions -----------------------------------------------------------------------------------------------
use "$tmp/start-chosen"
[[ $(cat "$opt/payload/name") == n-four && $(contents) == 'four three two two-b' ]] || fail "a temporary version: $(contents)"
copy_root "$tmp/start-chosen" "$tmp/other"
before=$(listing)
give four
try n-four
[[ $status == 0 && $(listing) == "$before" ]] || fail "the same temporary version again: status $status"
back --progress
[[ $status == 0 && $(steps) == 'check switch session' ]] || fail "back: status $status, $(steps)"
is_state back three,two,
before=$(listing)
back
[[ $status == 0 && $(listing) == "$before" ]] || fail "back from nothing: status $status"
rollback
is_state 'a rollback after back' two,three,
# It stays as any other, and is there for the next time.
before=$(files)
try n-four
[[ $status == 0 && $(files) == "$before" ]] || fail "a temporary version again: status $status"
is_state 'a temporary version again' four,three,two
give five
try n-five
is_state 'a second temporary version' five,three,two
switch n-five
is_state 'a temporary version that is chosen' five,two,
give four
try n-four
named n-four
is_state 'a temporary version that is installed' four,five,
# What is in use already is no temporary one.
before=$(listing)
try n-four
[[ $status == 0 && $(listing) == "$before" ]] || fail "what is in use, for now: status $status"
# How the chosen version was installed is not changed.
elsewhere=$tmp/elsewhere
cp -R "$payload" "$elsewhere"
before=$(files)
installer install --payload "$elsewhere" --root "$root" --name n-four --temporary --development
[[ $status == 0 && $(files) == "$before" ]] || fail "a temporary install changed an installed version: status $status"
# Each of these ends the use of the temporary version first.
ends() { # WHAT STATE COMMAND...
    copy_root "$tmp/start-chosen" "$tmp/other"
    "${@:3}"
    ((status == 0)) || fail "$1: status $status"
    is_state "$1" "$2"
}
give five
ends 'an install while a temporary version is in use' five,three, named n-five
ends 'a switch while a temporary version is in use' two-b,three, switch n-one
ends 'a switch to the chosen version' three,two, switch n-three
ends 'a rollback while a temporary version is in use' two,three, rollback
rollback
is_state 'a second rollback' three,two,
give three
ends 'an install of the chosen version' three,two, named n-three
# The temporary version is the one before.
give two
back_and_rollback() { back; is_state 'back from the version before' three,two,; rollback; }
before_and_then() { back; try n-two; is_state 'the version before, for now' two,two,three; "$@"; }
ends 'the version before for now, then back and a rollback' two,three, before_and_then back_and_rollback
ends 'the version before for now, then a rollback' two,three, before_and_then rollback
ends 'the version before for now, then a switch to it' two,three, before_and_then switch n-two
# Nothing was there before.
use "$tmp/first"
mkdir -p "$root/proc"
chmod 755 "$root"
back
[[ $status == 0 && ! -e $root/opt ]] || fail "back without an installation: status $status"
switch n-one
fails 10 'not installed' 'a switch without an installation'
installer install --payload "$payload" --apple "$apple" --key "$key" --root "$root" --name n-two --temporary
is_state 'a temporary version as the first one' two,,

# --- a chosen version that is damaged ----------------------------------------------------------------------------------
lose() { # WHAT STATE PATH: back says that there is no way back
    aside "$opt/$3"
    back
    fails 9 'cannot be used any more' "$1"
    is_state "$1" "$2"
}
copy_root "$tmp/start-chosen" "$tmp/other"
lose 'back to a version without its compositor' four,two, chosen/bin/sugarplum-windowserver
copy_root "$tmp/start-chosen" "$tmp/other"
lose 'back to a version without its image' four,two, "images/$(cat "$opt/chosen/image-id")"
rollback
is_state 'a rollback after that' two,four,
copy_root "$tmp/start-chosen" "$tmp/other"
aside "$opt/chosen/image-id"
tidy
is_state 'a chosen version that is not complete' four,two,
copy_root "$tmp/start-chosen" "$tmp/other"
aside "$opt/chosen/bin/sugarplum-windowserver"
give five
named n-five
((status == 0)) && grep -q 'n-three .* cannot be used any more' "$tmp/out" || fail "an install after the chosen version was damaged: status $status"
is_state 'an install after the chosen version was damaged' five,four,
# The version before is the one in use, and is not the one before any more.
copy_root "$tmp/start-chosen" "$tmp/other"
give two
try n-two
aside "$opt/versions/$(version chosen)"
tidy
is_state 'a chosen version that is gone, and the one before is in use' two,,
rollback
fails 6 'there is no version before' 'a rollback then'
# One whose image is gone is none that stays.
copy_root "$tmp/start-chosen" "$tmp/other"
switch n-one
switch n-three
aside "$opt/images/$(cat "$opt/versions/$(version_with four)/image-id")"
switch n-four
fails 9 'is gone. This one stays' 'a switch to a version without its image'
is_state 'a switch to a version without its image' three,two-b,
tidy
[[ $(contents) == 'three two two-b' ]] || fail "a version without its image stays: $(contents)"
# A switch to what cannot be used changes nothing, also if a temporary version is in use.
copy_root "$tmp/start-chosen" "$tmp/other"
aside "$opt/versions/$(version_with two-b)/bin/sugarplum-mach-relay"
before=$(listing)
switch n-one
unchanged 9 'bin/sugarplum-mach-relay is missing' 'a switch to a version that lacks a file'
copy_root "$tmp/start-named" "$tmp/other"
switch n-one
cp "$opt/previous/libexec/darling/usr/sbin/iokitd" "$tmp/file"
mv "$tmp/file" "$opt/previous/libexec/darling/usr/sbin/iokitd"
damage "$(readlink "$opt/previous")"
before=$(listing)
switch n-three
unchanged 9 'is damaged: see the files' 'a switch to a damaged image'

# --- remove -------------------------------------------------------------------------------------------------------------
copy_root "$tmp/start-chosen" "$tmp/other"
before=$(listing)
remove n-four
unchanged 11 'is in use' 'a removal of the version in use'
remove n-three
unchanged 11 'is the chosen one' 'a removal of the chosen version'
remove n-none
unchanged 10 'there is no installed version' 'a removal of nothing'
remove n-one
[[ $status == 0 && $(contents) == 'four three two' && $(images | wc -w) == 3 ]] || fail "a removal: status $status, $(contents)"
is_state 'a removal' four,two,three
installer remove n-two --root "$root" --progress
[[ $status == 0 && $(steps) == 'check remove' && $(contents) == 'four three' && $(images | wc -w) == 2 ]] || fail "a removal of the version before: status $status, $(contents)"
is_state 'a removal of the version before' four,,three
back
is_state 'back after that' three,,
# One by its ID, and all of a name.
give five
named n-five
give two
named n-five
switch n-three
[[ $(contents) == 'five four three two' ]] || fail "before a removal: $(contents)"
remove "$(version_with four)"
[[ $status == 0 && $(contents) == 'five three two' ]] || fail "a removal by the ID: status $status, $(contents)"
is_state 'a removal by the ID' three,two,
remove n-five
[[ $status == 0 && $(contents) == three && $(images | wc -w) == 1 ]] || fail "a removal of all versions of a name: status $status, $(contents)"
is_state 'a removal of all versions of a name' three,,

# --- the limit, and space -----------------------------------------------------------------------------------------------
# Of those that may go, so many stay. A smaller number takes less time here.
[[ $(grep -c '^kept_versions=8$' "$payload/runtime/install.sh") == 1 ]] || fail 'how many versions stay'
sed 's/^kept_versions=8$/kept_versions=2/' "$payload/runtime/install.sh" > "$tmp/file"
cat "$tmp/file" > "$payload/runtime/install.sh"
use "$tmp/many"
mkdir -p "$root/proc"
chmod 755 "$root"
for name in one two three four; do
    give "$name"
    installer install --payload "$payload" --apple "$apple" --key "$key" --root "$root" --name "n-$name"
done
[[ $(contents) == 'four one three two' ]] || fail "as many as may stay: $(contents)"
switch n-one
switch n-four
is_state 'before the limit' four,one,
give five
named n-five
[[ $(contents) == 'five four one three' ]] && grep -q '^removed the version n-two ' "$tmp/out" || fail "the one that was switched to longest ago stays: $(contents)"
# A disk that is full as long as a path is there.
full() { # PATH
    printf '#!%s\necho\nif [[ -e %q ]]; then echo "disk 9 9 1 0%%%% /"; else echo "disk 9 9 99999999 0%%%% /"; fi\n' "$BASH" "$1" > "$tmp/plain/df"
    chmod +x "$tmp/plain/df"
}
copy_root "$root" "$tmp/start-many"
copy_root "$tmp/start-many" "$tmp/other"
give six
full "$opt/versions/$(version_with three)"
named n-six
((status == 0)) || fail "a full disk: status $status"
is_state 'a full disk' six,five,
[[ $(contents) == 'five four one six' ]] || fail "what makes room: $(contents)"
# The image of it goes too, and the next one if that is not enough.
copy_root "$tmp/start-many" "$tmp/other"
full "$opt/images/$(cat "$opt/versions/$(version_with one)/image-id")"
named n-six
[[ $status == 0 && $(contents) == 'five four six' ]] || fail "a full disk until the second version is gone: status $status, $(contents)"
# What is needed stays, whatever happens.
copy_root "$tmp/start-many" "$tmp/other"
full "$opt"
named n-six
fails 7 'MB are free' 'a disk that stays full'
[[ $(contents) == 'five four' ]] || fail "a disk that stays full: $(contents)"
is_state 'a disk that stays full' five,four,
# Apple's files are others, so the version n-three is copied. It is the next that would go.
copy_root "$tmp/start-many" "$tmp/other"
kept=$(cat "$apple/core/Versions/A/file")
put newest "$apple/core/Versions/A/file"
sign_trees "$apple"
give three
full "$opt/versions/$(version_with one)"
installer install --payload "$payload" --apple "$apple" --root "$root" --name n-three
[[ $status == 0 ]] && matches || fail "a version that is copied makes room: status $status, $(contents)"
put "$kept" "$apple/core/Versions/A/file"
sign_trees "$apple"
# While a Darling runs no image goes, and a version alone has nearly no space of its own.
copy_root "$tmp/start-many" "$tmp/other"
give five-b
full "$opt"
process "/opt/sugarplum/$(active)/bin/darling"
named n-six
fails 7 'MB are free' 'a full disk while a Darling runs'
aside "$root/proc/4711"
aside "$tmp/plain/df"
[[ $(contents) == 'five four one three' ]] || fail "a full disk while a Darling runs: $(contents)"
echo 'named versions ok'
