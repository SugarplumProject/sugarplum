# shellcheck shell=bash
# The end of an installation (6 in test-install.sh): restart-needed and uninstall.
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
install_all
((status == 0)) || fail "the installation: status $status"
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
mkdir "$opt/payload.new-abcdef" "$opt/versions/0123456789ab.new-abcdef" "$into.new-abcdef"
touch "$root"/{etc/sugarplum/dsmos-key,usr/local/bin/sugarplum-session,usr/local/share/wayland-sessions/sugarplum.desktop,etc/sddm.conf.d/sugarplum.conf}.new-abcdef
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
make_starts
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
    put file "$opt/versions/0123456789ab.new-abcdef/bin/file"
    put file "$opt/versions/0123456789ab/bin/file"
    ln -s versions/0123456789ab "$opt/payload.before"
    ln -s /nowhere "$opt/chosen"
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
    echo 'if [[ "$*" == */images/*.new-remove ]]; then kill -KILL "$(< '"$tmp/pid"')"; exit 1; fi' > "$tmp/at-$step"
    uninstall
    rm "$tmp/at-$step"
    [[ $status == 137 && -d $opt/images && ! -L $opt/payload ]] || fail "an uninstall that is killed at an image ($step): status $status"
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
echo 'uninstall ok'
