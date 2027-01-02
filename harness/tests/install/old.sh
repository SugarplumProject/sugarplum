# shellcheck shell=bash
# Installations from before there were versions, and what an install.sh of an older working tree leaves (13 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_versions
make_named
# shellcheck source=harness/tests/install/older.sh
source "$here/install/older.sh"
copy_root "$tmp/versions" "$tmp/old"
as_older
before=$(cd "$opt" && find payload/ payload.previous/ images -type f -exec stat -c '%i %s %Y' {} + | LC_ALL=C sort)
images=$(images)
tidy
((status == 0)) || fail "an older installation: status $status"
is_state 'an older installation' three,two-b,
[[ $(cd "$opt" && find versions images -type f -exec stat -c '%i %s %Y' {} + | LC_ALL=C sort) == "$before" && $(images) == "$images" && $(versions | wc -w) == 2 ]] || fail 'an older installation was copied'
rollback
is_state 'a rollback in an older installation' two-b,three,
# It is an older installation for each command.
for command in 'install_all four,three,' 'rollback two-b,three,' 'back three,two-b,' 'install_all three,two-b,'; do
    copy_root "$tmp/versions" "$tmp/old"
    as_older
    give "$([[ $command == *four* ]] && echo four || echo three)"
    "${command% *}"
    ((status == 0)) || fail "${command% *} in an older installation: status $status"
    is_state "${command% *} in an older installation" "${command#* }"
done
copy_root "$tmp/versions" "$tmp/old"
as_older
uninstall
[[ $status == 0 && ! -e $opt ]] || fail "an uninstall of an older installation: status $status, $(ls "$opt")"

for steps in 1 2 3 4; do
    cut_older "$steps"
    tidy
    ((status == 0)) || fail "an older install that was cut short after step $steps: status $status"
    only_settled=1
    is_state "an older install that was cut short after step $steps" "$( ((steps > 2)) && echo three,two, || echo two,four,)"
    only_settled=
done
# A rollback of it exchanged the two folders, and then the two links.
copy_root "$tmp/versions" "$tmp/old"
as_older
mv --exchange -T "$opt/payload" "$opt/payload.previous"
tidy
is_state 'an older rollback that was cut short' three,two-b,

# The older script runs in an installation with versions. What it exchanges are links then, and it knows nothing of a chosen version. four is
# new, a folder in the place of `payload`.
older_after() { # START CUT
    local now before new into
    copy_root "$tmp/$1" "$tmp/old"
    now=$(readlink "$opt/payload") before=$(readlink "$opt/payload.previous")
    into=$opt/apple/20G1443
    give five
    builder build --payload "$payload" --apple "$into" --out "$opt/images/$(builder id --payload "$payload" --apple "$into")" > /dev/null
    cp -R "$payload" "$tmp/new"
    builder id --payload "$payload" --apple "$into" > "$tmp/new/image-id"
    new=images/$(cat "$tmp/new/image-id")
    mv -T "$tmp/new" "$opt/payload.new-abcdef"
    mv --exchange -T "$opt/payload.new-abcdef" "$opt/payload"
    if [[ $2 == 1 ]]; then return 0; fi
    ln -sfn "$(image_of "$opt/$now")" "$opt/previous"
    ln -sfn "$new" "$opt/current"
    mv --exchange -T "$opt/payload.new-abcdef" "$opt/payload.previous"
    rm "$opt/payload.new-abcdef"
}
older_after start-named 0
tidy
only_settled=1
is_state 'an older install after this one' five,three,
[[ $(versions | wc -w) == 4 ]] || fail "an older install after this one: $(versions)"
older_after start-named 1
tidy
is_state 'an older install after this one that was cut short' three,two,
only_settled=
# The temporary version was in use, and is the one before now. That is what the older script made of it.
older_after start-chosen 0
install_all
is_state 'an older install over a temporary version' five,four,
echo 'older installations ok'

# From before there was a payload.previous too: `previous` is there without one, and every image can be entered.
as_before() {
    local id
    id=$(version)
    rm "$opt/payload" "$opt/payload.previous"
    mv -T "$opt/versions/$id" "$opt/payload"
    aside "$opt/versions"
    chmod 755 "$opt/images/"*
}
plain=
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
