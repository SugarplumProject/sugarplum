# shellcheck shell=bash
# The shared cache (14 in test-install.sh), which is adjusted once for all programs (runtime/cache.py).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
is_adjusted() { local status=0; python3 -I "$payload/runtime/cache.py" is-adjusted "$1" || status=$?; echo "$status"; }
contents() { head -c 24576 "$1" | sha256sum; } # all that is in it
given=$(contents "$apple/$cache")
install_all
[[ $status == 0 && $(is_adjusted "$into/$cache") == 0 && $(is_adjusted "$apple/$cache") == 3 && $(contents "$apple/$cache") == "$given" ]] || fail "a first install: status $status"
right=$(contents "$into/$cache")

# As an installation from before has it.
older_cache() {
    aside "$into/$cache"
    cp --sparse=always "$apple/$cache" "$into/$cache"
    chmod 644 "$into/$cache"
    old=$(inode "$into/$cache") before=$(listing)
}
adjusted() { # WHAT
    [[ $status == 0 && $(contents "$into/$cache") == "$right" && $(stat -c '%s %a %h' "$into/$cache") == '2449473536 644 1' && $(inode "$into/$cache") != "$old" && $(ls "$into/dyld") == "${cache##*/}" ]] ||
        fail "$1: status $status, $(ls -l "$into/dyld")"
}
older_cache
folder=$(inode "$into")
install_all
adjusted 'an older cache'
grep -q "^adjusted /opt/sugarplum/apple/20G1443/$cache" "$tmp/out" && [[ $(inode "$into") == "$folder" ]] || fail 'more than the cache was replaced'
before=$(listing)
install_all
[[ $status == 0 && $(listing) == "$before" ]] || fail "an adjusted cache is not left alone: status $status"
# Without the given files, as an update has it. And with other files of Apple's, which takes the cache to a new folder.
older_cache
installer install --payload "$payload" --root "$root"
adjusted "an update without Apple's files"
older_cache
put newer "$apple/core/Versions/A/file"
sign_trees "$apple"
install_all
adjusted "other files of Apple's"

# No space for a copy is no reason to refuse the update.
older_cache
printf '#!%s\necho; echo "disk 9 9 1000000 0%%%% /"\n' "$BASH" > "$tmp/plain/df"
chmod +x "$tmp/plain/df"
install_all
[[ $status == 0 && $(listing) == "$before" ]] && grep -q "^not adjusted .* no space" "$tmp/out" || fail "no space for a copy: status $status"
rm "$tmp/plain/df"

# A run that is killed: before it writes, with half of it written, before the new file gets its name, and right after that.
killed() { # WHAT PROGRAM ARGUMENTS [BEFORE]: as it runs PROGRAM with arguments like these, after BEFORE
    older_cache
    printf 'if [[ "$*" == %s ]]; then %s; kill -KILL "$(< %q)"; exit 1; fi\n' "$3" "${4:-:}" "$tmp/pid" > "$tmp/at-$2"
    install_all
    rm "$tmp/at-$2"
    ((status == 137)) || fail "killed $1: status $status"
}
completes() { # WHAT
    install_all
    adjusted "after a run that was killed $1"
}
for step in 'before it writes|python3|*cache.py\ adjust*' 'within the work|python3|*cache.py\ adjust*|truncate -s 9000 "${@: -1}"' \
    'before the new name|mv|*dyld_shared_cache*'; do
    IFS='|' read -r what program arguments first <<< "$step"
    killed "$what" "$program" "$arguments" "$first"
    [[ $(contents "$into/$cache") == "$given" && $(inode "$into/$cache") == "$old" ]] || fail "killed $what: the old cache did not stay"
    completes "$what"
done
killed 'after the new name' mv '*dyld_shared_cache*' "$(type -P mv) \"\$@\""
status=0
adjusted 'killed after the new name'
completes 'after the new name'

# One that has the size and the UUID, and nothing that can be adjusted.
older_cache
printf '\x03' | dd of="$into/$cache" bs=1 seek=4096 conv=notrunc status=none
before=$(listing)
install_all
refused 'a damaged cache' 'is damaged'
