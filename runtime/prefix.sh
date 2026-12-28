#!/usr/bin/env bash
# Sourced: assembles a Darling prefix from scratch.
#   aqua_prefix_ensure LAYER PREFIX   create PREFIX with LAYER if it is missing; reuse it when its stamp matches;
#                                     rebuild it when the stamp is stale; refuse a prefix that has no stamp
#                                     (a hand-built one) rather than touch it
# Layers, declared in aqua_prefix_layer_* below (finder includes base):
#   base    Big Sur resources (fonts, ColorSync, keyboard layouts, SystemAppearance, ICU 66, framework Resources with
#           their Versions/Current and Resources links), the overlays (crash trace, eligibility, metadata
#           probe, SystemVersion.plist, and the readback, preference access, mounted volumes, software OpenCL and
#           system gaps libraries, which every app runs with), what OpenCL needs beside the cache to compile for the CPU in the app,
#           dyld-cache-probe as usr/lib/dyld, its libdyld and iokitd
#   finder  base + Finder.app and Dock.app (hash-checked), the Finder eligibility variant, CoreTypes, IconServices,
#           IconFoundation and CoreGlyphs, the System/Volumes/Data forwarders, the stripped FileCoordination plist,
#           /Users/<user>/FinderTest
# No layer has a file at SkyLight's path, and aqua_prefix_ensure fails if there is one. The apps list Apple's SkyLight in the
# cache selection. What does not, such as launchservicesd, gets Darling's stock one from its root under the prefix: only as a
# link-time dependency of CoreGraphics.
# Inputs come from the payload and from Apple's files (paths.sh). Each tree of the latter has a .sig file.
# Two kinds of content:
#  - Immutable inputs, in the stamp (<prefix>/.sugarplum-prefix): layer, AQUA_PREFIX_VERSION, the hash of this script,
#    the Darling archive hash, the hashes of dyld-cache-probe, its libdyld, iokitd-patched and SystemVersion.plist, and the signature
#    of the Big Sur trees (ui, opencl, core, finder-icons). The Data forwarders, FileCoordination plist and FinderTest derive from
#    the stock Darling files at assembly time. Same stamp: the prefix is reused untouched. Different stamp: a new prefix is
#    built in a temporary directory beside the target, PREFIX.new-XXXXXX, and exchanged with it in one step, then the old one is
#    removed; a live prefix is never changed in place, and the swap is refused while a Sugarplum session runs (windowserver.pid
#    of paths.sh). A prefix without a stamp is refused. The prefix of the user's session (SUGARPLUM_RUNTIME_PREFIX) keeps the
#    user's folder: see aqua_prefix_keep_home. Every other prefix starts afresh.
#  - Overlay files (crash tracer, metadata probe, the libraries named above, libsystem_eligibility, of which
#    the finder layer uses the Finder variant, and the files for libraries that must look absent), declared once in
#    aqua_prefix_overlays. They are not in the stamp, only the list of the absent libraries is. Every
#    aqua_prefix_ensure compares each one with the payload's copy and refreshes those that differ (temporary name, rename), so
#    a new build of one never rebuilds a prefix and no app can run with a stale one. The refresh is refused while a session
#    runs.
# Per-run state (logs, LaunchServices database, caches) is in neither. daemons.sh installs the daemons and shims,
# after every aqua_prefix_ensure.
# A caller that has the system elsewhere than in the prefix sets aqua_prefix_ensure_hook to the name of a function, which
# aqua_prefix_ensure then calls with PREFIX instead.
# Run directly: prefix.sh check|ensure LAYER [PREFIX], by default that of the session (check exits 0 ok, 3 missing, 4 stale,
# 5 unstamped).
# The stock dyld mtime must not change while assembling.
# shellcheck disable=SC2154

AQUA_PREFIX_VERSION=4
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
aqua_prefix_self=$(readlink -f "${BASH_SOURCE[0]}")
aqua_prefix_apple=$SUGARPLUM_RUNTIME_APPLE
aqua_prefix_darling=$SUGARPLUM_RUNTIME_PAYLOAD/darling
aqua_prefix_stock_root=$SUGARPLUM_RUNTIME_DARLING_ROOT
aqua_prefix_finder_sha=5d7d0db44dbe733892220377c67e7417ba4b918abde4d347433a0f24badd1e82
aqua_prefix_dock_sha=daefa8a250c97dbf4e08e0d36a66b67a82669f811a639ad65608b3159f3cc3bd

aqua_prefix_log() { printf 'prefix: %s\n' "$*" >&2; }
aqua_prefix_die() { aqua_prefix_log "ERROR: $*"; return 1; }
# Darling goes on after the command that started it, so every `darling` in here is run without the descriptors of the locks that
# prepare.sh has, or they would stay locked.
aqua_prefix_shutdown() { DPREFIX=$1 timeout -k 2 10 darling shutdown </dev/null 8<&- 9>&-; } # PREFIX

# Fresh Darling init into the empty directory $1: first boot, host certificate import, shutdown.
aqua_prefix_init() (
    set -e
    local copy=$1 stock=$aqua_prefix_stock_root/usr/lib/dyld before after anchors i
    before=$(stat -c %y "$stock")
    trap 'aqua_prefix_shutdown "$copy" || true' EXIT
    DPREFIX=$copy timeout -k 3 30 darling shell uname -a </dev/null 8<&- 9>&-
    # Host certificate import continues after the first shell returns.
    # An early shutdown can strand certsIndex.data.<pid> on the next boot.
    anchors=$copy/System/Library/Security/Certificates.bundle/Contents/Resources
    for ((i=0; i<100; i++)); do
        if [[ -s $anchors/certsIndex.data && -s $anchors/certsTable.data && -s $copy/Library/Keychains/System.keychain ]]; then break; fi
        sleep .2
    done
    test -s "$anchors/certsIndex.data" && test -s "$anchors/certsTable.data" || {
        echo 'Darling host certificate import did not finish' >&2
        exit 1
    }
    aqua_prefix_shutdown "$copy"
    trap - EXIT
    after=$(stat -c %y "$stock")
    echo "Initialized $copy stock dyld before=$before after=$after"
    [[ $before == "$after" ]]
)

# Frameworks that got a Versions/X/Resources directory need Versions/Current -> X and Resources -> Versions/Current/Resources.
aqua_prefix_link_frameworks() {
    local prefix=$1 dir fw version
    while IFS= read -r dir; do
        version=${dir%/Resources}
        version=${version##*/}
        fw=${dir%/Resources}
        fw=${fw%/*}
        [[ ${fw##*/} == Versions ]] || continue
        fw=${fw%/*}
        [[ $fw == *.framework ]] || continue
        if [[ ! -e $fw/Versions/Current && ! -L $fw/Versions/Current ]]; then ln -s "$version" "$fw/Versions/Current"; fi
        if [[ ! -e $fw/Resources && ! -L $fw/Resources ]]; then ln -s Versions/Current/Resources "$fw/Resources"; fi
    done < <(find "$prefix/System/Library" -type d -path '*.framework/Versions/*/Resources' 2>/dev/null)
}

# System/Volumes/Data forwarders to the merged Darling root (the Finder needs them).
aqua_prefix_data_volume() {
    local prefix=$1 data=$1/System/Volumes/Data directory name target link
    local entries=()
    for directory in "$prefix" "$prefix/System" "$prefix/System/Volumes" "$data"; do
        if [[ -L $directory || ( -e $directory && ! -d $directory ) ]]; then
            echo "Unexpected Finder prefix path: $directory" >&2
            return 1
        fi
    done
    for name in Applications Developer Library Network System Users Volumes bin cores dev etc home opt private proc sbin tmp usr var; do
        if [[ ! -e $prefix/$name && ! -L $prefix/$name && ! -e $aqua_prefix_stock_root/$name && ! -L $aqua_prefix_stock_root/$name ]]; then
            continue
        fi
        target=../../../$name
        link=$data/$name
        if [[ -L $link && $(readlink -- "$link") == "$target" ]]; then
            continue
        fi
        if [[ -e $link || -L $link ]]; then
            echo "Unexpected existing Finder Data entry: $link" >&2
            return 1
        fi
        entries+=("$name")
    done
    # The upper directory masks Darling's lower Data symlink. Resolve each
    # forwarder from inside the mounted Darling root to include both layers.
    (umask 022; mkdir -p -- "$data")
    for name in "${entries[@]}"; do
        ln -sT -- "../../../$name" "$data/$name"
    done
}

# The stock com.apple.FileCoordination.plist without MachServices.com.apple.ProgressReporting.
aqua_prefix_progress_plist() {
    /usr/bin/python3 - "$aqua_prefix_stock_root" "$1" <<'PY'
import os
from pathlib import Path
import plistlib
import sys
import tempfile

stock_root, prefix = map(Path, sys.argv[1:])
path = Path("System/Library/LaunchDaemons/com.apple.FileCoordination.plist")
destination = prefix / path
service = "com.apple.ProgressReporting"

def load_plist(file):
    with file.open("rb") as stream:
        return plistlib.load(stream)

for parent in (prefix, prefix / "System", prefix / "System/Library", destination.parent):
    if parent.is_symlink() or (parent.exists() and not parent.is_dir()):
        sys.exit(f"Unexpected Finder prefix path: {parent}")

expected = load_plist(stock_root / path)
services = expected.get("MachServices")
if not isinstance(services, dict) or services.get(service) is not True:
    sys.exit(f"Expected enabled {service} in the stock file coordination plist")
del services[service]
expected_bytes = plistlib.dumps(expected)

if not os.path.lexists(destination):
    os.umask(0o022)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=destination.parent) as staged:
        staged.write(expected_bytes)
        staged.flush()
        os.fchmod(staged.fileno(), 0o644)
        try:
            os.link(staged.name, destination)
        except FileExistsError:
            pass  # A concurrent install must pass the same verification.

if destination.is_symlink() or not destination.is_file():
    sys.exit(f"Unexpected Finder file coordination path: {destination}")
if plistlib.dumps(load_plist(destination)) != expected_bytes:
    sys.exit(f"Conflicting Finder file coordination plist: {destination}")
print(f"Finder file coordination plist verified: omitted only MachServices.{service}")
PY
}

aqua_prefix_layer_base() {
    local p=$1 apple=$aqua_prefix_apple
    cp -a "$apple/ui/." "$apple/opencl/." "$p/"
    # Foundation crashes when an app saves over a file if this folder is missing.
    [[ -s $p/System/Library/PrivateFrameworks/GenerationalStorage.framework/Versions/A/Resources/Info.plist ]] \
        || { aqua_prefix_die "the Big Sur resources in $apple/ui have no GenerationalStorage.framework"; return 1; }
    aqua_prefix_link_frameworks "$p"
    install -D -m 0644 "$SUGARPLUM_RUNTIME_PAYLOAD/overlays/System/Library/CoreServices/SystemVersion.plist" "$p/System/Library/CoreServices/SystemVersion.plist"
    install -D -m 0755 "$aqua_prefix_darling/dyld-cache-probe" "$p/usr/lib/dyld"
    install -D -m 0755 "$aqua_prefix_darling/libdyld-cache-probe.dylib" "$p/usr/lib/system/libdyld.dylib"
    install -D -m 0755 "$aqua_prefix_darling/iokitd-patched" "$p/usr/sbin/iokitd"
}

aqua_prefix_layer_finder() {
    local p=$1 apple=$aqua_prefix_apple core=$1/System/Library/CoreServices folder
    aqua_prefix_layer_base "$p"
    mkdir -p "$core"
    cp -a "$apple/core/Finder.app" "$apple/core/Dock.app" "$core/"
    echo "$aqua_prefix_finder_sha  $core/Finder.app/Contents/MacOS/Finder" | sha256sum -c - >&2
    echo "$aqua_prefix_dock_sha  $core/Dock.app/Contents/MacOS/Dock" | sha256sum -c - >&2
    cp -a "$apple/finder-icons/." "$p/"
    aqua_prefix_link_frameworks "$p"
    local f
    for f in PrivateFrameworks/IconFoundation PrivateFrameworks/IconServices; do
        test -s "$p/System/Library/$f.framework/Resources/Info.plist"
    done
    test -s "$p/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns"
    for f in CoreGlyphs CoreGlyphsPrivate; do
        test -n "$(find "$p/System/Library/CoreServices/$f.bundle" -name Assets.car -type f -size +0c -print)"
    done
    aqua_prefix_data_volume "$p"
    aqua_prefix_progress_plist "$p" >&2
    folder=$p/Users/$(id -un)/FinderTest
    mkdir -p "$folder/Subfolder"
    touch "$folder"/{Alpha,Bravo}.txt
}

# aqua_prefix_skylight_expect PREFIX: nothing at SkyLight's path in the prefix, and Darling's stock one below it.
aqua_prefix_skylight_expect() {
    local prefix=$1 sky=System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight
    if [[ -e $prefix/$sky || -L $prefix/$sky ]]; then
        aqua_prefix_die "$prefix/$sky must not exist: it would hide Darling's stock SkyLight. Delete the prefix and run again."
        return 1
    fi
    [[ -e $aqua_prefix_stock_root/$sky ]] || { aqua_prefix_die "Darling's stock SkyLight is missing at $aqua_prefix_stock_root/$sky"; return 1; }
}

aqua_prefix_inputs() {
    case $1 in
        base) echo ui opencl ;;
        finder) echo ui opencl core finder-icons ;;
        *) return 1 ;;
    esac
}

# The stamp text for LAYER (see the header).
aqua_prefix_stamp() {
    local layer=$1 input sig archive
    archive=$(awk '{print $1; exit}' "$SUGARPLUM_RUNTIME_PAYLOAD/darling-archive.sha256" 2>/dev/null || true)
    printf 'layer=%s version=%s\n' "$layer" "$AQUA_PREFIX_VERSION"
    printf 'assembler %s\n' "$(sha256sum "$aqua_prefix_self" | cut -d' ' -f1)"
    printf 'darling-archive %s\n' "${archive:-none}"
    printf 'dyld-cache-probe %s\n' "$(sha256sum "$aqua_prefix_darling/dyld-cache-probe" | cut -d' ' -f1)"
    printf 'libdyld-cache-probe.dylib %s\n' "$(sha256sum "$aqua_prefix_darling/libdyld-cache-probe.dylib" | cut -d' ' -f1)"
    printf 'iokitd-patched %s\n' "$(sha256sum "$aqua_prefix_darling/iokitd-patched" | cut -d' ' -f1)"
    printf 'SystemVersion.plist %s\n' "$(sha256sum "$SUGARPLUM_RUNTIME_PAYLOAD/overlays/System/Library/CoreServices/SystemVersion.plist" | cut -d' ' -f1)"
    # The list alone: a library that no longer has to look absent needs a new prefix, as the sync deletes nothing.
    printf 'absent-libraries %s\n' "$(aqua_prefix_absent | sha256sum | cut -d' ' -f1)"
    for input in $(aqua_prefix_inputs "$layer"); do
        sig=$aqua_prefix_apple/$input.sig
        [[ -s $sig ]] || { aqua_prefix_die "missing $sig: the Big Sur files are not all there"; return 1; }
        printf '%s %s\n' "$input" "$(cat "$sig")"
    done
}

# The libraries that must look absent (compat/src/absent-libraries.txt), as paths in the prefix.
aqua_prefix_absent() {
    (cd "$SUGARPLUM_RUNTIME_PAYLOAD/overlays" && grep -rl '^Not a library on purpose' System usr | LC_ALL=C sort)
}

# The overlay files of LAYER as "source in the payload|path in the prefix|mode". The only list; build and sync both use it.
aqua_prefix_overlays() {
    local o=$SUGARPLUM_RUNTIME_PAYLOAD/overlays
    local eligibility=$o/usr/lib/system/libsystem_eligibility.dylib
    if [[ $1 == finder ]]; then eligibility=$SUGARPLUM_RUNTIME_PAYLOAD/finder-overlay/libsystem_eligibility.dylib; fi
    # Readback (rust/crates/layer-readback) is for the apps' pixels, preference access (compat/src/preference_access.c) for their
    # keyboard layout, mounted volumes (compat/src/mounted_volumes.c) for the save and open panels and Finder, software
    # OpenCL (compat/src/software_opencl.c) for CoreImage, which draws the accent colour of active buttons, and system gaps
    # (compat/src/system_gaps.c) for saving over a file and scrolling with a touchpad. The
    # last ones are files that no loader accepts, for libraries that must look absent (compat/src/absent-libraries.txt).
    printf '%s|%s|%s\n' \
        "$o/usr/lib/libsugarplum-layer-readback.dylib" usr/lib/libsugarplum-layer-readback.dylib 0755 \
        "$o/usr/lib/libsugarplum-preference-access.dylib" usr/lib/libsugarplum-preference-access.dylib 0755 \
        "$o/usr/lib/libsugarplum-mounted-volumes.dylib" usr/lib/libsugarplum-mounted-volumes.dylib 0755 \
        "$o/usr/lib/libsugarplum-software-opencl.dylib" usr/lib/libsugarplum-software-opencl.dylib 0755 \
        "$o/usr/lib/libsugarplum-system-gaps.dylib" usr/lib/libsugarplum-system-gaps.dylib 0755 \
        "$o/usr/lib/libdarling_crash_trace.dylib" usr/lib/libdarling_crash_trace.dylib 0755 \
        "$o/usr/lib/libaqua-app-metadata-test.dylib" usr/lib/libaqua-app-metadata-test.dylib 0755 \
        "$eligibility" usr/lib/system/libsystem_eligibility.dylib 0755
    aqua_prefix_absent | while read -r absent; do printf '%s|%s|%s\n' "$o/$absent" "$absent" 0644; done
}

# Install the overlay files of LAYER that differ from the payload's (temporary name, then rename). With "nobusy" the
# session check is skipped (a prefix under assembly).
aqua_prefix_sync_overlays() {
    local layer=$1 p=$2 mode=${3:-} src dest m entry todo=()
    while IFS='|' read -r src dest m; do
        [[ -s $src ]] || { aqua_prefix_die "overlay $src is missing"; return 1; }
        cmp -s "$src" "$p/$dest" 2>/dev/null || todo+=("$src|$dest|$m")
    done < <(aqua_prefix_overlays "$layer")
    if ((${#todo[@]} == 0)); then return 0; fi
    if [[ $mode != nobusy ]] && aqua_prefix_busy; then
        aqua_prefix_die "overlay files in $p differ from the current ones but a Sugarplum session is running; log out, then run again."
        return 1
    fi
    for entry in "${todo[@]}"; do
        IFS='|' read -r src dest m <<<"$entry"
        install -D -m "$m" "$src" "$p/$dest.new.$$" && mv -f "$p/$dest.new.$$" "$p/$dest" || return 1
        aqua_prefix_log "refreshed $dest in $p"
    done
}

aqua_prefix_build_layer() {
    local layer=$1 copy=$2 stamp=$3
    umask 022
    aqua_prefix_init "$copy" >&2
    "aqua_prefix_layer_$layer" "$copy"
    aqua_prefix_sync_overlays "$layer" "$copy" nobusy
    # For its user alone, as Darling makes it. The trees that were copied into it brought the mode of their own top folder.
    chmod 700 "$copy"
    printf '%s\n' "$stamp" > "$copy/.sugarplum-prefix"
}

# Remove a prefix, whose Darling is down, with the work directory that Darling's overlay had beside it. Some of
# the latter is root's, so a folder of a few KB, PREFIX.new-XXXXXX.workdir, can stay after a prefix was made or made anew. Only root
# can remove it, and it does no harm.
aqua_prefix_remove() { # PREFIX
    # An app that was stopped with a document open leaves its older versions in a folder without write permission.
    find "$1" -type d ! -perm -u+w -exec chmod u+w {} + || true
    rm -rf "$1.workdir" 2>/dev/null || true
    rm -rf "$1"
}
# Remove what assemblies of PREFIX that were cut short left beside it. No other may be running. What cannot be removed stays, as
# it is in nobody's way.
aqua_prefix_remove_copies() { # PREFIX
    local copy
    for copy in "$1".new-??????; do
        [[ -d $copy && ! -L $copy ]] || continue
        aqua_prefix_shutdown "$copy" >/dev/null 2>&1 || true
        aqua_prefix_log "removing $copy, which was not finished"
        aqua_prefix_remove "$copy" || aqua_prefix_log "could not remove all of $copy, going on without"
    done
    rm -rf "$1".new-??????.workdir 2>/dev/null || true
}
# Give the new prefix the user's folder of the old one, in the place of its own: with FinderTest only if that is still there. It
# is a copy, so that the old prefix stays whole until the new one has taken its place. The caches stay behind, as they can be of
# files that are different now. So does all that is outside the folder, such as the LaunchServices database and the icons.
aqua_prefix_keep_home() { # OLD NEW
    local name from to
    name=$(id -un) || return 1
    from=$1/Users/$name to=$2/Users/$name
    if [[ ! -e $from && ! -L $from ]]; then return 0; fi
    if [[ -L $1/Users || -L $from || ! -d $from || -L $2/Users ]]; then aqua_prefix_die "$from is not a folder"; return 1; fi
    rm -rf "$to" && mkdir -p "$2/Users" && cp -a --reflink=auto "$from" "$to" && rm -rf "$to/Library/Caches"
}

aqua_prefix_assemble() {
    local layer=$1 prefix=$2 stamp copy stock before after
    stamp=$(aqua_prefix_stamp "$layer") || return 1
    stock=$aqua_prefix_stock_root/usr/lib/dyld
    before=$(stat -c %y "$stock")
    [[ -s $aqua_prefix_darling/dyld-cache-probe && -s $aqua_prefix_darling/libdyld-cache-probe.dylib && -s $aqua_prefix_darling/iokitd-patched ]] \
        || { aqua_prefix_die "dyld-cache-probe, its libdyld or iokitd-patched is missing in $aqua_prefix_darling"; return 1; }
    aqua_prefix_log "assembling $prefix (layer $layer)"
    copy=$(mktemp -d "$prefix.new-XXXXXX") || return 1
    # The build runs in its own bash so that errexit stays active inside the layer functions.
    if ! bash "${BASH_SOURCE[0]}" build-layer "$layer" "$copy" "$stamp"; then
        aqua_prefix_shutdown "$copy" >/dev/null 2>&1 || true
        aqua_prefix_remove "$copy"
        aqua_prefix_die "could not assemble $prefix"
        return 1
    fi
    after=$(stat -c %y "$stock")
    if [[ $before != "$after" ]]; then
        aqua_prefix_remove "$copy"
        aqua_prefix_die "stock dyld mtime changed during assembly: before=$before after=$after"
        return 1
    fi
    if [[ -e $prefix ]]; then
        # A stale prefix with our stamp.
        if [[ $prefix == "$SUGARPLUM_RUNTIME_PREFIX" ]] && ! aqua_prefix_keep_home "$prefix" "$copy"; then
            aqua_prefix_remove "$copy"
            aqua_prefix_die "could not take the user's folder over from $prefix, which stays as it was"
            return 1
        fi
        # After a power loss the new prefix must not have empty files while the old one is gone.
        if ! sync -f "$copy" || ! mv --exchange -T "$copy" "$prefix"; then
            aqua_prefix_remove "$copy"
            aqua_prefix_die "could not put the new prefix in the place of $prefix, which stays as it was"
            return 1
        fi
        # Now the old one.
        { sync -f "$prefix" && aqua_prefix_remove "$copy"; } || aqua_prefix_log "could not remove all of the old prefix, $copy"
    else
        # Its stamp would say that it is complete.
        sync -f "$copy" || return 1
        mv -T "$copy" "$prefix" || return 1
        rm -rf "$copy.workdir" 2>/dev/null || true
    fi
    aqua_prefix_log "assembled $prefix"
}

# True while a Sugarplum session runs.
aqua_prefix_busy() {
    local pid
    pid=$(cat "$SUGARPLUM_RUNTIME_STATE/session/windowserver.pid" 2>/dev/null) || return 1
    kill -0 "$pid" 2>/dev/null
}

# Prints ok, missing, stale or unstamped and returns 0, 3, 4 or 5.
aqua_prefix_status() {
    local layer=$1 prefix=$2 want
    [[ $prefix == /*/prefix* && ! -L $prefix ]] || { aqua_prefix_die "refusing prefix path $prefix"; return 1; }
    aqua_prefix_inputs "$layer" >/dev/null || { aqua_prefix_die "unknown layer $layer"; return 1; }
    want=$(aqua_prefix_stamp "$layer") || return 1
    if [[ ! -e $prefix ]]; then echo missing; return 3; fi
    if [[ ! -f $prefix/.sugarplum-prefix ]]; then echo unstamped; return 5; fi
    if [[ $(cat "$prefix/.sugarplum-prefix") == "$want" ]]; then echo ok; return 0; fi
    echo stale
    return 4
}

aqua_prefix_ensure_stamp() {
    local layer=$1 prefix=$2 state rc=0
    state=$(aqua_prefix_status "$layer" "$prefix") || rc=$?
    case $state in
        ok) return 0 ;;
        missing) ;;
        unstamped)
            aqua_prefix_die "$prefix has no .sugarplum-prefix stamp, so it was not assembled by prefix.sh; I will not touch it. Move or delete it (stop its darling first) and run again."
            return 1 ;;
        stale)
            if aqua_prefix_busy; then
                aqua_prefix_die "$prefix is stale (assembler or Big Sur inputs changed) but a Sugarplum session is running; log out, then run again."
                return 1
            fi
            aqua_prefix_log "$prefix is stale (assembler or Big Sur inputs changed); rebuilding it beside the old one"
            aqua_prefix_shutdown "$prefix" >/dev/null 2>&1 || true ;;
        *) return "${rc:-1}" ;;
    esac
    aqua_prefix_assemble "$layer" "$prefix"
}

aqua_prefix_ensure() {
    if [[ -n ${aqua_prefix_ensure_hook:-} ]]; then "$aqua_prefix_ensure_hook" "$2"; return; fi
    aqua_prefix_ensure_stamp "$1" "$2" && aqua_prefix_sync_overlays "$1" "$2" && aqua_prefix_skylight_expect "$2"
}

# Run directly: check|ensure LAYER [PREFIX], and build-layer LAYER COPY STAMP (used by aqua_prefix_assemble).
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -Eeuo pipefail
    case ${1:-} in
        build-layer) aqua_prefix_build_layer "$2" "$3" "$4" ;;
        check) aqua_prefix_status "$2" "${3:-$SUGARPLUM_RUNTIME_PREFIX}" || exit $? ;;
        ensure) aqua_prefix_ensure "$2" "${3:-$SUGARPLUM_RUNTIME_PREFIX}" ;;
        *) echo "Usage: $0 check|ensure LAYER [PREFIX] (or source it)" >&2; exit 2 ;;
    esac
fi
