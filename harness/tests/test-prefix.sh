#!/usr/bin/env bash
# Offline checks (any host with GNU coreutils) of sugarplum-vm-prefix.sh with a fake darling: the base layer is
# assembled from fake inputs, a second ensure leaves it untouched, a changed input or assembler version rebuilds and
# swaps it (old one removed, no temporary leftovers), a running session or a missing stamp refuses the swap, framework
# links appear, no prefix keeps a file at SkyLight's path, and the stock dyld mtime check holds. The finder layer needs Apple's Finder bytes, so only its overlay
# list is covered.
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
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
echo iokitd > "$stage/iokitd-patched"
echo archive-hash  x > "$work/bootstrap/a.tar.zst.sha256"
b=$stage/bootstrap
mkdir -p "$b/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources" "$b/ui/usr/share/icu" \
    "$b/overlays/System/Library/CoreServices" "$b/overlays/usr/lib/system"
echo p > "$b/ui/System/Library/Frameworks/AppKit.framework/Versions/C/Resources/Info.plist"
echo icu > "$b/ui/usr/share/icu/icudt66l.dat"
for f in System/Library/CoreServices/SystemVersion.plist usr/lib/libdarling_crash_trace.dylib usr/lib/libsugarplum-layer-readback.dylib \
    usr/lib/libsugarplum-preference-access.dylib usr/lib/libsugarplum-mounted-volumes.dylib usr/lib/libaqua-app-metadata-test.dylib usr/lib/system/libsystem_eligibility.dylib; do echo "$f" > "$b/overlays/$f"; done
echo ui1 > "$b/ui.sig"; echo ov1 > "$b/overlays.sig"
# shellcheck source=harness/tests/sugarplum-vm-prefix.sh
source "$here/sugarplum-vm-prefix.sh"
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
for mode in paired calculator layout-de textedit-windows; do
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
order=$(grep -nE '^    (\[\[ \$\(realpath -m "\$vault"\) == "\$vault" \]\]|discard_old_database )' "$wrapper" | sed -E 's/^[0-9]+: *([^ ]+).*/\1/' | xargs)
[[ $order == '[[ discard_old_database' ]] || fail "the order of the steps on the vault: $order"

[[ $(aqua_prefix_status base "$prefix" || true) == missing ]] || fail 'status of a missing prefix'
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ $(aqua_prefix_status base "$prefix") == ok ]] || fail 'status after assembly'
fw=$prefix/System/Library/Frameworks/AppKit.framework
[[ -L $fw/Versions/Current && $(readlink "$fw/Versions/Current") == C && $(readlink "$fw/Resources") == Versions/Current/Resources ]] || fail 'framework links'
[[ -x $prefix/usr/lib/dyld && -x $prefix/usr/sbin/iokitd && -s $prefix/usr/share/icu/icudt66l.dat ]] || fail 'base layer files'
for f in libsugarplum-layer-readback libsugarplum-preference-access libsugarplum-mounted-volumes libdarling_crash_trace libaqua-app-metadata-test system/libsystem_eligibility; do
    cmp -s "$b/overlays/usr/lib/$f.dylib" "$prefix/usr/lib/$f.dylib" || fail "the base layer lacks $f"
done
[[ ! -e $prefix/$sky ]] || fail 'the base layer has something at the path of SkyLight'
[[ $(cat "$prefix/usr/lib/dyld") == probe ]] || fail 'dyld probe installed as usr/lib/dyld'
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
echo ui2 > "$b/ui.sig"
mkdir -p "$work/session"; sleep 30 & spid=$!; echo "$spid" > "$work/session/windowserver.pid"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'rebuilt while a session runs'; fi
[[ -f $prefix/var-log-marker ]] || fail 'refused rebuild changed the prefix'
kill "$spid"; rm -f "$work/session/windowserver.pid"
aqua_prefix_ensure base "$prefix" 2>/dev/null
[[ ! -e $prefix/var-log-marker && $(aqua_prefix_status base "$prefix") == ok ]] || fail 'stale prefix was not swapped'
[[ -z $(ls -d "$work"/prefix-test.* 2>/dev/null) ]] || fail 'temporary directories left behind'

echo ui3 > "$b/ui.sig"; rm "$prefix/.sugarplum-prefix"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'touched an unstamped prefix'; fi
[[ $(aqua_prefix_status base "$prefix" || true) == unstamped ]] || fail 'unstamped status'
rm -rf "$prefix"
echo wrong > "$b/overlays/usr/lib/libdarling_crash_trace.dylib"
chmod 000 "$b/overlays/usr/lib/libdarling_crash_trace.dylib"
if aqua_prefix_ensure base "$prefix" 2>/dev/null; then fail 'a failed assembly was accepted'; fi
chmod 644 "$b/overlays/usr/lib/libdarling_crash_trace.dylib"
[[ ! -e $prefix && -z $(ls -d "$work"/prefix-test.* 2>/dev/null) ]] || fail 'failed assembly left files'
finder_overlays=$(aqua_prefix_overlays finder | cut -d'|' -f2 | xargs)
[[ $finder_overlays == "$(aqua_prefix_overlays base | cut -d'|' -f2 | xargs)" ]] || fail "the overlays of the finder layer: $finder_overlays"
aqua_prefix_overlays finder | grep -q '/finder-overlay/libsystem_eligibility.dylib|usr/lib/system/libsystem_eligibility.dylib|' || fail 'the finder layer lacks the Finder variant of libsystem_eligibility'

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
echo 'prefix assembler tests passed'
