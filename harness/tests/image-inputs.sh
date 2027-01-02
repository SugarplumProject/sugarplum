#!/usr/bin/env bash
# Sourced by the offline tests: makes up all the files that a system image is made from (runtime/image.manifest).
#   put CONTENT FILE            writes a file, with the folders it is in
#   macho FILE NAME KIND        a file with the header of a Mach-O of Intel: KIND is thin, fat32, fat64 or arm, which has no such part.
#                               FILE.thin beside it is the Intel part that it has
#   make_payload DIR            our files, with the scripts of this tree, and a Darling
#   make_apple DIR              Apple's files, but for the shared cache
#   make_cache FILE SIZE UUID   the shared cache, with four pages to adjust and nothing else in it. UUID is as printf takes bytes
#   sign_trees APPLE            writes the signatures of Apple's trees again
#   pin PAYLOAD APPLE           puts the hashes of Apple's made-up programs into the payload's manifest, in the place of the real ones
#   make_image PAYLOAD APPLE CURRENT   builds the image and has the link CURRENT lead to it, as install.sh does, with the payload's
#                               image-id. The images are in CURRENT.images
# Needs zstd and GNU tar.
image_inputs_here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
put() { mkdir -p "${2%/*}"; printf '%s\n' "$1" > "$2"; }
macho() {
    mkdir -p "${1%/*}"
    python3 -I - "$@" <<'PY'
import os, struct, sys
path, name, kind = sys.argv[1:]
def part(cpu, subtype):
    return struct.pack("<4I", 0xFEEDFACF, cpu, subtype, 2) + f"{name} for {cpu:x}\n".encode() * 40
intel, arm = part(0x01000007, 3), part(0x0100000C, 0x80000002)
if kind == "thin":
    data = intel
elif kind == "arm":
    data = struct.pack(">2I", 0xCAFEBABE, 1) + struct.pack(">5I", 0x0100000C, 2, 4096, len(arm), 12)
    data = data.ljust(4096, b"\0") + arm
else:
    layout, magic, more = (">5I", 0xCAFEBABE, ()) if kind == "fat32" else (">2I2Q2I", 0xCAFEBABF, (0,))
    data = struct.pack(">2I", magic, 2)
    data += struct.pack(layout, 0x01000007, 3, 4096, len(intel), 12, *more) + struct.pack(layout, 0x0100000C, 0x80000002, 8192, len(arm), 12, *more)
    data = (data.ljust(4096, b"\0") + intel).ljust(8192, b"\0") + arm
open(path, "wb").write(data)
if os.environ.get("KEEP_THIN"):
    open(path + ".thin", "wb").write(intel)
PY
    chmod 755 "$1"
}
make_darling() { # ARCHIVE
    local top system f
    top=$(mktemp -d "${TMPDIR:-/tmp}/darling.XXXXXX")
    system=$top/opt/sugarplum/current/libexec/darling
    # The scripts run the image's darling. A test has its own as `darling-stand-in` in PATH.
    printf '#!/bin/sh\nexec darling-stand-in "$@"\n' > "$top/darling"
    mkdir -p "$top/opt/sugarplum/current/bin"
    mv "$top/darling" "$top/opt/sugarplum/current/bin/darling"
    put 'a library' "$top/opt/sugarplum/current/lib/libdarling.so"
    for f in usr/lib/dyld usr/lib/system/libdyld.dylib usr/sbin/iokitd usr/sbin/fseventsd usr/sbin/filecoordinationd usr/bin/write bin/bash \
        System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight System/Library/CoreServices/SystemVersion.plist \
        System/Library/Frameworks/AppKit.framework/Versions/C/AppKit private/etc/hosts; do put "Darling's $f" "$system/$f"; done
    ln -s C "$system/System/Library/Frameworks/AppKit.framework/Versions/Current"
    mkdir -p "$system/private/tmp" "$system/private/var/tmp" "$system/System/Volumes" "$system"/{Applications,Library/Preferences,Volumes,dev,proc}
    ln -s ../.. "$system/System/Volumes/Data"
    ln -s private/etc "$system/etc"
    python3 -I - "$system/System/Library/LaunchDaemons" <<'PY'
import os, plistlib, sys
os.makedirs(sys.argv[1])
for label, more in {
    "com.apple.coreservices.launchservicesd": {"ProgramArguments": ["/x"], "MachServices": {"ls": True}},
    "com.apple.runningboard": {"Program": "/usr/libexec/runningboardd", "MachServices": {"rb": True}},
    "com.apple.FileCoordination": {"Program": "/usr/sbin/filecoordinationd"},
}.items():
    with open(os.path.join(sys.argv[1], label + ".plist"), "wb") as f:
        plistlib.dump({"Label": label, **more}, f)
PY
    find "$top" -type f -exec chmod 644 {} +
    find "$top" -type d -exec chmod 755 {} +
    chmod 755 "$system/usr/lib/dyld" "$system/usr/sbin/"* "$system/bin/bash"
    chmod 4755 "$top/opt/sugarplum/current/bin/darling"
    # macOS gives a new file the group of its folder, and allows setgid only for a group that we are in.
    chgrp "$(id -g)" "$system/usr/bin/write"
    chmod 2755 "$system/usr/bin/write"
    [[ -g $system/usr/bin/write ]] || { echo 'image-inputs.sh: no setgid bit on usr/bin/write' >&2; return 1; }
    chmod 1777 "$system/private/tmp" "$system/private/var/tmp"
    mkdir -p "${1%/*}"
    tar -C "$top" --owner=0 --group=0 --format=posix --zstd -cf "$1" opt/sugarplum/current
    rm -rf "$top"
}
make_payload() {
    local payload=$1 f
    mkdir -p "$payload"
    cp -R "$image_inputs_here/../../runtime" "$payload/"
    put /A/One "$payload/images/calculator-boundary-selection.txt"
    printf "%s\n" /usr/lib/system/libquarantine.dylib /B/Two >> "$payload/images/calculator-boundary-selection.txt"
    put /F/Finder "$payload/images/finder-images.txt"
    put /D/Dock "$payload/images/dock-images.txt"
    for f in RunningBoard sugarplum-runningboardd libapple-{lsd,db,dock-prefs,filecoordination,icons,fonts,appleevents,cvms}-shim.dylib libapple-icons-cache.dylib; do put "our $f" "$payload/shims/$f"; done
    for f in dyld-cache-probe libdyld-cache-probe.dylib; do put "our $f" "$payload/darling/$f"; done
    for f in sugarplum-windowserver sugarplum-mach-relay sugarplum-render-server; do put "our $f" "$payload/bin/$f"; done
    chmod 755 "$payload/bin/"*
    put version "$payload/overlays/System/Library/CoreServices/SystemVersion.plist"
    for f in libsugarplum-{preference-access,mounted-volumes,system-gaps} libdarling_crash_trace libaqua-app-metadata-test system/libsystem_eligibility; do
        put "our $f" "$payload/overlays/usr/lib/$f.dylib"
        chmod 755 "$payload/overlays/usr/lib/$f.dylib"
    done
    put 'Not a library on purpose, for the test' "$payload/overlays/usr/lib/libgone.dylib"
    put 'for Finder' "$payload/finder-overlay/libsystem_eligibility.dylib"
    make_darling "$payload/darling/darling.tar.zst"
}
make_cache() {
    python3 -I - "$image_inputs_here/../../runtime/cache.py" "$1" "$2" <<'PY'
import importlib.util, sys
program, path, size = sys.argv[1:]
spec = importlib.util.spec_from_file_location("cache", program)
cache = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cache)
with open(path, "wb") as f:
    f.write(cache.made_up())
    f.truncate(int(size))
PY
    # shellcheck disable=SC2059 # the bytes
    printf "$3" | dd of="$1" bs=1 seek=88 conv=notrunc status=none
}
make_apple() {
    local apple=$1 private=System/Library/PrivateFrameworks core=System/Library/CoreServices f kind=fat32
    put 'the info of AppKit' "$apple/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources/Info.plist"
    put 'a layout' "$apple/ui/System/Library/Keyboard Layouts/German.keylayout"
    put 'the info of GenerationalStorage' "$apple/ui/$private/GenerationalStorage.framework/Versions/A/Resources/Info.plist"
    put 'the info of OpenCL' "$apple/opencl/System/Library/Frameworks/OpenCL.framework/Versions/A/Resources/Info.plist"
    for f in Finder Dock; do put "$f" "$apple/core/$f.app/Contents/MacOS/$f"; done
    for f in IconFoundation IconServices; do put "the info of $f" "$apple/finder-icons/$private/$f.framework/Versions/A/Resources/Info.plist"; done
    put 'an icon' "$apple/finder-icons/$core/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns"
    put types "$apple/finder-icons/$core/CoreTypes.bundle/Contents/Info.plist"
    for f in CoreGlyphs CoreGlyphsPrivate; do put glyphs "$apple/finder-icons/$core/$f.bundle/Contents/Resources/Assets.car"; done
    for f in Calculator TextEdit; do put "$f" "$apple/apps/$f.app/Contents/MacOS/$f"; done
    for f in launchservicesd lsd filecoordinationd appleeventsd iconservicesagent iconservicesd; do
        macho "$apple/daemons/$f" "$f" "$kind"
        if [[ $kind == fat32 ]]; then kind=fat64; else kind=fat32; fi
    done
    macho "$apple/daemons/CVMServer" CVMServer fat32
    macho "$apple/daemons/CVMCompiler" CVMCompiler thin
    for f in system com.apple.iconservices{agent,d}; do put "(version 1) ; $f" "$apple/daemons/$f.sb"; done
    python3 -I - "$apple/daemons" <<'PY'
import os, plistlib, sys
core = "/System/Library/CoreServices/"
opengl = "/System/Library/Frameworks/OpenGL.framework/Versions/A/Libraries/"
for label, more in {
    "com.apple.FileCoordination": {"Program": "/usr/sbin/filecoordinationd", "EnablePressuredExit": True,
        "MachServices": {"com.apple.FileCoordination": True, "com.apple.ProgressReporting": True}},
    "com.apple.coreservices.appleevents": {"ProgramArguments": [core + "appleeventsd", "--server"], "UserName": "_appleevents"},
    "com.apple.lsd": {"ProgramArguments": ["/usr/libexec/lsd", "runAsRoot"]},
    "com.apple.iconservices.iconservicesd": {"ProgramArguments": [core + "iconservicesd"], "UserName": "_iconservices"},
    "com.apple.iconservices.iconservicesagent": {"ProgramArguments": [core + "iconservicesagent"]},
    "com.apple.FontWorker": {"Program": "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/ATS.framework/Versions/A/Support/fontworker"},
    "com.apple.cvmsServ": {"ProgramArguments": [opengl + "CVMServer"]},
    "com.apple.cvmsCompAgent_x86_64": {"ProgramArguments": [opengl + "CVMCompiler", "2"], "LimitLoadToSessionType": "Background"},
    "com.apple.cvmsCompAgent_x86_64_1": {"ProgramArguments": [opengl + "CVMCompiler", "3"], "LimitLoadToSessionType": "Background"},
}.items():
    with open(os.path.join(sys.argv[1], label + ".plist"), "wb") as f:
        plistlib.dump({"Label": label, **more}, f)
# Its label is not its name.
with open(os.path.join(sys.argv[1], "com.apple.fontd.useragent.plist"), "wb") as f:
    plistlib.dump({"Label": "com.apple.xtyped", "ProgramArguments": ["/System/Library/Frameworks/ApplicationServices.framework/Frameworks/ATS.framework/Support/fontd"]}, f)
PY
    sign_trees "$apple"
}
sign_trees() {
    local tree
    for tree in ui opencl core finder-icons; do python3 -I "$image_inputs_here/../tools/tree-sig.py" "$1/$tree" > "$1/$tree.sig"; done
}
pin() {
    python3 -I - "$1" "$2" <<'PY'
import hashlib, importlib.util, re, sys
payload, apple = sys.argv[1:]
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("image", f"{payload}/runtime/image.py")
image = sys.modules["image"] = importlib.util.module_from_spec(spec)
spec.loader.exec_module(image)
path = f"{payload}/runtime/image.manifest"
lines = open(path).read().splitlines()
pinned = 0
for number, line in enumerate(lines):
    if line.startswith("#") or "sha256=" not in line:
        continue
    words = line.split()
    if words[0] == "file":
        content = image.thin(open(f"{apple}/{words[1].removeprefix('apple:')}", "rb").read(), words[1])
    else:
        name = words[1].rpartition("/")[2]
        content = open(f"{apple}/core/{name}.app/Contents/MacOS/{name}", "rb").read()
    lines[number] = re.sub("sha256=[0-9a-f]{64}", "sha256=" + hashlib.sha256(content).hexdigest(), line)
    pinned += 1
assert pinned == 10, pinned
open(path, "w").write("\n".join(lines) + "\n")
PY
}
make_image() {
    local id
    id=$(python3 -I "$1/runtime/image.py" id --payload "$1" --apple "$2") || return 1
    if [[ ! -d $3.images/$id ]]; then
        mkdir -p "$3.images"
        python3 -I "$1/runtime/image.py" build --payload "$1" --apple "$2" --out "$3.images/$id" > /dev/null || return 1
    fi
    ln -sfn "$3.images/$id" "$3"
    echo "$id" > "$1/image-id"
}
