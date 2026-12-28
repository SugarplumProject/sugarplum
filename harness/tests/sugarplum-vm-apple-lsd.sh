#!/usr/bin/env bash
# Configure Apple's process manager and file coordination daemon for native events, SDDM, Finder and Dock.
# just vm-test and just vm-stage stage the daemons, RunningBoard and the shims.
# The session case prepares its prefix without starting a second compositor.
# shellcheck disable=SC2154 # os_log_env comes from sugarplum-vm-os-log.sh
set -Eeuo pipefail
umask 022
work=$HOME/sugarplum-work
stage=$work/stage
probe=$stage/dist/experiments/big-sur-cache
# Each mode assembles its own prefix from scratch with the layer it needs (sugarplum-vm-prefix.sh).
prefix=$work/prefix-apple-session
layer=base
# 1 for a mode that also runs Big Sur's lsd, which keeps the LaunchServices database. The others have none.
database=0
case ${1:-native-events} in
    native-events|paired|calculator|layout-de|textedit-windows|scroll)
        # The daemon, its job and the shims are installed below, as for every other mode: an app in a prefix without them
        # would wait for launchservicesd forever.
        runner=native-events
        layer=finder
        prefix=$work/prefix-apple-skylight
        if [[ ${1:-native-events} != native-events ]]; then export SUGARPLUM_HARNESS_MODE=$1; fi
        # The open panel asks for the file extensions of TextEdit's types, which are in the database.
        if [[ ${SUGARPLUM_HARNESS_MODE:-} == textedit-windows ]]; then database=1; fi ;;
    session) runner=session ;;
    db|icons|dock-launch|desktop)
        layer=finder
        prefix=$work/prefix-apple-$1
        if [[ $1 == desktop ]]; then set -- dock-launch; fi
        runner=dock
        database=1 ;;
    finder|finder-folder|finder-browse|menus|menu-perf|dock|lifecycle|bundles)
        layer=finder
        prefix=$work/prefix-apple-lsd-finder
        runner=finder
        if [[ $1 == dock || $1 == lifecycle || $1 == bundles ]]; then runner=dock; fi ;;
    *) exit 2 ;;
esac
# The daemons, their jobs and the shims are in the image, so there is nothing to install.
if [[ -n ${SUGARPLUM_HARNESS_IMAGE:-} ]]; then
    [[ $database == 0 && $runner != session ]] || { echo "$1 does not run from an image yet" >&2; exit 2; }
    export DPREFIX=$work/prefix-image
    if [[ $runner == native-events ]]; then exec bash "$stage/sugarplum-vm-native-events.sh"; fi
    exec bash "$stage/sugarplum-vm-$runner.sh" --apple-lsd "$1"
fi
if [[ $database == 1 ]]; then
    echo "7edf911d454f62118915abd889929affb2b4d4516b26022fadfdaf5ecaac97c9  $stage/apple-lsd/lsd" | sha256sum -c -
    test -s "$stage/apple-lsd/com.apple.lsd.plist"
fi
echo "403019c8ad8fbf1fa37198da87efa396c6ef04b6fdabb09062419e3615dea483  $stage/apple-lsd/filecoordinationd" | sha256sum -c -
daemon=$stage/apple-lsd/launchservicesd
job=System/Library/LaunchDaemons/com.apple.coreservices.launchservicesd.plist
lsd_job=${job%/*}/com.apple.lsd.plist
coordination_job=${job%/*}/com.apple.FileCoordination.plist
# Take lsd's job, and its log, out of a prefix that an earlier run with the database used. Darling has no such job itself.
remove_database_job() { # PREFIX
    rm -f "$1/$lsd_job" "$1/var/log/apple-db.stderr"
}
# lsd registers the system's bundles only when it makes a new database, and the shim decides which of them it can read. So
# discard a database that was made with another shim or another CoreTypes, which declares the system's file types, and keep
# one that was made with the same. What it was made with is in a file next to the vault.
discard_old_database() { # VAULT SHIM CORETYPES_INFO
    local vault=$1 stamp=${1%/*}/sugarplum-database-inputs shim info inputs
    shim=$(sha256sum < "$2") || return 1
    info=$(sha256sum < "$3") || return 1
    inputs="shim $shim"$'\n'"CoreTypes $info"
    if [[ $(cat "$stamp" 2>/dev/null) == "$inputs" ]]; then return 0; fi
    rm -f -- "$vault"/com.apple.LaunchServices-*.csstore
    echo "$inputs" > "$stamp"
    echo 'The LaunchServices database will be made anew: it was made with another shim or CoreTypes, or there is none'
}
for file in launchservicesd RunningBoard libapple-lsd-shim.dylib libapple-filecoordination-shim.dylib com.apple.FileCoordination.plist; do
    test -s "$stage/apple-lsd/$file" || { echo "Missing $file. Run just vm-stage." >&2; exit 1; }
done
[[ ! -L $prefix ]]
# shellcheck source=harness/tests/sugarplum-vm-prefix.sh
source "$stage/sugarplum-vm-prefix.sh"
# shellcheck source=sugarplum-vm-os-log.sh
source "$stage/sugarplum-vm-os-log.sh"
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$stage/sugarplum-vm-relay.sh"
aqua_prefix_ensure "$layer" "$prefix"
# shellcheck disable=SC2031 # the assembler runs DPREFIX changes in its own process
export DPREFIX=$prefix
timeout -k 2 10 darling shutdown </dev/null >/dev/null 2>&1 || true
# A run that was killed leaves the Mach relay's job behind. The runners that use the relay install it again.
relay_uninstall "$prefix"
if [[ $database == 0 ]]; then remove_database_job "$prefix"; fi
rb=$prefix/System/Library/PrivateFrameworks/RunningBoard.framework/Versions/A
mkdir -p "$rb"
install -m 0755 "$stage/apple-lsd/RunningBoard" "$rb/RunningBoard"
private=/System/Library/PrivateFrameworks
images=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit:$private/RemoteViewServices.framework/Versions/A/RemoteViewServices
images+=:$(paste -sd: "$probe/calculator-boundary-selection.txt")
if [[ -n ${SUGARPLUM_HARNESS_LSD_EXTRA_IMAGES:-} ]]; then images+=:$SUGARPLUM_HARNESS_LSD_EXTRA_IMAGES; fi
errlog=/var/log/apple-launchservicesd.stderr
hostlog=$prefix$errlog
mkdir -p "$prefix/${job%/*}" "$prefix/var/log"
# launchd drops the image list (about 20 KB) from both the job environment and
# its arguments, so a wrapper exports it and execs the daemon under the same pid.
wrapper=/usr/local/libexec/apple-launchservicesd.sh
mkdir -p "$prefix${wrapper%/*}"
install -m 0755 "$stage/apple-lsd/libapple-lsd-shim.dylib" "$prefix${wrapper%/*}/libapple-lsd-shim.dylib"
printf '%s\n' \
    'export DYLD_SHARED_REGION=private' \
    "export DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$work/media/dyld" \
    "export DARLING_DYLD_CACHE_PROBE_IMAGE=$images" \
    'export OBJC_DISABLE_PREOPTIMIZATION=YES' \
    'export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-lsd-shim.dylib' \
    "${os_log_env[@]/#/export }" \
    'exec /System/Library/CoreServices/launchservicesd' > "$prefix$wrapper"
python3 -I - "/usr/local/libexec/darling/$job" "$prefix/$job" "$wrapper" "$errlog" <<'PY'
import plistlib, sys
source, target, wrapper, errlog = sys.argv[1:]
with open(source, "rb") as f:
    job = plistlib.load(f)
job["ProgramArguments"] = ["/bin/bash", wrapper]
job["StandardOutPath"] = errlog
job["StandardErrorPath"] = errlog
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
chmod 644 "$prefix/$job"
rm -f "$hostlog"
install -m 0755 "$daemon" "$prefix/System/Library/CoreServices/launchservicesd"
# Apps open and save files through filecoordinationd. Darling's own answers in the message format of a later macOS, so Big
# Sur's Foundation takes it for crashed and an app cannot save. Run Big Sur's, with the same cache selection.
coordination_errlog=/var/log/apple-filecoordination.stderr
coordination_wrapper=/usr/local/libexec/apple-filecoordination.sh
mkdir -p "$prefix/usr/sbin"
install -m 0755 "$stage/apple-lsd/filecoordinationd" "$prefix/usr/sbin/filecoordinationd"
install -m 0755 "$stage/apple-lsd/libapple-filecoordination-shim.dylib" "$prefix/usr/local/libexec/"
sed -e '$d' -e 's/libapple-lsd-shim/libapple-filecoordination-shim/' "$prefix$wrapper" > "$prefix$coordination_wrapper"
echo 'exec /usr/sbin/filecoordinationd' >> "$prefix$coordination_wrapper"
rm -f "$prefix$coordination_errlog"
# The job leaves out com.apple.ProgressReporting, like the one of the finder layer: Finder waited for an answer from it forever.
python3 -I - "$stage/apple-lsd/com.apple.FileCoordination.plist" "$prefix/$coordination_job" "$coordination_wrapper" "$coordination_errlog" <<'PY'
import plistlib, sys
source, target, wrapper, errlog = sys.argv[1:]
with open(source, "rb") as f:
    job = plistlib.load(f)
assert job["Label"] == "com.apple.FileCoordination" and job.pop("Program") == "/usr/sbin/filecoordinationd"
del job["MachServices"]["com.apple.ProgressReporting"]
job["ProgramArguments"] = ["/bin/bash", wrapper]
job["StandardOutPath"] = job["StandardErrorPath"] = errlog
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
chmod 644 "$prefix/$coordination_job"
# Fail loudly when what the runner is about to launch an app against is not there.
for file in "$job" System/Library/CoreServices/launchservicesd "${wrapper#/}" "usr/local/libexec/libapple-lsd-shim.dylib" \
    System/Library/PrivateFrameworks/RunningBoard.framework/Versions/A/RunningBoard \
    "$coordination_job" usr/sbin/filecoordinationd "${coordination_wrapper#/}" usr/local/libexec/libapple-filecoordination-shim.dylib; do
    [[ -s $prefix/$file ]] || { echo "ERROR: $prefix/$file is missing after the install; refusing to run" >&2; exit 1; }
done
if [[ $runner == session ]]; then exit 0; fi
if [[ $database == 1 ]]; then
    # Use Big Sur's system job and the same cache selection as the process manager.
    mkdir -p "$prefix/usr/libexec"
    install -m 0755 "$stage/apple-lsd/lsd" "$prefix/usr/libexec/lsd"
    install -m 0755 "$stage/apple-lsd/libapple-db-shim.dylib" "$prefix/usr/local/libexec/"
    dbwrapper=/usr/local/libexec/apple-db.sh
    sed '$d' "$prefix$wrapper" > "$prefix$dbwrapper"
    # +[_LSDefaults userContainerURL] checks this before calling _dirhelper.
    mkdir -p "$prefix/var/db/aqua-lsd"
    # Big Sur __user_local_dirname(0, 0, ...) on the configured VM.
    # Darwin's vault creation operation returns ENOTSUP on this prefix.
    # Use a private ordinary directory for this isolated test database.
    vault=$prefix/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/0/com.apple.LaunchServices.dv
    # No other link may lead out of the prefix.
    [[ $(realpath -m "$prefix/var") == "$prefix/private/var" && $(realpath -m "$vault") == "$vault" ]] ||
        { echo "$prefix/var is not a link to private/var, or there is a link in $vault" >&2; exit 1; }
    (umask 077; mkdir -p "$vault")
    discard_old_database "$vault" "$prefix/usr/local/libexec/libapple-db-shim.dylib" \
        "$prefix/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist"
    cat >> "$prefix$dbwrapper" <<'SH'
export DYLD_INSERT_LIBRARIES=$DYLD_INSERT_LIBRARIES:/usr/local/libexec/libapple-db-shim.dylib
export LS_DATABASE_DIR=/var/db/aqua-lsd
exec /usr/libexec/lsd runAsRoot
SH
    rm -f "$prefix/var/log/apple-db.stderr"
    python3 -I - "$stage/apple-lsd/com.apple.lsd.plist" "$prefix/$lsd_job" "$dbwrapper" <<'PY'
import plistlib, sys
source, target, wrapper = sys.argv[1:]
with open(source, "rb") as f:
    job = plistlib.load(f)
assert job["Label"] == "com.apple.lsd" and job["ProgramArguments"] == ["/usr/libexec/lsd", "runAsRoot"]
job["ProgramArguments"] = ["/bin/bash", wrapper]
job["StandardOutPath"] = job["StandardErrorPath"] = "/var/log/apple-db.stderr"
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
    chmod 644 "$prefix/$lsd_job"
    if [[ ${1:-} == icons || ${1:-} == dock-launch ]]; then
        bash "$stage/sugarplum-vm-icons.sh" "$prefix$wrapper"
        if [[ $1 == dock-launch ]]; then
            test -s "$stage/apple-lsd/libapple-dock-prefs-shim.dylib"
            install -m 0755 "$stage/apple-lsd/libapple-dock-prefs-shim.dylib" "$prefix/usr/local/libexec/libapple-dock-prefs-shim.dylib"
            test -s "$stage/apple-lsd/sugarplum-runningboardd"
            install -m 0755 "$stage/apple-lsd/sugarplum-runningboardd" "$prefix/usr/local/libexec/sugarplum-runningboardd"
            rm -f "$prefix/var/log/apple-runningboardd.stderr"
            python3 -I - /usr/local/libexec/darling/System/Library/LaunchDaemons/com.apple.runningboard.plist "$prefix/System/Library/LaunchDaemons/com.apple.runningboard.plist" <<'PY'
import plistlib, sys
source, target = sys.argv[1:]
with open(source, "rb") as f:
    job = plistlib.load(f)
assert job["Label"] == "com.apple.runningboard"
job.pop("Program", None)
job["ProgramArguments"] = ["/usr/local/libexec/sugarplum-runningboardd"]
job["UserName"] = "alp"
job["StandardOutPath"] = job["StandardErrorPath"] = "/var/log/apple-runningboardd.stderr"
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
            chmod 644 "$prefix/System/Library/LaunchDaemons/com.apple.runningboard.plist"
        fi
    fi
fi
if [[ $runner != native-events ]]; then
    if [[ $1 == bundles || $1 == db || $1 == icons || $1 == dock-launch ]]; then
        # Dock resolves application URLs inside the prefix. Never overwrite
        # an existing bundle or follow a symlink into another installation.
        apps=$prefix/System/Applications
        [[ ! -L $prefix/System && ! -L $apps ]]
        mkdir -p "$apps"
        for src in "$stage/media/20G1443/root/System/Applications/Calculator.app" "$stage/textedit/TextEdit.app"; do
            dest=$apps/${src##*/}
            [[ ! -L $dest ]]
            if [[ ! -e $dest ]]; then cp -a "$src" "$dest"; fi
            diff -qr --no-dereference "$src" "$dest"
        done
        if [[ $1 == dock-launch ]]; then
            chmod 0755 "$apps/Calculator.app/Contents/MacOS/Calculator" "$apps/TextEdit.app/Contents/MacOS/TextEdit"
        fi
    fi
    if [[ $prefix == "$work/prefix-apple-desktop" ]]; then exit 0; fi
    exec bash "$stage/sugarplum-vm-$runner.sh" --apple-lsd "$1"
fi
marker=$(mktemp)
status=0
SUGARPLUM_HARNESS_MODE=${SUGARPLUM_HARNESS_MODE:-calculator} \
    bash "$stage/sugarplum-vm-native-events.sh" || status=$?
logs=$(find "$work/logs" -maxdepth 1 -type d -name 'native-events-*' -newer "$marker" | sort | tail -1)
rm -f "$marker"
if [[ -n $logs && -f $hostlog ]]; then cp "$hostlog" "$logs/apple-lsd.stderr"; fi
echo "APPLE_LSD status=$status logs=$logs"
exit "$status"
