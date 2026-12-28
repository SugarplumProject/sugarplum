#!/usr/bin/env bash
# Offline checks of sugarplum-vm-image.sh, with a stub sudo and a fake Darling: what goes into an image and what does not, that an
# image is never overwritten, and how an image with a Darling of its own is selected. Runs on macOS and Linux with rsync and GNU tools.
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
export HOME=$tmp/home
stage=$HOME/sugarplum-work/stage prefix=$HOME/sugarplum-work/prefix-apple-lsd-finder
mkdir -p "$tmp/bin" "$stage" "$tmp/opt"
# The script with its fixed paths inside $tmp. `chown` needs root.
sed -e "s|=/opt/sugarplum|=$tmp/opt|; s|=/usr/local/libexec/darling|=$tmp/darling|; s| --chown=root:root||" "$here/sugarplum-vm-image.sh" > "$stage/sugarplum-vm-image.sh"
image() { bash "$stage/sugarplum-vm-image.sh" "$@"; }
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/bin/sh\n[ "$1" = -A ] && shift\nexec "$@"\n' > "$tmp/bin/sudo"
printf '#!/bin/sh\nexit 0\n' | tee "$tmp/bin/setcap" > "$tmp/bin/darling"
printf '#!/bin/sh\n[ -e "%s/running" ]\n' "$tmp" > "$tmp/bin/pgrep"
chmod +x "$tmp/bin/"*
export PATH=$tmp/bin:$PATH
file() { mkdir -p "${1%/*}"; echo "${2:-x}" > "$1"; }
make_darling() { # DIR
    file "$1/usr/lib/dyld" stock
    file "$1/usr/sbin/fseventsd"
    file "$1/private/etc/hosts" stock
    mkdir -p "$1/usr/share" "$1/System/Volumes"
    ln -s ../.. "$1/System/Volumes/Data"
}
make_darling "$tmp/darling"
file "$stage/libaqua-app-metadata-test.dylib"
if image build a 2> /dev/null; then fail 'built an image without a prefix'; fi
file "$prefix/.sugarplum-prefix"
file "$prefix/usr/local/libexec/apple-launchservicesd.sh"
file "$prefix/usr/lib/dyld" ours
mkdir -p "$prefix/System/Volumes/Data"
ln -s ../../../usr "$prefix/System/Volumes/Data/usr"
state=(private/etc/hosts private/var/log/system.log Users/me/file Library/Preferences/x.plist Library/Keychains/k
    System/Library/CoreServices/SystemVersion.plist System/Library/LaunchDaemons/org.sugarplum.mach-relay.plist
    usr/local/libexec/sugarplum-mach-relay System/Library/Security/Certificates.bundle/Contents/Resources/certsIndex.data)
for f in "${state[@]}"; do file "$prefix/$f" state; done

image build a > "$tmp/out"
system=$tmp/opt/images/a/libexec/darling
grep -q "^IMAGE $tmp/opt/images/a files=" "$tmp/out" || fail 'no IMAGE line'
[[ $(< "$system/usr/lib/dyld") == ours && $(< "$tmp/darling/usr/lib/dyld") == stock ]] || fail 'our dyld is not in the image, or is in the installed Darling'
[[ -d $system/System/Volumes/Data && ! -L $system/System/Volumes/Data && -L $system/System/Volumes/Data/usr ]] || fail 'Data is not the directory of the prefix'
[[ $(< "$system/usr/share/sugarplum-image") == a ]] || fail 'the image does not say its name'
for f in "${state[@]}"; do
    if grep -qs state "$system/$f"; then fail "$f of the prefix is in the image"; fi
done
[[ $(< "$system/private/etc/hosts") == stock ]] || fail "Darling's hosts file is not in the image"
if image build a 2> /dev/null; then fail 'overwrote an image'; fi
if image build ../x 2> /dev/null; then fail 'took a path for a name'; fi
[[ -z $(find "$tmp/opt/images" -name '*.new.*') ]] || fail 'left an unfinished image'

# Images with a Darling compiled for the link.
packed=$tmp/packed/${tmp#/}/opt/current
make_darling "$packed/libexec/darling"
file "$packed/bin/darling"
depth=$(tr -cd / <<< "$tmp/opt/current" | wc -c)
sed -i.old "s|--strip-components=3|--strip-components=$((depth))|" "$stage/sugarplum-vm-image.sh"
tar --zstd -C "$tmp/packed" -cf "$tmp/darling.tar.zst" "${tmp#/}/opt/current"
image build b "$tmp/darling.tar.zst" > /dev/null
image build c "$tmp/darling.tar.zst" > /dev/null
# shellcheck disable=SC2016 # expanded by the command
image run b 'echo "$SUGARPLUM_HARNESS_IMAGE ${PATH%%:*}"' > "$tmp/out"
[[ $(< "$tmp/out") == "b $tmp/opt/current/bin" && $(readlink "$tmp/opt/current") == "$tmp/opt/images/b" ]] || fail 'b was not selected'
touch "$tmp/running"
if image run c true 2> /dev/null; then fail 'switched images under a running Darling'; fi
image run b true || fail 'the selected image does not run while Darling does'
rm "$tmp/running"
if image run c 'exit 7'; then fail 'lost the exit status'; else [[ $? == 7 ]] || fail 'changed the exit status'; fi
[[ $(readlink "$tmp/opt/current") == "$tmp/opt/images/c" ]] || fail 'c was not selected'
if image remove c 2> /dev/null; then fail 'removed the selected image'; fi
image remove b && [[ ! -e $tmp/opt/images/b ]] || fail 'b is still there'
echo 'system image tests passed'
