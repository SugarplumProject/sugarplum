#!/usr/bin/env bash
# Offline tests (no VM, no root) of runtime/image.py and image.manifest, with made-up files (image-inputs.sh):
#  1. what is in an image: Darling, Apple's files and ours, which of them wins, the modes, the jobs, the links;
#  2. the same files give the same ID, and any other file, mode or line another one;
#  3. an image that is made from another one shares its files, and changes nothing in it. A file that comes back is found again, and
#     one that was damaged is made again;
#  4. verify names what is not as image.json says;
#  5. the Intel part of a universal file is what lipo takes (that only on macOS);
#  6. what is refused: in the archive, in the files of Apple's and in the manifest;
#  7. the wrappers of the daemons, which have to run in Bash 3.2, give each what it needs;
#  8. as root, on Linux, the owner, the setuid bit and the capability. For that run it in a container with python3 and zstd:
#       docker run --rm -v "$PWD:/repo:ro" IMAGE bash /repo/harness/tests/test-image-builder.sh
# Needs Bash 5, zstd and GNU tar.
# shellcheck disable=SC2016
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'chmod -R u+rwx "${tmp:?}"; rm -rf "${tmp:?}"' EXIT
tmp=$(cd "$tmp" && pwd -P)
fail() { echo "FAIL: $*" >&2; [[ ! -s $tmp/out ]] || tail -20 "$tmp/out" >&2; exit 1; }
payload=$tmp/payload apple=$tmp/apple
manifest=$payload/runtime/image.manifest
# shellcheck source=harness/tests/image-inputs.sh
source "$here/image-inputs.sh"
export TMPDIR=$tmp
make_payload "$payload"
KEEP_THIN=1 make_apple "$apple"
mkdir "$tmp/thin"
mv "$apple"/daemons/*.thin "$tmp/thin/"
pin "$payload" "$apple"

builder() { python3 -I "$payload/runtime/image.py" "$@"; }
id() { builder id --payload "$payload" --apple "$apple"; }
build() { status=0; builder build --payload "$payload" --apple "$apple" --out "$@" > "$tmp/out" 2>&1 || status=$?; } # NEW [--previous IMAGE]
record() { python3 -I -c 'import json, sys; print(eval(sys.argv[2], {"image": json.load(open(sys.argv[1] + "/image.json"))}))' "$1" "$2"; } # IMAGE EXPRESSION

# --- 1. what is in an image -----------------------------------------------------------------------------------------
umask 077 # does not matter
build "$tmp/a"
((status == 0)) || fail "the first image: status $status"
a=$tmp/a/libexec/darling
core=$a/System/Library/CoreServices jobs=$a/System/Library/LaunchDaemons libexec=$a/usr/local/libexec
is() { [[ $(cat "$a/$1") == "$2" && $(stat -c %a "$a/$1") == "$3" ]] || fail "$1: $(stat -c %a "$a/$1") $(head -c 100 "$a/$1")"; } # PATH CONTENT MODE
is usr/lib/dyld 'our dyld-cache-probe' 755
is usr/lib/system/libdyld.dylib 'our libdyld-cache-probe.dylib' 755
is usr/sbin/iokitd "Darling's usr/sbin/iokitd" 755
is usr/lib/libsugarplum-system-gaps.dylib 'our libsugarplum-system-gaps' 755
is usr/lib/libgone.dylib 'Not a library on purpose, for the test' 644
is usr/lib/system/libsystem_eligibility.dylib 'for Finder' 755
is System/Library/CoreServices/SystemVersion.plist version 644
is System/Library/PrivateFrameworks/RunningBoard.framework/Versions/A/RunningBoard 'our RunningBoard' 755
is System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight "Darling's System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight" 644
is 'System/Library/Keyboard Layouts/German.keylayout' 'a layout' 644
is System/Library/CoreServices/Finder.app/Contents/MacOS/Finder Finder 644
is System/Applications/Calculator.app/Contents/MacOS/Calculator Calculator 755
is usr/share/sugarplum/images/calculator-boundary-selection.txt "$(cat "$payload/images/calculator-boundary-selection.txt")" 644
is usr/local/libexec/sugarplum-mach-relay 'our sugarplum-mach-relay' 755
is usr/local/libexec/sugarplum-render-server 'our sugarplum-render-server' 755
for f in CoreServices/{launchservicesd,iconservicesd,iconservicesagent}; do cmp "$a/System/Library/$f" "$tmp/thin/${f##*/}.thin" || fail "$f is not the Intel part"; done
cmp "$a/usr/libexec/lsd" "$tmp/thin/lsd.thin" && cmp "$a/usr/sbin/filecoordinationd" "$tmp/thin/filecoordinationd.thin" || fail 'lsd or filecoordinationd'
opengl=/System/Library/Frameworks/OpenGL.framework/Versions/A/Libraries
for f in CVMServer CVMCompiler; do cmp "$a$opengl/$f" "$tmp/thin/$f.thin" && [[ $(stat -c %a "$a$opengl/$f") == 755 ]] || fail "$f"; done
for each in a/lib/libdarling.so a/image.json; do [[ $(stat -c %a "$tmp/$each") == 644 ]] || fail "the mode of $each"; done
[[ $(stat -c %a "$tmp/a/bin/darling" "$a/usr/bin/write" "$a/private/tmp" "$a/private/var/tmp" | xargs) == "$( ((EUID)) && echo 755 || echo 4755) 755 755 755" ]] ||
    fail "the special modes: $(stat -c '%a %n' "$tmp/a/bin/darling" "$a/usr/bin/write" "$a/private/tmp" "$a/private/var/tmp")"
[[ $(stat -c %a "$tmp/a") == 700 ]] || fail 'others can enter an image that is not in its place yet'
odd=$(find "$tmp/a" -mindepth 1 ! -type l ! -perm 755 ! -perm 644 ! -path "$tmp/a/bin/darling")
[[ -z $odd ]] || fail "modes: $odd"
odd=$(find "$tmp/a" -mindepth 1 -type d ! -perm 755)
[[ -z $odd ]] || fail "a folder that somebody else than root could write in: $odd"
[[ ! -e $tmp/a/.staging ]] || fail 'the staging folder is left'
# The links of the frameworks. AppKit has one of Darling's.
frameworks=$a/System/Library/PrivateFrameworks
[[ $(readlink "$a/System/Library/Frameworks/AppKit.framework"/{Versions/Current,Resources} "$frameworks/GenerationalStorage.framework"/{Versions/Current,Resources} | xargs) == \
    'C Versions/Current/Resources A Versions/Current/Resources' && ! -e $frameworks/RunningBoard.framework/Resources ]] || fail 'the links of the frameworks'
[[ -d $a/System/Volumes/Data && ! -L $a/System/Volumes/Data && $(readlink "$a/System/Volumes/Data/usr") == ../../../usr && -s $a/System/Volumes/Data/usr/lib/dyld ]] || fail 'the links to the root'
# The jobs.
job() { python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get(sys.argv[2], "none"))' "$1" "$2"; } # FILE KEY
expect_job() { # FILE PROGRAM-ARGUMENTS LOG
    [[ $(job "$1" ProgramArguments) == "$2" && $(job "$1" Program) == none && $(job "$1" UserName) == none && $(job "$1" StandardOutPath) == "$3" && $(job "$1" StandardErrorPath) == "$3" &&
        $(stat -c %a "$1") == 644 ]] || fail "the job ${1##*/}: $(job "$1" ProgramArguments) $(job "$1" UserName)"
}
wrapper() { echo "['/bin/bash', '/usr/local/libexec/$1.sh'${2:+, '$2'}]"; }
expect_job "$jobs/com.apple.coreservices.launchservicesd.plist" "$(wrapper apple-launchservicesd)" /var/log/apple-launchservicesd.stderr
[[ $(job "$jobs/com.apple.coreservices.launchservicesd.plist" MachServices) == "{'ls': True}" ]] || fail "launchservicesd's services"
expect_job "$jobs/com.apple.FileCoordination.plist" "$(wrapper apple-filecoordination)" /var/log/apple-filecoordination.stderr
[[ $(job "$jobs/com.apple.FileCoordination.plist" MachServices) == "{'com.apple.FileCoordination': True}" && $(job "$jobs/com.apple.FileCoordination.plist" EnablePressuredExit) == True ]] ||
    fail "filecoordinationd's services"
expect_job "$jobs/com.apple.coreservices.appleevents.plist" "$(wrapper apple-appleeventsd)" /var/log/apple-appleeventsd.stderr
expect_job "$jobs/com.apple.lsd.plist" "$(wrapper apple-db)" /var/log/apple-db.stderr
expect_job "$jobs/com.apple.iconservices.iconservicesd.plist" "$(wrapper iconservicesd /System/Library/CoreServices/iconservicesd)" /var/log/iconservicesd.stderr
user_jobs=$a/usr/share/sugarplum/user-jobs
expect_job "$user_jobs/com.apple.iconservices.iconservicesagent.plist" "$(wrapper iconservicesagent /System/Library/CoreServices/iconservicesagent)" /var/log/iconservicesagent.stderr
expect_job "$user_jobs/com.apple.runningboard.plist" "['/usr/local/libexec/sugarplum-runningboardd']" /var/log/apple-runningboardd.stderr
ats=/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/ATS.framework/Versions/A/Support
expect_job "$user_jobs/com.apple.fontd.useragent.plist" "$(wrapper apple-fonts "$ats/fontd")" /var/log/apple-fontd.stderr
expect_job "$user_jobs/com.apple.FontWorker.plist" "$(wrapper apple-fonts "$ats/fontworker")" /var/log/apple-fontworker.stderr
expect_job "$jobs/com.apple.cvmsServ.plist" "$(wrapper apple-cvms "$opengl/CVMServer")" /var/log/apple-cvmserver.stderr
compiler() { # LABEL ARGUMENT LOG: a job without the key that has launchd wait for a session
    expect_job "$user_jobs/$1.plist" "$(wrapper apple-cvms "$opengl/CVMCompiler', '$2")" "/var/log/$3.stderr"
    [[ $(job "$user_jobs/$1.plist" LimitLoadToSessionType) == none ]] || fail "the session of $1"
}
compiler com.apple.cvmsCompAgent_x86_64 2 apple-cvmcompiler
compiler com.apple.cvmsCompAgent_x86_64_1 3 apple-cvmcompiler-1
[[ $(ls "$user_jobs" | wc -l) -eq 6 && ! -e $jobs/com.apple.iconservices.iconservicesagent.plist ]] || fail "the user's jobs"
# What it says about itself.
[[ $(head -c 40 "$tmp/a/image.json") == "{\"format\": 1, \"id\": \"$(id)\""* ]] || fail 'the start of image.json, which other scripts read'
[[ $(record "$tmp/a" 'image["paths"]["libexec/darling/usr/lib/dyld"]["from"], image["paths"]["libexec/darling/usr/sbin/iokitd"]["from"]') == "('payload:darling/dyld-cache-probe', 'payload:darling/darling.tar.zst')" ]] ||
    fail 'where a file came from'
if ((EUID)); then
    [[ $(record "$tmp/a" 'image["root"], image["left out"]') == "(False, ['owner', 'setuid', 'capabilities'])" ]] || fail 'it does not say what it left out without root'
fi
echo 'content ok'

# --- 2. the ID ------------------------------------------------------------------------------------------------------
first=$(id)
[[ $first =~ ^[0-9a-f]{16}$ ]] || fail "the ID: $first"
cp -R "$payload" "$tmp/payload2"
[[ $(python3 -I "$tmp/payload2/runtime/image.py" id --payload "$tmp/payload2" --apple "$apple") == "$first" ]] || fail 'the same files in another place have another ID'
rm -r "$tmp/payload2"
other_id() { # WHAT FILE COMMAND...: COMMAND changes FILE, which is then put back
    local what=$1 file=$2 changed
    cp -p "$file" "$tmp/kept"
    "${@:3}"
    changed=$(id)
    [[ $changed =~ ^[0-9a-f]{16}$ && $changed != "$first" ]] || fail "the ID stays the same with $what: $changed"
    cp -p "$tmp/kept" "$file"
}
append() { echo '# x' >> "$1"; }
other_id 'another library' "$payload/overlays/usr/lib/libdarling_crash_trace.dylib" append "$payload/overlays/usr/lib/libdarling_crash_trace.dylib"
other_id 'another mode' "$payload/overlays/usr/lib/libgone.dylib" chmod 755 "$payload/overlays/usr/lib/libgone.dylib"
other_id 'another line' "$manifest" append "$manifest"
other_id 'another builder' "$payload/runtime/image.py" append "$payload/runtime/image.py"
other_id 'another tree' "$apple/core.sig" put "$(printf '%064d' 7)" "$apple/core.sig"
other_id 'another daemon' "$apple/daemons/lsd" append "$apple/daemons/lsd"
other_id 'another app' "$apple/apps/TextEdit.app/Contents/MacOS/TextEdit" append "$apple/apps/TextEdit.app/Contents/MacOS/TextEdit"
other_id 'another Darling' "$payload/darling/darling.tar.zst" append "$payload/darling/darling.tar.zst"
put more "$payload/overlays/usr/lib/more.dylib"
[[ $(id) != "$first" ]] || fail 'the ID stays the same with one more library'
rm "$payload/overlays/usr/lib/more.dylib"
put 'not in the manifest' "$payload/other"
[[ $(id) == "$first" ]] || fail 'the ID is another one with a file that is not in the manifest'
echo 'ID ok'

# --- 3. from another image ------------------------------------------------------------------------------------------
# Everything about the files that a careless link would change. Not the change time, or the number of links, which a link does change.
listing() { (cd "$1" && find . -type f -exec stat -c '%n %a %s %Y %i %u' {} + -exec sha256sum {} + && find . ! -type f -exec stat -c '%N %a %Y %u' {} +) | LC_ALL=C sort; }
before=$(listing "$tmp/a")
new_files() { (cd "$1" && find . -type f -links 1 | LC_ALL=C sort | xargs); }
library=libexec/darling/usr/lib/libdarling_crash_trace.dylib
echo newer > "$payload/overlays/usr/lib/libdarling_crash_trace.dylib"
sleep 1 # so that a file that was written would have another time
# It must take neither the archive nor a tree again. Without zstd it could not.
mkdir "$tmp/no-zstd"
printf '#!/bin/sh\nexit 1\n' > "$tmp/no-zstd/zstd"
chmod +x "$tmp/no-zstd/zstd"
mv "$apple/ui" "$tmp/ui"
PATH=$tmp/no-zstd:$PATH build "$tmp/b" --previous "$tmp/a"
mv "$tmp/ui" "$apple/ui"
((status == 0)) || fail "an image from another one: status $status"
[[ $(cat "$tmp/b/$library") == newer && $(new_files "$tmp/b") == "./image-inputs.json ./image.json ./$library" ]] || fail "what is new: $(new_files "$tmp/b")"
[[ $(listing "$tmp/a") == "$before" ]] || fail "the image before was changed: $(diff <(echo "$before") <(listing "$tmp/a"))"
builder verify "$tmp/a" && builder verify "$tmp/b" || fail 'one of the two is not what it says'
# The same as one that is made from nothing.
build "$tmp/b2"
names() { (cd "$1" && find . -type f ! -name 'image*.json' -exec stat -c '%n %a' {} + -exec sha256sum {} + && find . ! -type f ! -path . -exec stat -c '%N %a' {} +) | LC_ALL=C sort; }
[[ $status == 0 && $(names "$tmp/b") == "$(names "$tmp/b2")" ]] || fail "not the same as one that is made afresh: $(diff <(names "$tmp/b") <(names "$tmp/b2") | head)"
# Another mode for a file: not on the one of the image before.
chmod 755 "$payload/overlays/usr/lib/libgone.dylib"
build "$tmp/c" --previous "$tmp/a"
[[ $status == 0 && $(stat -c %a "$tmp/c/libexec/darling/usr/lib/libgone.dylib" "$a/usr/lib/libgone.dylib" | xargs) == '755 644' ]] || fail 'another mode'
chmod 644 "$payload/overlays/usr/lib/libgone.dylib"
# A line less, for a file that Darling has too: that one comes back, though the image before lacks it.
cp "$manifest" "$tmp/manifest"
grep -v '^file payload:darling/dyld-cache-probe ' "$tmp/manifest" > "$manifest"
build "$tmp/d" --previous "$tmp/b"
[[ $status == 0 && $(cat "$tmp/d/libexec/darling/usr/lib/dyld") == "Darling's usr/lib/dyld" ]] || fail "Darling's file does not come back: status $status"
[[ $(new_files "$tmp/d") == './image-inputs.json ./image.json ./libexec/darling/usr/lib/dyld' ]] || fail "what is new after that: $(new_files "$tmp/d")"
cp "$tmp/manifest" "$manifest"
build "$tmp/e" --previous "$tmp/d"
[[ $status == 0 && $(cat "$tmp/e/libexec/darling/usr/lib/dyld") == 'our dyld-cache-probe' && $(cat "$tmp/d/libexec/darling/usr/lib/dyld") == "Darling's usr/lib/dyld" ]] || fail 'the line again'
# A file that is missing in the image before, or has another size or mode, is not taken from there. Nor one of a tree.
cp -a "$tmp/a" "$tmp/broken"
rm "$tmp/broken/libexec/darling/bin/bash"
echo more >> "$tmp/broken/libexec/darling/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"
chmod 600 "$tmp/broken/libexec/darling/usr/sbin/iokitd"
build "$tmp/f" --previous "$tmp/broken"
((status == 0)) && builder verify "$tmp/f" || fail "from a broken image: status $status"
[[ $(names "$tmp/f") == "$(names "$tmp/b2")" ]] || fail 'from a broken image it is not the same'
# One without its second file, or of another version of the builder, only takes longer.
rm "$tmp/broken/image-inputs.json"
build "$tmp/g" --previous "$tmp/broken"
[[ $status == 0 && $(names "$tmp/g") == "$(names "$tmp/b2")" ]] || fail 'without image-inputs.json'
# Its folders, links and modes would be taken as they are, and the new image would say that they are right. So it is only used unchanged.
rm -rf "$tmp/broken"
cp -a "$tmp/a" "$tmp/broken"
python3 -I - "$tmp/broken/image-inputs.json" <<'PY'
import json, sys
inputs = json.load(open(sys.argv[1]))
links = [entry for listing in inputs["listings"].values() for entry in listing["entries"].values() if entry["type"] == "link"]
assert links
for link in links:
    link["target"] = "nowhere"
json.dump(inputs, open(sys.argv[1], "w"))
PY
if builder verify "$tmp/broken" > "$tmp/out" || [[ $(cat "$tmp/out") != 'image-inputs.json: has another content' ]]; then fail 'verify does not see a changed image-inputs.json'; fi
build "$tmp/h" --previous "$tmp/broken"
[[ $status == 0 && $(names "$tmp/h") == "$(names "$tmp/b2")" ]] || fail 'links are taken from a changed image-inputs.json'
rm -rf "$tmp/h"
[[ $(builder verify "$tmp/a" --progress | tail -n 1) =~ ^progress\ ([0-9]+)\ ([0-9]+)$ && ${BASH_REMATCH[1]} == "${BASH_REMATCH[2]}" ]] || fail 'the progress of verify'
# Damage that neither the size nor the mode shows, in a file of each kind of input.
job=System/Library/LaunchDaemons/com.apple.coreservices.launchservicesd.plist
damage() { # FILE...: other bytes in a copy of the first image
    rm -rf "$tmp/broken"
    cp -a "$tmp/a" "$tmp/broken"
    for f; do
        printf '\1' | dd of="$tmp/broken/libexec/darling/$f" bs=1 seek=2 conv=notrunc status=none
        [[ $(stat -c '%s %a' "$tmp/broken/libexec/darling/$f") == "$(stat -c '%s %a' "$a/$f")" ]] || fail "the test has changed more of $f than its content"
    done
}
damaged=(bin/bash usr/lib/libdarling_crash_trace.dylib System/Library/CoreServices/Finder.app/Contents/MacOS/Finder "$job" usr/libexec/lsd)
damage "${damaged[@]}"
build "$tmp/h" --previous "$tmp/broken"
((status == 0)) && builder verify "$tmp/h" || fail "from an image with damaged files: status $status"
build "$tmp/h2"
[[ $(names "$tmp/h") == "$(names "$tmp/h2")" && $(new_files "$tmp/h" | wc -w) -eq $((${#damaged[@]} + 2)) ]] || fail "what is new after damage: $(new_files "$tmp/h")"
# Another line has the archive read after a job that was taken as known, and that has to be made again. It must not become Darling's.
damage "$job"
sed -i 's#log=/var/log/apple-runningboardd.stderr#log=/var/log/other.stderr#' "$manifest"
build "$tmp/i" --previous "$tmp/broken"
cp "$tmp/manifest" "$manifest"
((status == 0)) && cmp "$tmp/i/libexec/darling/$job" "$a/$job" && builder verify "$tmp/i" || fail "a job that was known: status $status"
# One whose record cannot be read is not needed.
truncate -s 1000 "$tmp/broken/image.json"
build "$tmp/j" --previous "$tmp/broken"
((status == 0)) && grep -q 'taking nothing from the image before' "$tmp/out" && [[ $(names "$tmp/j") == "$(names "$tmp/h2")" ]] && builder verify "$tmp/j" || fail "from an image without a record: status $status"
[[ $(listing "$tmp/a") == "$before" ]] || fail 'the first image was changed later'
echo 'hard links ok'

# --- 4. verify ------------------------------------------------------------------------------------------------------
differs() { # WORDS COMMAND...: COMMAND changes the image $broken
    rm -rf "$tmp/broken"
    cp -a "$tmp/a" "$tmp/broken"
    (cd "$tmp/broken/libexec/darling" && "${@:2}")
    if builder verify "$tmp/broken" > "$tmp/out"; then fail "verify does not see: $1"; fi
    [[ $(cat "$tmp/out") == "libexec/darling/$1" ]] || fail "verify says: $(cat "$tmp/out"), and not: $1"
}
differs 'bin/bash: has another content' sed -i 's/D/d/' bin/bash
differs 'bin/bash: has the mode 0700, not 0755' chmod 700 bin/bash
differs 'bin/bash is missing' rm bin/bash
differs 'bin/more is not in image.json' touch bin/more
differs 'etc: leads to /etc, not to private/etc' ln -sfn /etc etc
differs 'private/etc/hosts: is a folder, not a file' bash -c 'rm private/etc/hosts; mkdir private/etc/hosts'
rm "$tmp/broken/image.json"
if builder verify "$tmp/broken" > "$tmp/out" 2>&1; then fail 'verify takes a folder without image.json'; fi
grep -q 'is not an image of ours' "$tmp/out" || fail 'a folder without image.json'
echo 'verify ok'

# --- 5. lipo --------------------------------------------------------------------------------------------------------
thinned() { # FILE: writes $tmp/thinned
    python3 -I - "$payload/runtime/image.py" "$1" "$tmp/thinned" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("image", sys.argv[1])
image = sys.modules["image"] = importlib.util.module_from_spec(spec)
spec.loader.exec_module(image)
try:
    open(sys.argv[3], "wb").write(image.thin(open(sys.argv[2], "rb").read(), sys.argv[2]))
except image.Refused as error:
    sys.exit(str(error))
PY
}
for kind in thin fat32 fat64; do
    KEEP_THIN=1 macho "$tmp/m/$kind" "a $kind file" "$kind"
    thinned "$tmp/m/$kind" && cmp "$tmp/thinned" "$tmp/m/$kind.thin" || fail "the Intel part of a $kind file"
done
macho "$tmp/m/arm" arm arm
put 'no Mach-O' "$tmp/m/text"
for f in arm text; do if thinned "$tmp/m/$f" 2>/dev/null; then fail "an Intel part in: $f"; fi; done
clt=/Library/Developer/CommandLineTools/usr/bin
if [[ -x $clt/lipo ]]; then
    echo 'int f(void) { return 1; }' > "$tmp/f.c"
    for arch in x86_64 arm64 x86_64h; do "$clt/clang" -arch "$arch" -mmacosx-version-min=11.0 -c -o "$tmp/m/$arch.o" "$tmp/f.c"; done
    "$clt/lipo" -create "$tmp/m"/{arm64,x86_64h,x86_64}.o -output "$tmp/m/universal"
    "$clt/lipo" -create -fat64 "$tmp/m"/{arm64,x86_64h,x86_64}.o -output "$tmp/m/universal64"
    for f in universal universal64; do
        "$clt/lipo" -thin x86_64 "$tmp/m/$f" -output "$tmp/m/lipo"
        thinned "$tmp/m/$f" && cmp "$tmp/thinned" "$tmp/m/lipo" || fail "not what lipo takes of $f"
    done
    echo 'lipo ok'
fi

# --- 6. refusals ----------------------------------------------------------------------------------------------------
refused() { # WORDS
    rm -rf "$tmp/x"
    build "$tmp/x"
    ((status != 0)) && grep -qF -- "$1" "$tmp/out" && ! grep -q Traceback "$tmp/out" || fail "not refused: $1 (status $status)"
}
archive=$payload/darling/darling.tar.zst
cp "$archive" "$tmp/archive"
with_member() { # WORDS NAME KIND [TARGET]
    python3 -I - "$tmp/member.tar" "${@:2}" <<'PY'
import tarfile, sys
path, name, kind, *target = sys.argv[1:]
with tarfile.open(path, "w") as archive:
    member = tarfile.TarInfo(name)
    member.type = {"file": tarfile.REGTYPE, "device": tarfile.CHRTYPE, "hardlink": tarfile.LNKTYPE, "fifo": tarfile.FIFOTYPE}[kind]
    member.linkname = target[0] if target else ""
    archive.addfile(member)
PY
    zstd -qf "$tmp/member.tar" -o "$archive"
    refused "$1"
}
with_member 'is neither a file, a folder nor a link' opt/sugarplum/current/dev/null device
with_member 'is neither a file, a folder nor a link' opt/sugarplum/current/pipe fifo
with_member 'is neither a file, a folder nor a link' opt/sugarplum/current/a hardlink opt/sugarplum/current/b
with_member 'is not a name inside a folder' /etc/passwd file
with_member 'is not a name inside a folder' opt/sugarplum/current/../../../etc/passwd file
with_member 'is not in opt/sugarplum/current/' usr/local/bin/darling file
echo 'no archive' > "$archive"
refused 'could not unpack'
cp "$tmp/archive" "$archive"
with_line() { cp "$tmp/manifest" "$manifest"; printf '%s\n' "$2" >> "$manifest"; refused "$1"; cp "$tmp/manifest" "$manifest"; } # WORDS LINE
with_line 'there is no kind of line named copy' 'copy payload:other /other'
with_line 'is not written like this' 'file payload:other /other'
with_line 'is not written like this' 'file payload:other /other 0644 thinn'
with_line 'is not in one of payload, apple' 'file other /other 0644'
with_line 'is not a name inside a folder' 'file payload:../out /other 0644'
with_line 'is not a name inside a folder' 'file payload:other /../../../other 0644'
with_line 'which is a file' 'file payload:other /usr/lib/dyld/other 0644'
with_line 'which is a link' 'file payload:other /etc/other 0644'
with_line 'cannot read' 'file payload:missing /other 0644'
with_line 'has no Intel part' 'file payload:other /other 0644 thin'
with_line 'is another file than the manifest expects' "file payload:other /other 0644 sha256=$(printf '%064d' 7)"
with_line 'is missing or empty' 'require /not/there'
with_line 'and has to be from payload:other' 'require /usr/lib/dyld from=payload:other'
with_line 'there is no /not/there that could get 4755' 'mode 4755 /not/there'
with_line 'is not one of the known capabilities' 'capability cap_chown+ep /usr/lib/dyld'
with_line 'its label is com.apple.lsd' 'job apple:daemons/com.apple.lsd.plist /j label=other run=/x log=/y'
with_line "it runs ['/usr/libexec/lsd', 'runAsRoot']" 'job apple:daemons/com.apple.lsd.plist /j label=com.apple.lsd was=/usr/libexec/lsd run=/x log=/y'
with_line 'it has no UserName' 'job apple:daemons/com.apple.lsd.plist /j label=com.apple.lsd run=/x log=/y remove=UserName'
with_line 'it has no UserName=other' 'job apple:daemons/com.apple.iconservices.iconservicesd.plist /j label=com.apple.iconservices.iconservicesd run=/x log=/y remove=UserName=other'
with_line 'Darling has no' 'job darling:/not/there /j label=a run=/x log=/y'
with_file() { # WORDS FILE COMMAND...
    mv "$2" "$tmp/kept"
    "${@:3}"
    refused "$1"
    rm -rf "$2"
    mv "$tmp/kept" "$2"
}
with_file 'is empty' "$payload/shims/RunningBoard" touch "$payload/shims/RunningBoard"
with_file 'cannot read' "$payload/shims/RunningBoard" ln -s "$tmp/m/text" "$payload/shims/RunningBoard"
with_file 'is another file than the manifest expects' "$apple/daemons/lsd" macho "$apple/daemons/lsd" 'another lsd' fat32
with_file 'is not the tree that its .sig file is the signature of' "$apple/core/Dock.app/Contents/MacOS/Dock" put other "$apple/core/Dock.app/Contents/MacOS/Dock"
with_file 'is not the signature of a tree' "$apple/core.sig" put other "$apple/core.sig"
mkdir "$tmp/y"
touch "$tmp/y/file"
build "$tmp/y"
((status != 0)) && grep -q 'is not empty' "$tmp/out" || fail 'a folder that has something in it'
cp "$apple/core/Dock.app/Contents/MacOS/Dock" "$tmp/kept"
put other "$apple/core/Dock.app/Contents/MacOS/Dock"
sign_trees "$apple"
refused '/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock is another file than the manifest expects'
cp "$tmp/kept" "$apple/core/Dock.app/Contents/MacOS/Dock"
sign_trees "$apple"
echo 'refusals ok'

# --- 7. the wrappers ------------------------------------------------------------------------------------------------
old_bash=bash
if [[ $(/bin/bash -c 'echo ${BASH_VERSINFO[0]}') == 3 ]]; then old_bash=/bin/bash; fi
base=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit:/System/Library/PrivateFrameworks/RemoteViewServices.framework/Versions/A/RemoteViewServices
quarantine=/usr/lib/system/libquarantine.dylib
# What a wrapper gives its daemon, by running it with its paths in the image, and an exec that says it. PATH is empty, as it may start
# no other program.
given() { # WRAPPER [ARGUMENT...]
    sed "s#\\(source\\|<\\) /usr/#\\1 $a/usr/#; s#/private/var/db/sugarplum#$tmp/db#g" "$libexec/$1.sh" > "$tmp/wrapper.sh"
    sed "s#< /usr/#< $a/usr/#; s#/private/var/db/sugarplum#$tmp/db#g" "$libexec/sugarplum-daemon-environment.sh" > "$tmp/environment.sh"
    sed -i "s#$a/usr/local/libexec/sugarplum-daemon-environment.sh#$tmp/environment.sh#" "$tmp/wrapper.sh"
    env -i PATH=/nowhere "$(type -P "$old_bash")" -c 'exec() { echo "run $*"; echo "inserts $DYLD_INSERT_LIBRARIES"; echo "images $DARLING_DYLD_CACHE_PROBE_IMAGE"
        echo "cache $DYLD_SHARED_CACHE_DIR $DYLD_SHARED_REGION $OBJC_DISABLE_PREOPTIMIZATION"; echo "more ${OS_ACTIVITY_MODE:-} ${LS_DATABASE_DIR:-}"; }
        wrapper=$1; shift; source "$wrapper"' _ "$tmp/wrapper.sh" "${@:2}" 2>&1
}
trace=/usr/lib/libdarling_crash_trace.dylib in=/usr/local/libexec
expect() { # WRAPPER ARGUMENTS RUN INSERTS IMAGES MORE
    local got want arguments
    read -ra arguments <<< "$2"
    got=$(given "$1" "${arguments[@]}" | grep -v '^Starting ')
    want="run $3"$'\n'"inserts $4"$'\n'"images $5"$'\n'"cache /Volumes/SystemRoot/opt/sugarplum/apple/20G1443/dyld private YES"$'\n'"more $6"
    [[ $got == "$want" ]] || fail "$1: $(diff <(echo "$want") <(echo "$got"))"
}
services=/System/Library/CoreServices
wrappers() { # MORE-IMAGES OS-LOG [OS-LOG-OF-THE-ICON-SERVICES]
    local all=$base:/A/One:$quarantine:/B/Two$1
    expect apple-launchservicesd '' "$services/launchservicesd" "$trace:$in/libapple-lsd-shim.dylib" "$all" "$2 "
    expect apple-filecoordination '' /usr/sbin/filecoordinationd "$trace:$in/libapple-filecoordination-shim.dylib" "$all" "$2 "
    expect apple-appleeventsd '' "$services/appleeventsd --server --nosandbox" "$trace:$in/libapple-appleevents-shim.dylib" "$all" "$2 "
    expect apple-db '' '/usr/libexec/lsd runAsRoot' "$trace:$in/libapple-lsd-shim.dylib:$in/libapple-db-shim.dylib" "$all" "$2 /var/db/aqua-lsd"
    expect apple-fonts "$ats/fontd" "$ats/fontd" "$trace:$in/libapple-fonts-shim.dylib" "$all" "$2 "
    expect apple-cvms "$opengl/CVMCompiler 2" "$opengl/CVMCompiler 2" "$trace:$in/libapple-cvms-shim.dylib" "$all" "$2 "
    expect iconservicesd "$services/iconservicesd" "$services/iconservicesd" "$trace:$in/libapple-icons-shim.dylib" "$all" "${3:-$2} "
    # The agent draws, and must not have libquarantine.
    expect iconservicesagent "$services/iconservicesagent" "$services/iconservicesagent" \
        "$trace:$in/libapple-icons-shim.dylib:$in/libapple-icons-cache.dylib" "$base:/A/One:/B/Two$1:/usr/lib/libFosl_dynamic.dylib" "${3:-$2} "
    # It has Apple's SkyLight as an app has it.
    expect sugarplum-render-server '' "$in/sugarplum-render-server" "$trace" "$all:/usr/lib/libFosl_dynamic.dylib:$(source "$here/../../runtime/skylight.sh"; echo "$apple_skylight")" "$2 "
    expect sugarplum-mach-relay '' "$in/sugarplum-mach-relay" '' "/A/One:$quarantine:/B/Two" ' '
}
wrappers '' ''
mkdir "$tmp/db"
printf 'export OS_ACTIVITY_MODE=debug\nextra_images=/X/Extra:/Y/More\n' > "$tmp/db/daemons.env"
wrappers :/X/Extra:/Y/More debug
echo 'icon_services_debug=1' > "$tmp/db/daemons.env"
wrappers '' '' debug
echo 'wrappers ok'

# --- 8. as root -----------------------------------------------------------------------------------------------------
if ((EUID == 0)) && [[ $(uname -s) == Linux ]]; then
    chown -R 12345 "$payload" "$apple"
    build "$tmp/r"
    ((status == 0)) || fail "as root: status $status"
    r=$tmp/r/libexec/darling
    [[ -z $(find "$tmp/r" ! -user 0) && $(find "$tmp/r" -perm /6000) == "$tmp/r/bin/darling" ]] || fail 'the owner or the setuid bits'
    capability() { python3 -I -c 'import os, sys; print(os.getxattr(sys.argv[1], "security.capability").hex())' "$1"; }
    [[ $(capability "$r/usr/sbin/fseventsd") == 0100000200002000000000000000000000000000 ]] || fail 'the capability'
    builder verify "$tmp/r" || fail 'verify as root'
    build "$tmp/s" --previous "$tmp/r"
    [[ $status == 0 && $(new_files "$tmp/s") == './image-inputs.json ./image.json' && $(capability "$r/usr/sbin/fseventsd") == 01* && $(stat -c %a "$tmp/r/bin/darling") == 4755 ]] || fail 'the special files are not shared'
    # One line less: the file without the right has to be another one.
    sed -i '/^capability /d; s/^mode 4755 /mode 0755 /' "$manifest"
    build "$tmp/t" --previous "$tmp/r"
    [[ $status == 0 && $(stat -c %a "$tmp/t/bin/darling" "$tmp/r/bin/darling" | xargs) == '755 4755' && $(capability "$r/usr/sbin/fseventsd") == 01* ]] || fail 'without the special rights'
    if capability "$tmp/t/libexec/darling/usr/sbin/fseventsd" 2>/dev/null; then fail 'the capability stays'; fi
    builder verify "$tmp/r" && builder verify "$tmp/t" || fail 'verify as root, later'
    python3 -I -c 'import os, sys; os.removexattr(sys.argv[1], "security.capability")' "$r/usr/sbin/fseventsd"
    if builder verify "$tmp/r" > "$tmp/out" || ! grep -q 'fseventsd: lacks cap_sys_admin+ep' "$tmp/out"; then fail 'verify does not see a lost capability'; fi
    # Nor is that file, one with another capability, or one that should have none taken into the next image.
    cp "$tmp/manifest" "$manifest"
    python3 -I -c 'import os, struct, sys; os.setxattr(sys.argv[1], "security.capability", struct.pack("<5I", 0x02000001, 1, 0, 0, 0))' "$r/usr/sbin/iokitd"
    build "$tmp/u" --previous "$tmp/r"
    [[ $status == 0 && $(capability "$tmp/u/libexec/darling/usr/sbin/fseventsd") == 0100000200002000000000000000000000000000 ]] && builder verify "$tmp/u" || fail "from an image with wrong capabilities: status $status"
    python3 -I -c 'import os, struct, sys; os.setxattr(sys.argv[1], "security.capability", struct.pack("<5I", 0x02000001, 1, 0, 0, 0))' "$r/usr/sbin/fseventsd"
    build "$tmp/v" --previous "$tmp/r"
    ((status == 0)) && builder verify "$tmp/v" || fail "from an image with another capability: status $status"
    echo 'as root ok'
fi
echo 'image builder: ok'
