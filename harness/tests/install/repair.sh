# shellcheck shell=bash
# A damaged image in use (10 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_versions
make_starts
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
others() { [[ $opt/previous -ef $opt/current ]] || image_files "$(readlink "$opt/previous")"; (cd "$opt" && find payload/ payload.previous/ apple -type f -exec stat -c '%n %a %i %Y' {} + | LC_ALL=C sort); readlink "$opt/current" "$opt/previous"; }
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
