# shellcheck shell=bash
# A development version (11 in test-install.sh), and installations from before there was a payload.previous (9).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_versions
# `development` in the payload says so, and from where. It goes with its payload.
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
