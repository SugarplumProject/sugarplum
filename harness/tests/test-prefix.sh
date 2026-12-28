#!/usr/bin/env bash
# Offline checks (any host with GNU coreutils) of runtime/prefix.sh with a fake darling: the base layer is
# assembled from fake inputs, a second ensure leaves it untouched, a changed input or assembler version rebuilds and
# swaps it (old one removed, no temporary leftovers), a running session or a missing stamp refuses the swap, framework
# links appear, no prefix keeps a file at SkyLight's path, and the stock dyld mtime check holds. The finder layer needs Apple's Finder bytes, so only its overlay
# list is covered. Also how the OpenCL files are chosen from the installer and prepared for the prefixes (the second on macOS).
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
runtime=$(cd "$here/../../runtime" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
work=$tmp/home/state payload=$tmp/payload apple=$tmp/apple
export HOME=$tmp/home SUGARPLUM_RUNTIME_DARLING_ROOT=$tmp/darling SUGARPLUM_RUNTIME_STATE=$work SUGARPLUM_RUNTIME_PAYLOAD=$payload SUGARPLUM_RUNTIME_APPLE=$apple
mkdir -p "$tmp/bin" "$tmp/darling/usr/lib" "$work" "$payload/darling"
echo stock > "$tmp/darling/usr/lib/dyld"
sky=System/Library/PrivateFrameworks/SkyLight.framework/Versions/A
mkdir -p "$tmp/darling/$sky"
echo darling-stock-skylight > "$tmp/darling/$sky/SkyLight"
cat > "$tmp/bin/darling" <<'SH'
#!/bin/sh
case $1 in
    shell)
        a=$DPREFIX/System/Library/Security/Certificates.bundle/Contents/Resources
        mkdir -p "$a" "$DPREFIX/Library/Keychains"
        echo x > "$a/certsIndex.data"; echo x > "$a/certsTable.data"; echo x > "$DPREFIX/Library/Keychains/System.keychain" ;;
esac
exit 0
SH
chmod +x "$tmp/bin/darling"
export PATH=$tmp/bin:$PATH
echo probe > "$payload/darling/dyld-cache-probe"
echo libprobe > "$payload/darling/libdyld-cache-probe.dylib"
echo iokitd > "$payload/darling/iokitd-patched"
echo archive-hash  x > "$payload/darling-archive.sha256"
o=$payload/overlays
mkdir -p "$apple/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources" "$apple/ui/usr/share/icu" \
    "$apple/ui/System/Library/PrivateFrameworks/GenerationalStorage.framework/Versions/A/Resources" \
    "$apple/opencl/System/Library/Frameworks/OpenCL.framework/Versions/A/Resources" \
    "$o/System/Library/CoreServices" "$o/usr/lib/system"
echo p > "$apple/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources/Info.plist"
storage=System/Library/PrivateFrameworks/GenerationalStorage.framework
echo g > "$apple/ui/$storage/Versions/A/Resources/Info.plist"
echo icu > "$apple/ui/usr/share/icu/icudt66l.dat"
echo runtime > "$apple/opencl/System/Library/Frameworks/OpenCL.framework/Versions/A/Resources/runtime.x86_64.bc"
for f in System/Library/CoreServices/SystemVersion.plist usr/lib/libdarling_crash_trace.dylib usr/lib/libsugarplum-layer-readback.dylib \
    usr/lib/libsugarplum-preference-access.dylib usr/lib/libsugarplum-mounted-volumes.dylib usr/lib/libsugarplum-software-opencl.dylib usr/lib/libsugarplum-system-gaps.dylib usr/lib/libaqua-app-metadata-test.dylib usr/lib/system/libsystem_eligibility.dylib; do echo "$f" > "$o/$f"; done
absent=(System/Library/PrivateFrameworks/Gone.framework/Versions/A/Gone usr/lib/libgone.dylib)
for f in "${absent[@]}"; do mkdir -p "$o/${f%/*}"; echo 'Not a library on purpose, for the test' > "$o/$f"; done
echo ui1 > "$apple/ui.sig"; echo cl1 > "$apple/opencl.sig"
# shellcheck source=runtime/prefix.sh
source "$runtime/prefix.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
prefix=$work/prefix-test

# The wrapper must prepare the prefix the runner uses.
# What the wrapper chooses for its argument and SUGARPLUM_HARNESS_MODE, from its own lines: runner, mode, layer, prefix and whether it
# runs lsd for the LaunchServices database (1 or 0).
# shellcheck disable=SC2034,SC2154 # the eval'd lines read the mode and set the rest
wrapper_choice() {
    (
        SUGARPLUM_HARNESS_MODE=${2:-}
        set -- ${1:+"$1"}
        eval "$(sed -n '/^prefix=/,/^esac/p' "$here/sugarplum-vm-apple-lsd.sh")"
        echo "$runner $SUGARPLUM_HARNESS_MODE $layer ${prefix#"$work"/} $database"
    )
}
# The runner's own choice, from its lines: layer and prefix.
# shellcheck disable=SC2034,SC2154 # the same
runner_choice() {
    (
        mode=$1
        unset DPREFIX
        eval "$(sed -n '/^case \$mode in/,/^export DPREFIX=/p' "$here/sugarplum-vm-native-events.sh")"
        echo "$(sed -n 's/^aqua_prefix_ensure \([a-z]*\) "$DPREFIX"$/\1/p' "$here/sugarplum-vm-native-events.sh") ${DPREFIX#"$work"/}"
    )
}
for mode in paired calculator layout-de textedit-windows scroll; do
    # The open panel of textedit-windows needs the database. The other modes run without it.
    want="native-events $mode finder prefix-apple-skylight 0"
    if [[ $mode == textedit-windows ]]; then want=${want%0}1; fi
    [[ $(wrapper_choice native-events "$mode") == "$want" ]] || fail "the wrapper on $mode: $(wrapper_choice native-events "$mode")"
    [[ $(wrapper_choice '' "$mode") == "$want" ]] || fail "the wrapper without an argument on $mode: $(wrapper_choice '' "$mode")"
    [[ $(wrapper_choice "$mode") == "$want" ]] || fail "the wrapper with the argument $mode: $(wrapper_choice "$mode")"
    [[ $(runner_choice "$mode") == 'finder prefix-apple-skylight' ]] || fail "the runner on $mode: $(runner_choice "$mode")"
done
for mode in paired-mixed calculator-apple-skylight; do
    if (runner_choice "$mode") > /dev/null 2>&1; then fail "the runner still has the mode $mode"; fi
done
[[ $(wrapper_choice session) == 'session  base prefix-apple-session 0' ]] || fail "the wrapper on session: $(wrapper_choice session)"
[[ $(wrapper_choice finder) == 'finder  finder prefix-apple-lsd-finder 0' ]] || fail "the wrapper on finder: $(wrapper_choice finder)"
[[ $(wrapper_choice lifecycle) == 'dock  finder prefix-apple-lsd-finder 0' ]] || fail "the wrapper on lifecycle: $(wrapper_choice lifecycle)"
# The mode is only that of the native runner.
[[ $(wrapper_choice menus textedit-windows) == *' prefix-apple-lsd-finder 0' ]] || fail "the wrapper on menus: $(wrapper_choice menus textedit-windows)"
for mode in db icons dock-launch; do
    [[ $(wrapper_choice "$mode") == "dock  finder prefix-apple-$mode 1" ]] || fail "the wrapper on $mode: $(wrapper_choice "$mode")"
done

if (wrapper_choice desktop) > /dev/null 2>&1; then fail "the wrapper still prepares the session's prefix"; fi

# What runtime/daemons.sh does about the LaunchServices database. test-runtime.sh has the rest of that script.
# shellcheck source=runtime/daemons.sh
source "$runtime/daemons.sh"
# A run without the database finds no job of an earlier run with it, and keeps the rest.
db=$tmp/database
mkdir -p "$db/System/Library/LaunchDaemons" "$db/var/log"
touch "$db/$launchservicesd_job" "$db/$lsd_job" "$db/var/log/apple-db.stderr" "$db/var/log/other.stderr"
remove_database_job "$db"
[[ $(cd "$db" && find . -type f | LC_ALL=C sort | xargs) == "./$launchservicesd_job ./var/log/other.stderr" ]] || fail "what is left without the database: $(cd "$db" && find . -type f)"
remove_database_job "$db" || fail 'a prefix without the job is refused'
# A database is kept until the shim or CoreTypes changes, and one of unknown origin is not. Nothing else is deleted.
vault=$db/0/com.apple.LaunchServices.dv
store=$vault/com.apple.LaunchServices-2549-v2.csstore
mkdir -p "$vault"
echo shim1 > "$db/shim"; echo info1 > "$db/info"
echo keep | tee "$vault/other.csstore" "$vault/com.apple.LaunchServices-notes.txt" "$db/0/com.apple.LaunchServices-1.csstore" > /dev/null
renewed() { # yes or no: whether a database that is there now is discarded
    touch "$store" "$vault/com.apple.LaunchServices-2549-v2(1~).csstore"
    discard_old_database "$vault" "$db/shim" "$db/info" > /dev/null
    if [[ -e $store || -e "$vault/com.apple.LaunchServices-2549-v2(1~).csstore" ]]; then echo no; else echo yes; fi
}
[[ $(renewed) == yes ]] || fail 'a database without a record of its inputs is kept'
[[ $(renewed) == no ]] || fail 'a database with the same inputs is discarded'
echo shim2 > "$db/shim"
[[ $(renewed) == yes && $(renewed) == no ]] || fail 'another shim does not discard the database once'
echo info2 > "$db/info"
[[ $(renewed) == yes && $(renewed) == no ]] || fail 'another CoreTypes does not discard the database once'
[[ $(ls "$vault" | grep -c -e '^other.csstore$' -e '^com.apple.LaunchServices-notes.txt$') == 2 && -s $db/0/com.apple.LaunchServices-1.csstore ]] || fail 'more than the database was deleted'
[[ $(ls "$vault" | wc -l) -eq 4 ]] || fail 'the record of the inputs is in the vault'
if (rm "$db/info"; discard_old_database "$vault" "$db/shim" "$db/info") > /dev/null 2>&1; then fail 'a missing CoreTypes is accepted'; fi
[[ -e $store ]] || fail 'a missing CoreTypes discards the database'

[[ $(aqua_prefix_status base "$prefix" || true) == missing ]] || fail 'status of a missing prefix'
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(aqua_prefix_status base "$prefix") == ok ]] || fail 'status after assembly'
fw=$prefix/System/Library/Frameworks/AppKit.framework
[[ -L $fw/Versions/Current && $(readlink "$fw/Versions/Current") == C && $(readlink "$fw/Resources") == Versions/Current/Resources ]] || fail 'framework links'
[[ -x $prefix/usr/lib/dyld && -x $prefix/usr/sbin/iokitd && -s $prefix/usr/share/icu/icudt66l.dat \
    && -s $prefix/System/Library/Frameworks/OpenCL.framework/Resources/runtime.x86_64.bc ]] || fail 'base layer files'
[[ -s $prefix/$storage/Resources/Info.plist ]] || fail 'the base layer lacks GenerationalStorage'
[[ $(aqua_prefix_inputs finder | tr ' ' '\n' | grep -cx opencl) == 1 ]] || fail 'the finder layer is not built again for other OpenCL files'
for f in libsugarplum-layer-readback libsugarplum-preference-access libsugarplum-mounted-volumes libsugarplum-software-opencl libsugarplum-system-gaps libdarling_crash_trace libaqua-app-metadata-test system/libsystem_eligibility; do
    cmp -s "$o/usr/lib/$f.dylib" "$prefix/usr/lib/$f.dylib" || fail "the base layer lacks $f"
done
for f in "${absent[@]}"; do cmp -s "$o/$f" "$prefix/$f" || fail "$f does not look absent in the base layer"; done
[[ ! -e $prefix/$sky ]] || fail 'the base layer has something at the path of SkyLight'
[[ $(cat "$prefix/usr/lib/dyld") == probe ]] || fail 'dyld probe installed as usr/lib/dyld'
[[ $(cat "$prefix/usr/lib/system/libdyld.dylib") == libprobe ]] || fail 'the libdyld of the probe is not installed'
echo runtime-state > "$prefix/var-log-marker"
inode=$(stat -c %i "$prefix/.sugarplum-prefix")
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(stat -c %i "$prefix/.sugarplum-prefix") == "$inode" && -f $prefix/var-log-marker ]] || fail 'a current prefix was touched'

# An overlay change refreshes that file without rebuilding the prefix; a stamped input change rebuilds it.
tracer=usr/lib/libdarling_crash_trace.dylib
dirino=$(stat -c %i "$prefix")
echo new-tracer > "$o/$tracer"
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(cat "$prefix/$tracer") == new-tracer && -f $prefix/var-log-marker && $(stat -c %i "$prefix") == "$dirino" \
    && $(stat -c %i "$prefix/.sugarplum-prefix") == "$inode" && $(aqua_prefix_status base "$prefix") == ok ]] || fail 'overlay change rebuilt the prefix or was not refreshed'
for f in "$prefix/usr/lib"/*.new.*; do [[ ! -e $f ]] || fail 'temporary overlay file left'; done
mkdir -p "$work/session"; sleep 30 & spid=$!; echo "$spid" > "$work/session/windowserver.pid"
echo busy-tracer > "$o/$tracer"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'refreshed an overlay while a session runs'; fi
[[ $(cat "$prefix/$tracer") == new-tracer ]] || fail 'refused refresh changed the file'
kill "$spid"; rm -f "$work/session/windowserver.pid"
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(cat "$prefix/$tracer") == busy-tracer ]] || fail 'overlay refresh after the session'
# A library that no longer has to look absent: its file must go.
mv "$o/${absent[1]}" "$tmp/no-longer-absent"
[[ $(aqua_prefix_status base "$prefix" || true) == stale ]] || fail 'a shorter list of absent libraries leaves the prefix current'
echo ui2 > "$apple/ui.sig"
mkdir -p "$work/session"; sleep 30 & spid=$!; echo "$spid" > "$work/session/windowserver.pid"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'rebuilt while a session runs'; fi
[[ -f $prefix/var-log-marker ]] || fail 'refused rebuild changed the prefix'
kill "$spid"; rm -f "$work/session/windowserver.pid"
# Older versions of an open document, as an app that was stopped leaves them.
mkdir -p "$prefix/versions.genstore/staging"; touch "$prefix/versions.genstore/old.rtf"; chmod 500 "$prefix/versions.genstore"
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ ! -e $prefix/var-log-marker && $(aqua_prefix_status base "$prefix") == ok ]] || fail 'stale prefix was not swapped'
[[ ! -e $prefix/${absent[1]} && -e $prefix/${absent[0]} ]] || fail 'a library that no longer has to look absent is still hidden'
[[ -z $(ls -d "$work"/prefix-test.* 2>/dev/null) ]] || fail 'temporary directories left behind'

echo other-archive x > "$payload/darling-archive.sha256"
[[ $(aqua_prefix_status base "$prefix" || true) == stale ]] || fail 'another Darling archive leaves the prefix current'
echo archive-hash x > "$payload/darling-archive.sha256"
[[ $(aqua_prefix_status base "$prefix") == ok ]] || fail 'the first Darling archive is not taken back'
echo cl2 > "$apple/opencl.sig"
[[ $(aqua_prefix_status base "$prefix" || true) == stale ]] || fail 'other OpenCL files leave the prefix current'
rm "$apple/opencl.sig"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'a prefix without staged OpenCL files was accepted'; fi
echo cl1 > "$apple/opencl.sig"

echo ui3 > "$apple/ui.sig"; rm "$prefix/.sugarplum-prefix"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'touched an unstamped prefix'; fi
[[ $(aqua_prefix_status base "$prefix" || true) == unstamped ]] || fail 'unstamped status'
rm -rf "$prefix"
# Resources from before GenerationalStorage was among them.
mv "$apple/ui/$storage" "$tmp/storage"
if out=$(aqua_prefix_ensure base "$prefix" 2>&1); then fail 'a prefix without GenerationalStorage was accepted'; fi
[[ $out == *'have no GenerationalStorage.framework'* && ! -e $prefix ]] || fail "without GenerationalStorage: $out"
mv "$tmp/storage" "$apple/ui/$storage"
echo wrong > "$o/usr/lib/libdarling_crash_trace.dylib"
chmod 000 "$o/usr/lib/libdarling_crash_trace.dylib"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'a failed assembly was accepted'; fi
chmod 644 "$o/usr/lib/libdarling_crash_trace.dylib"
[[ ! -e $prefix && -z $(ls -d "$work"/prefix-test.* 2>/dev/null) ]] || fail 'failed assembly left files'
finder_overlays=$(aqua_prefix_overlays finder | cut -d'|' -f2 | xargs)
[[ $finder_overlays == "$(aqua_prefix_overlays base | cut -d'|' -f2 | xargs)" ]] || fail "the overlays of the finder layer: $finder_overlays"
# Not grep -q, which stops reading at the match and so fails the pipeline.
aqua_prefix_overlays finder | grep '/finder-overlay/libsystem_eligibility.dylib|usr/lib/system/libsystem_eligibility.dylib|' > /dev/null || fail 'the finder layer lacks the Finder variant of libsystem_eligibility'

# A caller's hook stands in for all of it, and its failure counts.
other_system() { echo "hook $*"; [[ $1 != */bad ]]; }
[[ $(aqua_prefix_ensure_hook=other_system; aqua_prefix_ensure base /p/one) == 'hook /p/one' ]] || fail 'the hook is not called with the prefix'
if (aqua_prefix_ensure_hook=other_system; aqua_prefix_ensure base /p/bad) > /dev/null; then fail 'a hook that fails passes'; fi
# Only an absolute path to a folder with a name for a prefix is one.
ln -s "$prefix" "$work/prefix-link"
for bad in prefix-relative /etc "$work/session" "$work/prefix-link"; do
    if out=$(aqua_prefix_ensure base "$bad" 2>&1) || [[ $out != *'refusing prefix path'* ]]; then fail "the path $bad: $out"; fi
done

# A prefix of version 2 has two files at SkyLight's path, and its layer can have a name that is gone. It is built again
# without them, not refreshed.
old=$work/prefix-old
for layer in base apple-skylight; do
    rm -rf "$old"
    aqua_prefix_ensure base "$old" 2>/dev/null
    mkdir -p "$old/$sky"
    echo old | tee "$old/$sky/SkyLight" > "$old/$sky/SkyLightStock"
    sed -i.bak "s/^layer=.*/layer=$layer version=2/" "$old/.sugarplum-prefix"
    aqua_prefix_ensure base "$old" 2>/dev/null || fail "a prefix of version 2 with the layer $layer is not built again"
    [[ ! -e $old/$sky && -s $old/$tracer && $(aqua_prefix_status base "$old") == ok ]] || fail "a prefix of version 2 with the layer $layer kept its files"
done
# In a current one such a file is an error, and so is a Darling without its stock SkyLight.
mkdir -p "$old/$sky"
echo other > "$old/$sky/SkyLight"
if aqua_prefix_ensure base "$old" 2>/dev/null; then fail "a prefix with a file at the path of SkyLight passed"; fi
rm -r "${old:?}/$sky"
aqua_prefix_ensure base "$old" 2>/dev/null || fail 'a good prefix does not pass'
rm "$tmp/darling/$sky/SkyLight"
if aqua_prefix_ensure base "$old" 2>/dev/null; then fail "a Darling without its stock SkyLight passed"; fi

# The folders of the frameworks: what is on disk beside the cache, without the daemons in Support.
eval "$(sed -n '/^framework_pattern() {/,/^}/p' "$here/../tools/extract-bootstrap-media.sh")"
wanted=("$storage"/{Resources,Versions/Current,Versions/A/Resources/Info.plist})
got=$(printf '%s\n' "${wanted[@]}" "$storage"/Versions/A/{Support/revisiond,_CodeSignature/CodeResources} | grep -E "$(framework_pattern)")
[[ $got == "$(printf '%s\n' "${wanted[@]}")" ]] || fail "the files of GenerationalStorage: $got"

# What the installer's OpenCL files are chosen with, on paths as ipsw lists them. The files of the CPU and the frameworks' links:
eval "$(sed -n '/^opencl_pattern() {/,/^}/p' "$here/../tools/extract-bootstrap-media.sh")"
cl=System/Library/Frameworks/OpenCL.framework gl=System/Library/Frameworks/OpenGL.framework
wanted=("$cl"/{Libraries,Resources,Versions/Current} "$gl"/{Libraries,Resources,Versions/Current}
    "$cl"/Versions/A/Libraries/{ImageFormats/float_i,ImageFormats/unorm8_bgra,libCLVMCPUPlugin,Vectorizer}.dylib
    "$cl"/Versions/A/Resources/{Info.plist,version.plist,cl_kernel.x86_64.pch,cl_kernel.x86_64.fmath.pch,runtime.x86_64.bc}
    "$cl"/Versions/A/lib/clang/3.2/include/cl_kernel{,_shared}.h
    "$gl"/Versions/A/{Resources/cvmsConfig.plist,Libraries/3425AMD/libCoreVMClient.mono.dylib})
unwanted=("$cl"/Versions/A/Libraries/{openclc,AMDil.dylib,libCLVMAMDilPlugin.dylib,libCLVMIGCPlugin.dylib,NVPTX.dylib}
    "$cl"/Versions/A/Resources/{cl_kernel.i386.pch,cl_kernel.amd64.pch,runtime.arm64.bc,runtime.igil64.bc,BridgeSupport/OpenCL.bridgesupport}
    "$cl"/Versions/A/{OpenCL,_CodeSignature/CodeResources} "$gl"/Versions/A/Libraries/{CVMServer,3600/libCoreVMClient.mono.dylib,3425AMD/CVMCompiler}
    "$gl"/Versions/A/Resources/Info.plist System/Library/LaunchDaemons/com.apple.cvmsServ.plist "Other/$cl/Libraries")
chosen=$(printf '%s\n' "${wanted[@]}" "${unwanted[@]}" | grep -E "$(opencl_pattern)")
[[ $chosen == "$(printf '%s\n' "${wanted[@]}")" ]] || fail "the OpenCL files are chosen wrongly: $(diff <(printf '%s\n' "${wanted[@]}") - <<< "$chosen")"

# OpenGL's client without a daemon goes where the framework opens it, and links the LLVM that OpenCL uses.
clt=/Library/Developer/CommandLineTools/usr/bin
if [[ -x $clt/install_name_tool ]]; then
    prepared() { # MEDIA TREE: in a shell of its own, because die ends it
        bash -c 'set -Eeuo pipefail; here=$1 root=$1; die() { echo "$*" >&2; exit 1; }; . "$1/../vm/vm-trees.sh"; prepare_opencl "$2" "$3"' _ "$here" "$@" 2>/dev/null
    }
    libraries=$gl/Versions/A/Libraries media=$tmp/media
    client_linking() { # LIBRARY: a client that links an LLVM with this install name
        rm -rf "$media" "$tmp/tree"
        mkdir -p "$media/$libraries/3425AMD"
        echo 'int llvm(void) { return 0; }' > "$tmp/llvm.c"
        echo 'int llvm(void); int client(void) { return llvm(); }' > "$tmp/client.c"
        local cc=("$clt/clang" -arch x86_64 -mmacosx-version-min=11.0 -isysroot "$clt/../../SDKs/MacOSX.sdk" -dynamiclib)
        "${cc[@]}" -install_name "$1" -o "$tmp/llvm.dylib" "$tmp/llvm.c"
        "${cc[@]}" -o "$media/$libraries/3425AMD/libCoreVMClient.mono.dylib" "$tmp/client.c" "$tmp/llvm.dylib"
    }
    client_linking "/$libraries/3425AMD/libLLVMContainer.dylib"
    before=$(sha256sum < "$media/$libraries/3425AMD/libCoreVMClient.mono.dylib")
    prepared "$media" "$tmp/tree" || fail 'the OpenCL files were not prepared'
    links=$("$clt/otool" -L "$tmp/tree/$libraries/libCoreVMClient.mono.dylib")
    [[ $links == *"/$libraries/libLLVMContainer.dylib "* && $links != *3425AMD/libLLVMContainer* ]] || fail "the client links: $links"
    [[ ! -e $tmp/tree/$libraries/3425AMD ]] || fail 'the folder that the client came from is left'
    [[ $(sha256sum < "$media/$libraries/3425AMD/libCoreVMClient.mono.dylib") == "$before" ]] || fail 'the extracted client was changed'
    client_linking "/$libraries/3600/libLLVMContainer.dylib"
    if prepared "$media" "$tmp/tree"; then fail 'a client that links another LLVM was accepted'; fi
    rm -r "$media" "$tmp/tree"
    mkdir -p "$media/$libraries/3425AMD"
    if prepared "$media" "$tmp/tree"; then fail 'OpenCL files without the client were accepted'; fi
fi
echo 'prefix assembler tests passed'
