#!/usr/bin/env bash
# `just vm-test image-update`: that an update changes no file of the system image that was in use, and none of a user's (#216). It
#   1. writes down hash, mode, time and inode of every file of the active image;
#   2. makes the prefix prefix-image-update, with files as a user has them, and an old copy of one of our libraries that hides the image's;
#   3. installs a payload in which one library is different, as the temporary version `image-update`. That makes another image and
#      switches to it;
#   4. compares the first image with what was written down, and has image.py look at it too;
#   5. gets the prefix ready for the new image, which has to move the old library out of the way, and compares the user's files, also as
#      a program in Darling sees them;
#   6. installs what was there before, and removes the version `image-update` with its image.
# It works on the real /opt/sugarplum, since Darling finds its files only through /opt/sugarplum/current, and another root would need
# its own copies of the cache and of the image. So also a run that fails or is stopped does step 6 (a run that is killed cannot, but the
# VM goes back when it is free again, and the other version stays until the next of these runs), and nobody can log in meanwhile.
# No app is started. Prints a PASS or FAIL line for each check and `IMAGE_UPDATE PASS|FAIL`.
# The lists are in ~/sugarplum-work/logs/image-update-<stamp>.XXXXXX/.
set -Eeuo pipefail
umask 022
work=$HOME/sugarplum-work
stage=$work/stage
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
# shellcheck source=harness/tests/sugarplum-vm-binaries.sh
source "$stage/sugarplum-vm-binaries.sh"
export SUDO_ASKPASS=$stage/vm-askpass.sh
library=usr/lib/libsugarplum-system-gaps.dylib
mkdir -p "$work/logs"
logs=$(mktemp -d "$work/logs/image-update-$(date +%Y%m%d-%H%M%S).XXXXXX")
echo "LOGS=$logs"
exec > >(tee "$logs/harness.log") 2>&1
failed=0
check() { # WHAT COMMAND...
    local what=$1
    shift
    if "$@"; then echo "PASS $what"; else echo "FAIL $what"; failed=1; fi
}
active() { readlink -f "$SUGARPLUM_RUNTIME_CURRENT"; }

# A line for each file and link in FOLDER, with all of it that an update could change.
listing() { # FOLDER [NAME...]
    ${listing_as:-} python3 -I - "$@" <<'PY'
import hashlib, os, stat, sys

top, *names = sys.argv[1:]


def look(path):
    status = os.lstat(path)
    if stat.S_ISDIR(status.st_mode):
        for name in sorted(os.listdir(path)):
            look(os.path.join(path, name))
        return
    if stat.S_ISLNK(status.st_mode):
        content = "-> " + os.readlink(path)
    else:
        with open(path, "rb") as stream:
            content = hashlib.file_digest(stream, "sha256").hexdigest()
    print(repr(os.path.relpath(path, top)), oct(status.st_mode), status.st_uid, status.st_size, status.st_mtime_ns, status.st_ino, content)


for name in names or [""]:
    look(os.path.join(top, name))
PY
}
# Only root can enter an image that is not in use.
image_listing() { local listing_as='sudo -A'; listing "$1"; } # IMAGE
same() { # LIST LIST
    cmp -s "$1" "$2" || { diff "$1" "$2" | head -20; return 1; }
}

first=$(active)
# The name that `just vm-test` has installed it with.
named=()
if [[ -s $payload/name ]]; then named=(--name "$(< "$payload/name")"); fi
second=
scratch=$logs/payload
remove_prefix() {
    local prefix=$work/prefix-image-update
    prefix_shutdown "$prefix" > /dev/null 2>&1 || true
    if [[ -d $prefix ]]; then prefix_remove_copy "$prefix"; fi
    rm -rf -- "${prefix:?}.set-aside"
}
restore() {
    bash "$stage/sugarplum-vm-install.sh" "${named[@]}" --temporary && [[ $(active) == "$first" ]]
}
cleanup() {
    local rc=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [[ $(active) != "$first" ]] || ((rc)); then
        echo 'installing what was there before'
        restore || { echo "FAIL the VM is left with $(active), and not with $first. Run just deploy"; rc=1; }
    fi
    remove_prefix || true
    # 10: there is none, as when its installation failed.
    sudo -A bash "$payload/runtime/install.sh" remove image-update || (($? == 10)) || { echo 'FAIL the version image-update is still installed'; rc=1; }
    rm -rf -- "$scratch"
    ((!failed)) || rc=1
    harness_image
    if ((rc)); then echo "IMAGE_UPDATE FAIL logs=$logs"; else echo "IMAGE_UPDATE PASS logs=$logs"; fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
sudo -A -v

echo "== 1. the files of the image $first"
image_listing "$first" > "$logs/image-before.txt"
echo "$(wc -l < "$logs/image-before.txt") files and links"

echo '== 2. the prefix of a user'
remove_prefix
harness_prefix image-update
aqua_check_binaries '' "$DPREFIX"
# Not in Documents and the like, which Darling can make links to the folders of the Linux home.
theirs=(Users/Shared Applications/MyApp.app Library/Preferences/org.example.plist "Users/$(id -un)/My papers")
mkdir -p "$DPREFIX/Users/Shared" "$DPREFIX/Applications/MyApp.app/Contents/MacOS" "$DPREFIX/Library/Preferences" "$DPREFIX/Users/$(id -un)/My papers"
echo 'a report' > "$DPREFIX/Users/Shared/report.txt"
printf '#!/bin/sh\necho mine\n' > "$DPREFIX/Applications/MyApp.app/Contents/MacOS/MyApp"
chmod 755 "$DPREFIX/Applications/MyApp.app/Contents/MacOS/MyApp"
echo 'a setting' > "$DPREFIX/Library/Preferences/org.example.plist"
echo 'a letter' > "$DPREFIX/Users/$(id -un)/My papers/letter.txt"
listing "$DPREFIX" "${theirs[@]}" > "$logs/user-before.txt"
mkdir -p "$DPREFIX/${library%/*}"
echo 'an old copy' > "$DPREFIX/$library"

echo '== 3. an update in which one library is different'
cp -a "$stage/payload" "$scratch"
printf 'another build' >> "$scratch/overlays/$library"
began=$SECONDS
bash "$stage/sugarplum-vm-install.sh" --name image-update --temporary "$scratch"
second=$(active)
echo "installed $second after $((SECONDS - began)) s"
check 'the update makes another image and switches to it' test "$second" != "$first"
check 'the image before is still there' test -d "$first"

echo '== 4. the image that was in use'
image_listing "$first" > "$logs/image-after.txt"
check 'every file of it has the same content, mode, time and inode' same "$logs/image-before.txt" "$logs/image-after.txt"
check 'image.py finds nothing in it changed' sudo -A python3 -I "$payload/runtime/image.py" verify "$first"
# What is the same is one file with a name in both.
files_of() { sudo -A find "$1" -type f -printf '%P\t%i\n' | LC_ALL=C sort; }
different=$(LC_ALL=C comm -3 <(files_of "$first") <(files_of "$second") | sed 's/^\t//' | cut -f 1 | sort -u | grep -vxE 'image(-inputs)?\.json') || true
echo "different in the new one: ${different:-nothing}"
check 'the new image has only the library anew' test "$different" = "libexec/darling/$library"

echo "== 5. the user's files"
harness_prefix image-update
listing "$DPREFIX" "${theirs[@]}" > "$logs/user-after.txt"
check "every one of them has the same content, mode, time and inode" same "$logs/user-before.txt" "$logs/user-after.txt"
check 'the old library does not hide the new one' test ! -e "$DPREFIX/$library"
check 'it was not deleted' test "$(cat "$DPREFIX.set-aside/${second##*/}/$library")" = 'an old copy'
# In a file, since darling joins its arguments without quoting them.
cat > "$DPREFIX/Users/Shared/look.sh" <<SH
cat '/Users/Shared/report.txt' '/Users/$(id -un)/My papers/letter.txt'
/Applications/MyApp.app/Contents/MacOS/MyApp
tail -c 13 '/$library'
SH
seen=$(timeout -k 3 60 darling shell /bin/bash /Users/Shared/look.sh < /dev/null) || true
check 'a program in Darling sees them, and the new library' test "$seen" = $'a report\na letter\nmine\nanother build'
prefix_shutdown "$DPREFIX" > /dev/null 2>&1 || true

echo '== 6. what was there before'
check 'the first image is in use again' restore
image_listing "$first" > "$logs/image-end.txt"
check 'and has not changed' same "$logs/image-before.txt" "$logs/image-end.txt"
