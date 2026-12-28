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
export HOME=$tmp/home work=$tmp/home/sugarplum-work stage=$tmp/home/sugarplum-work/stage
export SUGARPLUM_HARNESS_DARLING_ROOT=$tmp/darling
mkdir -p "$tmp/bin" "$tmp/darling/usr/lib" "$work" "$stage/dist/experiments/big-sur-cache" "$stage/bootstrap" "$work/bootstrap"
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
echo probe > "$stage/dist/experiments/big-sur-cache/dyld-cache-probe"
echo libprobe > "$stage/dist/experiments/big-sur-cache/libdyld-cache-probe.dylib"
echo iokitd > "$stage/iokitd-patched"
echo archive-hash  x > "$work/bootstrap/a.tar.zst.sha256"
b=$stage/bootstrap
mkdir -p "$b/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources" "$b/ui/usr/share/icu" \
    "$b/ui/System/Library/PrivateFrameworks/GenerationalStorage.framework/Versions/A/Resources" \
    "$b/opencl/System/Library/Frameworks/OpenCL.framework/Versions/A/Resources" \
    "$b/overlays/System/Library/CoreServices" "$b/overlays/usr/lib/system"
echo p > "$b/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources/Info.plist"
storage=System/Library/PrivateFrameworks/GenerationalStorage.framework
echo g > "$b/ui/$storage/Versions/A/Resources/Info.plist"
echo icu > "$b/ui/usr/share/icu/icudt66l.dat"
echo runtime > "$b/opencl/System/Library/Frameworks/OpenCL.framework/Versions/A/Resources/runtime.x86_64.bc"
for f in System/Library/CoreServices/SystemVersion.plist usr/lib/libdarling_crash_trace.dylib usr/lib/libsugarplum-layer-readback.dylib \
    usr/lib/libsugarplum-preference-access.dylib usr/lib/libsugarplum-mounted-volumes.dylib usr/lib/libsugarplum-software-opencl.dylib usr/lib/libsugarplum-system-gaps.dylib usr/lib/libaqua-app-metadata-test.dylib usr/lib/system/libsystem_eligibility.dylib; do echo "$f" > "$b/overlays/$f"; done
absent=(System/Library/PrivateFrameworks/Gone.framework/Versions/A/Gone usr/lib/libgone.dylib)
for f in "${absent[@]}"; do mkdir -p "$b/overlays/${f%/*}"; echo 'Not a library on purpose, for the test' > "$b/overlays/$f"; done
echo ui1 > "$b/ui.sig"; echo cl1 > "$b/opencl.sig"; echo ov1 > "$b/overlays.sig"
mkdir -p "$stage"
cp "$here/sugarplum-vm-image.sh" "$stage/"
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
for mode in db icons dock-launch desktop; do
    [[ $(wrapper_choice "$mode") == "dock  finder prefix-apple-$mode 1" ]] || fail "the wrapper on $mode: $(wrapper_choice "$mode")"
done

# The wrapper's own functions for the LaunchServices database.
wrapper=$here/sugarplum-vm-apple-lsd.sh
eval "$(sed -n '/^job=/,/^lsd_job=/p; /^remove_database_job() {/,/^}/p; /^discard_old_database() {/,/^}/p' "$wrapper")"
# A run without the database finds no job of an earlier run with it, and keeps the rest.
db=$tmp/database
mkdir -p "$db/System/Library/LaunchDaemons" "$db/var/log"
touch "$db/$job" "$db/$lsd_job" "$db/var/log/apple-db.stderr" "$db/var/log/other.stderr"
remove_database_job "$db"
[[ $(cd "$db" && find . -type f | LC_ALL=C sort | xargs) == "./$job ./var/log/other.stderr" ]] || fail "what is left without the database: $(cd "$db" && find . -type f)"
remove_database_job "$db" || fail 'a prefix without the job is refused'
grep -qx 'if \[\[ $database == 0 \]\]; then remove_database_job "$prefix"; fi' "$wrapper" || fail 'the wrapper does not remove the job in a run without the database'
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
# It looks at the vault only after the check that no link leads out of the prefix.
order=$(grep -nE '^    (\[\[ .*\$\(realpath -m "\$vault"\) == "\$vault" \]\]|discard_old_database )' "$wrapper" | sed -E 's/^[0-9]+: *([^ ]+).*/\1/' | xargs)
[[ $order == '[[ discard_old_database' ]] || fail "the order of the steps on the vault: $order"
# The check itself, on a prefix as Darling makes it, one with a real var, and two with a link that leads out.
vault_check=$(sed -n '/^    vault=\$prefix\/private\/var\//p; /^    \[\[ \$(realpath -m "\$prefix\/var")/,/exit 1; }$/p' "$wrapper")
vault_accepted() { (prefix=$1; eval "$vault_check") 2>/dev/null; }
links=$(realpath "$tmp")/links
mkdir -p "$links"/{good,real/var,out,inner}/private "$links"/{good,real,inner}/private/var "$links/elsewhere"
ln -s private/var "$links/good/var"; ln -s ../elsewhere "$links/out/var"
ln -s private/var "$links/inner/var"; ln -s ../../../elsewhere "$links/inner/private/var/folders"
vault_accepted "$links/good" || fail 'the vault of a normal prefix is refused'
for bad in real out inner; do if vault_accepted "$links/$bad"; then fail "the vault is accepted: $bad"; fi; done

# Big Sur's filecoordinationd, as the wrapper installs it for every mode: the job starts the daemon's own wrapper, which has the
# environment of launchservicesd's but not its library, and the log of an earlier run is gone.
# shellcheck disable=SC2034,SC2154 # the eval'd lines use the first and set the rest
check_coordination() {
    local prefix=$tmp/coordination stage=$tmp/coordination-stage wrapper_file=$wrapper wrapper=/usr/local/libexec/apple-launchservicesd.sh
    local job coordination_job coordination_errlog coordination_wrapper
    eval "$(sed -n '/^job=/p; /^coordination_job=/p' "$wrapper_file")"
    mkdir -p "$stage/apple-lsd" "$prefix/${job%/*}" "$prefix/usr/local/libexec" "$prefix/var/log"
    echo daemon > "$stage/apple-lsd/filecoordinationd"
    echo shim > "$stage/apple-lsd/libapple-filecoordination-shim.dylib"
    python3 -I - "$stage/apple-lsd/com.apple.FileCoordination.plist" <<'PY'
import plistlib, sys
job = {"Label": "com.apple.FileCoordination", "Program": "/usr/sbin/filecoordinationd", "EnablePressuredExit": True,
       "MachServices": {"com.apple.FileCoordination": True, "com.apple.ProgressReporting": True}}
plistlib.dump(job, open(sys.argv[1], "wb"))
PY
    printf '%s\n' 'export A=1' 'export DYLD_INSERT_LIBRARIES=/t.dylib:/l/libapple-lsd-shim.dylib' 'exec /launchservicesd' > "$prefix$wrapper"
    echo old > "$prefix/var/log/apple-filecoordination.stderr"
    eval "$(sed -n '/^coordination_errlog=/,/^chmod 644 .*coordination_job"$/p' "$wrapper_file")"
    [[ $(cat "$prefix/usr/local/libexec/apple-filecoordination.sh") == $'export A=1\nexport DYLD_INSERT_LIBRARIES=/t.dylib:/l/libapple-filecoordination-shim.dylib\nexec /usr/sbin/filecoordinationd' ]] \
        || fail "filecoordinationd's wrapper: $(cat "$prefix/usr/local/libexec/apple-filecoordination.sh")"
    [[ $(cat "$prefix/usr/sbin/filecoordinationd") == daemon && $(cat "$prefix/usr/local/libexec/libapple-filecoordination-shim.dylib") == shim ]] || fail 'filecoordinationd or its shim is not installed'
    [[ ! -e $prefix/var/log/apple-filecoordination.stderr ]] || fail 'the log of an earlier filecoordinationd is still there'
    python3 -I - "$prefix/$coordination_job" <<'PY' || fail "filecoordinationd's job"
import plistlib, sys
log = "/var/log/apple-filecoordination.stderr"
want = {"Label": "com.apple.FileCoordination", "ProgramArguments": ["/bin/bash", "/usr/local/libexec/apple-filecoordination.sh"],
        "EnablePressuredExit": True, "MachServices": {"com.apple.FileCoordination": True}, "StandardOutPath": log, "StandardErrorPath": log}
job = plistlib.load(open(sys.argv[1], "rb"))
sys.exit(None if job == want else repr(job))
PY
}
check_coordination
# Every mode gets it: it is installed before the wrapper leaves for the session.
[[ $(grep -nE '^coordination_errlog=|^if \[\[ \$runner == session \]\]; then exit 0; fi$' "$wrapper" | sed 's/^[0-9]*://; s/[= ].*//' | xargs) == 'coordination_errlog if' ]] \
    || fail 'the session does not get filecoordinationd'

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
    cmp -s "$b/overlays/usr/lib/$f.dylib" "$prefix/usr/lib/$f.dylib" || fail "the base layer lacks $f"
done
for f in "${absent[@]}"; do cmp -s "$b/overlays/$f" "$prefix/$f" || fail "$f does not look absent in the base layer"; done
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
echo new-tracer > "$b/overlays/$tracer"
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(cat "$prefix/$tracer") == new-tracer && -f $prefix/var-log-marker && $(stat -c %i "$prefix") == "$dirino" \
    && $(stat -c %i "$prefix/.sugarplum-prefix") == "$inode" && $(aqua_prefix_status base "$prefix") == ok ]] || fail 'overlay change rebuilt the prefix or was not refreshed'
for f in "$prefix/usr/lib"/*.new.*; do [[ ! -e $f ]] || fail 'temporary overlay file left'; done
mkdir -p "$work/session"; sleep 30 & spid=$!; echo "$spid" > "$work/session/windowserver.pid"
echo busy-tracer > "$b/overlays/$tracer"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'refreshed an overlay while a session runs'; fi
[[ $(cat "$prefix/$tracer") == new-tracer ]] || fail 'refused refresh changed the file'
kill "$spid"; rm -f "$work/session/windowserver.pid"
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(cat "$prefix/$tracer") == busy-tracer ]] || fail 'overlay refresh after the session'
# A library that no longer has to look absent: its file must go.
mv "$b/overlays/${absent[1]}" "$tmp/no-longer-absent"
[[ $(aqua_prefix_status base "$prefix" || true) == stale ]] || fail 'a shorter list of absent libraries leaves the prefix current'
echo ui2 > "$b/ui.sig"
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

echo cl2 > "$b/opencl.sig"
[[ $(aqua_prefix_status base "$prefix" || true) == stale ]] || fail 'other OpenCL files leave the prefix current'
rm "$b/opencl.sig"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'a prefix without staged OpenCL files was accepted'; fi
echo cl1 > "$b/opencl.sig"

echo ui3 > "$b/ui.sig"; rm "$prefix/.sugarplum-prefix"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'touched an unstamped prefix'; fi
[[ $(aqua_prefix_status base "$prefix" || true) == unstamped ]] || fail 'unstamped status'
rm -rf "$prefix"
# Resources from before GenerationalStorage was among them.
mv "$b/ui/$storage" "$tmp/storage"
if out=$(aqua_prefix_ensure base "$prefix" 2>&1); then fail 'a prefix without GenerationalStorage was accepted'; fi
[[ $out == *'no GenerationalStorage.framework; run harness/vm/vm-bootstrap.sh'* && ! -e $prefix ]] || fail "without GenerationalStorage: $out"
mv "$tmp/storage" "$b/ui/$storage"
echo wrong > "$b/overlays/usr/lib/libdarling_crash_trace.dylib"
chmod 000 "$b/overlays/usr/lib/libdarling_crash_trace.dylib"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'a failed assembly was accepted'; fi
chmod 644 "$b/overlays/usr/lib/libdarling_crash_trace.dylib"
[[ ! -e $prefix && -z $(ls -d "$work"/prefix-test.* 2>/dev/null) ]] || fail 'failed assembly left files'
finder_overlays=$(aqua_prefix_overlays finder | cut -d'|' -f2 | xargs)
[[ $finder_overlays == "$(aqua_prefix_overlays base | cut -d'|' -f2 | xargs)" ]] || fail "the overlays of the finder layer: $finder_overlays"
# Not grep -q, which stops reading at the match and so fails the pipeline.
aqua_prefix_overlays finder | grep '/finder-overlay/libsystem_eligibility.dylib|usr/lib/system/libsystem_eligibility.dylib|' > /dev/null || fail 'the finder layer lacks the Finder variant of libsystem_eligibility'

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
