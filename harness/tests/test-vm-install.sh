#!/usr/bin/env bash
# Offline tests (no VM, no Darling, no root) of the harness's way to an installed Sugarplum, with the real install.sh and image.py on
# made-up files (image-inputs.sh) and a fake darling:
#  1. sugarplum-vm-install.sh installs what is staged, and shuts down only the Darlings that runners left in the harness's prefixes. Its
#     `update` and `package` have `sugarplum update` do it, and install.sh first where Apple's files or the key are missing or
#     not the staged ones. A temporary version is in use until sugarplum-vm-back.sh;
#  2. sugarplum-vm-runtime.sh gives a runner what is installed, and a prefix that is ready;
#  3. sugarplum-vm-image-update.sh passes, notices a change in the image that was in use, and always leaves the first image in use.
# Needs Bash 5, zstd and GNU tar.
# shellcheck disable=SC2016 # literal text for other shells
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'chmod -R u+rwx "${tmp:?}"; rm -rf "${tmp:?}"' EXIT
fail() { echo "FAIL: $*" >&2; [[ ! -s $tmp/out ]] || tail -25 "$tmp/out" >&2; exit 1; }
unset "${!SUGARPLUM_@}" "${!XDG_@}" DPREFIX
root=$tmp/root opt=$tmp/root/opt/sugarplum work=$tmp/home/sugarplum-work
stage=$work/stage
export HOME=$tmp/home TMPDIR=$tmp FAKE=$tmp/fake proc=$tmp/root/proc
mkdir -p "$root/proc" "$stage" "$work/secrets" "$tmp/bin" "$tmp/stand-ins" "$FAKE"

# --- what is staged -------------------------------------------------------------------------------------------------
# The scripts name /opt/sugarplum and two other folders, which are below $root here. In an archive of Darling it stays as it is.
for f in "$here"/sugarplum-vm-*; do sed "s|/opt/sugarplum|$opt|g; s|/etc/sugarplum|$root&|g; s|/usr/lib/sugarplum|$root&|g" "$f" > "$stage/${f##*/}"; done
# shellcheck source=harness/tests/image-inputs.sh
source "$here/image-inputs.sh"
make_payload "$stage/payload"
sed -i.bak "s|:-/opt/sugarplum|:-$opt|; s|:-/etc/|:-$root/etc/|" "$stage/payload/runtime/paths.sh"
rm "$stage/payload/runtime/paths.sh.bak"
apple=$tmp/apple
make_apple "$apple"
pin "$stage/payload" "$apple"
# Apple's files where vm-bootstrap.sh and vm-current.sh put them, which is not where install.sh looks.
mkdir -p "$stage/bootstrap" "$stage/media/20G1443/root/System/Applications" "$stage/textedit" "$work/media/dyld"
mv "$apple"/{ui,opencl,core,finder-icons,wallpaper,menu-bar}{,.sig} "$stage/bootstrap/"
mv "$apple/apps/Calculator.app" "$stage/media/20G1443/root/System/Applications/"
mv "$apple/apps/TextEdit.app" "$stage/textedit/"
mv "$apple/daemons" "$work/media/"
cache=$work/media/dyld/dyld_shared_cache_x86_64
truncate -s 2449473536 "$cache"
printf '\x18\x9a\x60\x52\xc4\x84\x3f\xd5\x80\xef\x60\xe6\x74\x77\x35\xc8' | dd of="$cache" bs=1 seek=88 conv=notrunc status=none
echo '#!/bin/sh' > "$stage/vm-askpass.sh"

# --- the programs ---------------------------------------------------------------------------------------------------
# sudo: the installer works in $root. A script $FAKE/after-install is run after one of another payload than the staged one.
cat > "$tmp/bin/sudo" <<SH
#!$BASH
echo "\$*" >> "\$FAKE/sudo"
[[ \$1 == -A ]] || { echo "sudo without -A: \$*" >&2; exit 1; }
shift
case \$* in
    -v | 'rm -f /'*) exit 0 ;;
    env\ *\ apt-get\ * | sugarplum\ *) exec "\$@" ;;
    # Reading an image that is not in use.
    python3* | find* | cmp*) exec "\$@" ;;
    # The installer looks for a process of /opt/sugarplum in \$root/proc.
    readlink*) "\$@" | sed "s|^/opt/sugarplum|$opt|"; exit ;;
    *install.sh\ install*)
        if [[ "\$*" != *"--payload $stage/payload "* && -e \$FAKE/instead ]]; then source "\$FAKE/instead"; fi
        "\$@" --root "$root" || exit
        if [[ "\$*" != *"--payload $stage/payload "* && -e \$FAKE/after-install ]]; then source "\$FAKE/after-install"; fi ;;
    *) exec "\$@" --root "$root" ;;
esac
SH
# apt-get: a package here is a folder with the payload, which is the last argument. And the command of the package, which leaves
# Apple's files and the key as they are.
printf '#!/bin/sh\necho "$DEBIAN_FRONTEND $*" >> "$FAKE/apt"\nfor last; do :; done\nmkdir -p "%s"\nrm -rf "%s/payload"\ncp -R "$last" "%s/payload"\n' \
    "$root/usr/lib/sugarplum"{,,} > "$tmp/bin/apt-get"
cat > "$tmp/bin/sugarplum" <<SH
#!$BASH
echo "\$*" >> "\$FAKE/sugarplum"
case "\$1 \${2:-}" in
    'update --from') source=\$3; shift 3; set -- --development "\$@" ;;
    'update ') source=$root/usr/lib/sugarplum/payload; shift ;;
    *) exit 2 ;;
esac
if [[ ! -s \$source/runtime/install.sh || ! -s $root/etc/sugarplum/dsmos-key ]]; then echo 'Run sugarplum setup' >&2; exit 1; fi
exec bash "\$source/runtime/install.sh" install --payload "\$source" "\$@" --root "$root"
SH
# The Darlings that run are the folders of numbers in $FAKE/running.
printf '#!/bin/sh\n[ "$1" = -x ] && [ "$2" = darlingserver ] && ls "$FAKE/running" 2>/dev/null\n' > "$tmp/bin/pgrep"
printf '#!/bin/sh\nif [ "$1" = -un ]; then echo carol; else exec /usr/bin/id "$@"; fi\n' > "$tmp/bin/id"
# Darling. `shell` runs a script on a copy of what an overlay would show of the image and the prefix.
cat > "$tmp/bin/darling-stand-in" <<SH
#!$BASH
set -eu
echo "\$1 \$DPREFIX" >> "\$FAKE/calls"
if [[ \$1 == shutdown ]]; then
    for pid in "\$FAKE"/running/*; do if [[ -e \$pid && \$(< "\$pid") == "\$DPREFIX" ]]; then rm -r "$proc/\${pid##*/}" "\$pid"; fi; done
    exit 0
fi
[[ \$1 == shell ]]
certificates=\$DPREFIX/System/Library/Security/Certificates.bundle/Contents/Resources
mkdir -p "\$certificates" "\$DPREFIX"/{Library/{Keychains,Preferences},private/{etc,var/{db,log}},System/Library/CoreServices,Users/carol/Documents}
echo x | tee "\$certificates/certsIndex.data" "\$certificates/certsTable.data" "\$DPREFIX/Library/Keychains/System.keychain" > "\$DPREFIX/.init"
ln -sfn private/var "\$DPREFIX/var"
if [[ \${3:-} == /Users/* ]]; then
    all=\$(mktemp -d "$tmp/all.XXXXXX")
    cp -R "$opt/current/libexec/darling/." "\$all"
    chmod -R u+w "\$all"
    cp -R "\$DPREFIX/." "\$all"
    sed "s#'/#'\$all/#g; s#^/#\$all/#" "\$all\$3" > "\$all/script"
    $BASH "\$all/script"
fi
SH
# shellcheck source=harness/tests/stand-ins.sh
source "$here/stand-ins.sh"
stand_in_flock "$tmp/stand-ins"
chmod +x "$tmp/bin/"*
export PATH=$tmp/bin:$PATH:$tmp/stand-ins
run() { status=0; "$@" > "$tmp/out" 2>&1 < /dev/null || status=$?; }
said() { grep -qF -- "$1" "$tmp/out"; }

# --- 1. the installation --------------------------------------------------------------------------------------------
run bash "$stage/sugarplum-vm-install.sh"
((status == 1)) && said "$work/secrets/dsmos-key is missing; run harness/vm/vm-stage-dsmos-key.sh" && [[ ! -e $opt ]] || fail "without a key: status $status"
printf 'Kq7%.0s' {1..21} > "$work/secrets/dsmos-key"
echo Z >> "$work/secrets/dsmos-key"
run bash "$stage/sugarplum-vm-install.sh"
((status == 0)) || fail "the installation: status $status"
first=$(readlink -f "$opt/current")
[[ ${first##*/} == "$(< "$opt/payload/image-id")" && -s $opt/apple/20G1443/apps/TextEdit.app/Contents/MacOS/TextEdit && -s $opt/apple/20G1443/ui.sig ]] || fail 'what is installed'
[[ $(< "$opt/payload/development") == "$stage/payload" ]] || fail 'the installed files do not say where they are from'
run bash "$stage/sugarplum-vm-install.sh"
((status == 0)) && ! said 'installed ' && [[ $(readlink -f "$opt/current") == "$first" && ! -L $work/media/ui/ui ]] || fail "the same again: status $status"

# A Darling that runs: NUMBER, its program and its prefix.
runs() {
    mkdir -p "$proc/$1" "$FAKE/running"
    ln -s "$2" "$proc/$1/exe"
    printf '%s\0' darlingserver "$3" 1000 1000 5 0 > "$proc/$1/cmdline"
    echo "$3" > "$FAKE/running/$1"
}
ends() { rm -r "${proc:?}/$1" "$FAKE/running/$1"; }
: > "$FAKE/calls"
program=/opt/sugarplum/images/${first##*/}/bin/darlingserver
runs 11 "$program" "$work/prefix-finder"
runs 12 /usr/local/bin/darlingserver "$work/prefix-apple-db"
run bash "$stage/sugarplum-vm-install.sh"
((status == 0)) && said "a run left the Darling of $work/prefix-finder (pid 11)" && [[ $(< "$FAKE/calls") == "shutdown $work/prefix-finder" && -e $FAKE/running/12 ]] ||
    fail "a Darling that a runner left, and one of /usr/local: status $status, $(< "$FAKE/calls")"
ends 12
# That of a session, of another folder, and of a path that only looks like the harness's.
number=20 library=$stage/payload/overlays/usr/lib/libsugarplum-system-gaps.dylib
cp "$library" "$tmp/library"
echo 'another build' >> "$library"
for prefix in "$HOME/.local/share/sugarplum/prefix" "$tmp/prefix-finder" "$work/prefix-x/../../.local/share/sugarplum/prefix" "$work/logs/prefix"; do
    : > "$FAKE/calls"
    runs $((++number)) "$program" "$prefix"
    run bash "$stage/sugarplum-vm-install.sh"
    ((status != 0)) && said "Darling is running (pid $number)" && [[ ! -s $FAKE/calls && $(readlink -f "$opt/current") == "$first" && -e $FAKE/running/$number ]] || fail "the Darling of $prefix: status $status, $(< "$FAKE/calls")"
    ends "$number"
done
cp "$tmp/library" "$library"
run bash "$stage/sugarplum-vm-install.sh"
((status == 0)) || fail "the installation after a refused one: status $status"

# As a user gets it: with the command of the package.
as_user() { # ARGUMENT...
    : > "$FAKE/sugarplum"
    : > "$FAKE/sudo"
    run bash "$stage/sugarplum-vm-install.sh" "$@"
    ran=$(xargs < "$FAKE/sugarplum")
}
directly() { grep -q 'install.sh install' "$FAKE/sudo"; }
origin() { cat "$opt/payload/development" 2>/dev/null || echo package; }
runs 13 "$program" "$work/prefix-finder"
as_user update "$stage/payload"
((status == 0)) && [[ $ran == "update --from $stage/payload" && $(origin) == "$stage/payload" && ! -e $FAKE/running/13 ]] && ! directly && ! said 'installed ' || fail "an update to what is installed: status $status, $ran"
# Of the same version, the command only takes the note away. Another version is another payload.
deb=$tmp/package_1.0_amd64.deb
cp -R "$stage/payload" "$deb"
as_user package "$deb"
((status == 0)) && [[ $ran == update && $(origin) == package && $(readlink -f "$opt/current") == "$first" ]] && ! directly || fail "a package of the same version: status $status, $ran"
[[ $(< "$FAKE/apt") == "noninteractive install -y --no-install-recommends --reinstall --allow-downgrades $deb" ]] || fail "apt-get: $(< "$FAKE/apt")"
echo newer >> "$deb/bin/sugarplum-windowserver"
as_user package "$deb"
((status == 0)) && cmp -s "$deb/bin/sugarplum-windowserver" "$opt/payload/bin/sugarplum-windowserver" && [[ $(origin) == package ]] || fail "another package: status $status"
as_user update "$stage/payload"
((status == 0)) && cmp -s "$stage/payload/bin/sugarplum-windowserver" "$opt/payload/bin/sugarplum-windowserver" && [[ $(origin) == "$stage/payload" ]] && ! directly || fail "an update after a package: status $status"
# Neither of the two would bring what is staged of Apple's, or the key.
changed() { # WHAT FILE: after that the other one is staged again
    cp "$2" "$tmp/kept"
    case $1 in
        'the key') sed 's/^Kq7/Kq8/' "$tmp/kept" > "$2" ;;
        *) echo "; $1" >> "$2" ;;
    esac
    if [[ $2 == */bootstrap/ui/* ]]; then sign_trees "$stage/bootstrap"; fi
    as_user update "$stage/payload"
    ((status == 0)) && said 'the staged key are not the installed ones' && directly && [[ $(origin) == "$stage/payload" ]] && cmp -s "$2" "$3" || fail "$1 is another: status $status"
    if grep -qE 'Kq[78]' "$tmp/out" "$FAKE/sudo"; then fail "$1 is another: the key is in the output or in an argument"; fi
    as_user update "$stage/payload"
    ((status == 0)) && ! directly && ! said 'installed ' || fail "$1 is another, and the same again: status $status"
    cp "$tmp/kept" "$2"
    if [[ $2 == */bootstrap/ui/* ]]; then sign_trees "$stage/bootstrap"; fi
    as_user package "$deb"
    ((status == 0)) && directly && [[ $ran == update && $(origin) == package ]] && cmp -s "$2" "$3" || fail "$1 is the one before: status $status"
}
installed_apple=$opt/apple/20G1443
changed 'the key' "$work/secrets/dsmos-key" "$root/etc/sugarplum/dsmos-key"
changed 'a daemon' "$work/media/daemons/system.sb" "$installed_apple/daemons/system.sb"
layout='System/Library/Keyboard Layouts/German.keylayout'
changed 'a tree with a signature' "$stage/bootstrap/ui/$layout" "$installed_apple/ui/$layout"
program=Contents/MacOS/TextEdit
changed 'an app' "$stage/textedit/TextEdit.app/$program" "$installed_apple/apps/TextEdit.app/$program"
# A cache of the wrong size is none that install.sh takes, so this only shows that it is looked at.
truncate -s +1 "$cache"
as_user update "$stage/payload"
directly || fail 'another cache is not noticed'
truncate -s -1 "$cache"
# The command alone would send somebody to a setup.
as_user uninstall
((status == 0)) && [[ ! -e $opt/payload ]] || fail "uninstall: status $status"
as_user update "$stage/payload"
((status == 0)) && said "install.sh installs everything first" && directly && [[ $ran == "update --from $stage/payload" && $(origin) == "$stage/payload" ]] || fail "an update of nothing: status $status, $ran"
mv "$root/etc/sugarplum/dsmos-key" "$tmp/installed-key"
as_user package "$deb"
((status == 0)) && said "install.sh installs everything first" && [[ $ran == update && $(origin) == package && -s $root/etc/sugarplum/dsmos-key ]] || fail "a package without an installed key: status $status, $ran"
for arguments in update 'update payload' package "package $deb more" 'one two' --name '--name a b c' "--temporary update $stage/payload" \
    "--name a package $deb" '--temporary uninstall' '--other'; do
    # shellcheck disable=SC2086 # several
    as_user $arguments
    ((status == 2)) && said Usage && [[ ! -s $FAKE/sudo ]] || fail "the arguments '$arguments': status $status"
done
run bash "$stage/sugarplum-vm-install.sh"
((status == 0)) || fail "the installation after a package: status $status"

# A temporary version, with a name, and back from it.
in_use() { basename "$(readlink -f "$opt/payload")"; }
go_back() { : > "$FAKE/sudo"; : > "$FAKE/calls"; run bash "$stage/sugarplum-vm-back.sh"; }
as_user --name main update "$stage/payload"
main=$(in_use)
((status == 0)) && [[ $(< "$opt/payload/name") == main && $ran == "update --from $stage/payload --name main" && ! -e $opt/chosen ]] || fail "an update with a name: status $status, $ran"
go_back
((status == 0)) && [[ ! -s $FAKE/sudo && $(in_use) == "$main" ]] || fail "back without a temporary version: status $status, $(< "$FAKE/sudo")"
echo 'another build' >> "$library"
run bash "$stage/sugarplum-vm-install.sh" --name feature/x --temporary
other=$(in_use) image=$(readlink -f "$opt/current")
((status == 0)) && [[ $other != "$main" && $image != "$first" && $(< "$opt/payload/name") == feature/x && $(< "$opt/payload/development") == "$stage/payload" && $(readlink "$opt/chosen") == "versions/$main" ]] ||
    fail "a temporary version: status $status"
runs 14 "/opt/sugarplum/images/${image##*/}/bin/darlingserver" "$work/prefix-finder"
go_back
((status == 0)) && said "a run left the Darling of $work/prefix-finder (pid 14)" && [[ $(< "$FAKE/calls") == "shutdown $work/prefix-finder" ]] &&
    [[ $(in_use) == "$main" && $(readlink -f "$opt/current") == "$first" && ! -L $opt/chosen && -d $opt/versions/$other ]] || fail "back: status $status"
# Another's Darling stays, and so does the version.
run bash "$stage/sugarplum-vm-install.sh" --name feature/x --temporary
((status == 0)) && [[ $(in_use) == "$other" ]] || fail "the temporary version again: status $status"
runs 15 "/opt/sugarplum/images/${image##*/}/bin/darlingserver" "$HOME/.local/share/sugarplum/prefix"
go_back
((status != 0)) && said 'Darling is running (pid 15)' && [[ ! -s $FAKE/calls && -e $FAKE/running/15 && $(in_use) == "$other" && -L $opt/chosen ]] || fail "back during a session: status $status"
ends 15
go_back
((status == 0)) && [[ $(in_use) == "$main" && ! -L $opt/chosen ]] || fail "back after a session: status $status"
# An older tree has installed since: its script made a folder of the link, and does not know `back`.
mkdir "$tmp/versions-link"
mv "$opt/payload" "$tmp/versions-link/"
cp -R "$stage/payload" "$opt/payload"
ln -s "versions/$main" "$opt/chosen"
go_back
((status == 0)) && [[ ! -s $FAKE/sudo && -L $opt/chosen ]] || fail "back after an older install.sh: status $status"
mv "$opt/payload" "$tmp/versions-link/folder"
mv "$tmp/versions-link/payload" "$opt/payload"
mv "$opt/chosen" "$tmp/versions-link/"
cp "$tmp/library" "$library"
run bash "$stage/sugarplum-vm-install.sh" --name main
((status == 0)) && [[ $(in_use) == "$main" ]] || fail "the installation after the temporary ones: status $status"

# --- 2. what a runner gets ------------------------------------------------------------------------------------------
runner() { # COMMANDS
    run env SUGARPLUM_RUNTIME_PREFIX=/mine SUGARPLUM_RUNTIME_PAYLOAD=/mine SUGARPLUM_HARNESS_WINDOWSERVER_BIN=/mine bash -c \
        'set -Eeuo pipefail; umask 077; work=$HOME/sugarplum-work; stage=$work/stage; '"$1"
}
runner 'source "$stage/sugarplum-vm-runtime.sh"; harness_prefix one; harness_finder_test "$DPREFIX"; umask
    echo "$SUGARPLUM_HARNESS_WINDOWSERVER_BIN $SUGARPLUM_RUNTIME_PAYLOAD $SUGARPLUM_RUNTIME_STATE $DPREFIX"'
((status == 0)) && said "IMAGE id=${first##*/} darling=$opt/current/bin/darling ($first/bin/darling)" &&
    said "$opt/payload/bin/sugarplum-windowserver $opt/payload $work $work/prefix-one" && said "PREFIX $work/prefix-one is ready" && [[ $(tail -2 "$tmp/out" | head -1) == 0077 ]] ||
    fail "a runner: status $status"
[[ -e $work/prefix-one/Users/carol/FinderTest/Subfolder && -f $work/prefix-one/Users/carol/FinderTest/Alpha.txt && $(stat -c %a "$work/prefix-one/private/tmp") == 1777 &&
    -e $work/prefix-one/private/var/db/sugarplum/daemons.env ]] || fail 'the prefix of a runner is not ready'
runner 'runtime_session=1; source "$stage/sugarplum-vm-runtime.sh"; echo "$SUGARPLUM_RUNTIME_PREFIX $SUGARPLUM_RUNTIME_STATE"'
((status == 0)) && said "$HOME/.local/share/sugarplum/prefix $HOME/.local/state/sugarplum" || fail "a script on the user's session"

# --- 3. an update ---------------------------------------------------------------------------------------------------
# The check of all binaries is in test-vm-current.sh, and its manifest is not made here.
update() {
    run bash "$stage/sugarplum-vm-image-update.sh"
    [[ $(readlink -f "$opt/current") == "$first" && $(< "$opt/payload/image-id") == "${first##*/}" ]] || fail "another image than the first is in use: status $status"
    [[ ! -e $work/prefix-image-update && ! -e $work/prefix-image-update.set-aside && -z $(find "$work/logs" -name payload) ]] || fail 'the scratch prefix or payload is left'
    [[ $(in_use) == "$main" && $(< "$opt/payload/name") == main && ! -L $opt/chosen ]] || fail "another version than the first is in use: $(in_use)"
    if grep -lqx image-update "$opt"/versions/*/name; then fail 'the version image-update is left'; fi
}
update
((status == 0)) && said 'IMAGE_UPDATE PASS' && ! said 'FAIL ' && [[ $(grep -c '^PASS ' "$tmp/out") == 11 ]] || fail "an update: status $status"
said 'different in the new one: libexec/darling/usr/lib/libsugarplum-system-gaps.dylib' || fail 'which file is another one'
# The installation of the other payload fails, or the run is stopped in it.
echo 'exit 7' > "$FAKE/instead"
update
((status != 0)) && said 'IMAGE_UPDATE FAIL' || fail "a failed update: status $status"
echo 'kill -TERM $(ps -A -o pid=,args= | awk "/bash .*sugarplum-vm-image-update[.]sh/ && !/awk/ { print \$1 }")' > "$FAKE/after-install"
rm "$FAKE/instead"
update
((status != 0)) && said 'installing what was there before' && said 'IMAGE_UPDATE FAIL' || fail "a run that is stopped: status $status"
echo "touch -h -d 2020-01-01 '$first/libexec/darling/usr/lib/dyld'" > "$FAKE/after-install"
update
((status != 0)) && said 'FAIL every file of it has the same content, mode, time and inode' && said 'IMAGE_UPDATE FAIL' || fail "a changed file in the image that was in use: status $status"
echo 'vm-install: ok'
