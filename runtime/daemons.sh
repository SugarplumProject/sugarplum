#!/usr/bin/env bash
# Sourced: installs in a prefix what an app needs from Big Sur beside its libraries: launchservicesd with our RunningBoard,
# filecoordinationd, lsd with its database, and for a desktop the icon services, our runningboardd and the apps' bundles. The
# functions need `set -e`, and Darling has to be down. The user who runs them has to be the one who made the prefix.
#   daemons_check DATABASE            fails unless Apple's daemons and our libraries for them are there
#   daemons_install PREFIX DATABASE   what every app needs. DATABASE is 1 to run Big Sur's lsd too, which keeps the
#                                     LaunchServices database, and else 0. A prefix that had lsd loses its job
#   daemons_install_icons PREFIX      the icon services. They need the database
#   daemons_install_apps PREFIX       Calculator and TextEdit in the prefix's Applications
#   daemons_install_desktop PREFIX    the icon services, the apps, the library for the Dock's preferences, and runningboardd,
#                                     which starts what is clicked in the Dock. They need the database
# A caller can set launchservicesd_extra_images, a colon-separated list of more images for launchservicesd and the others.
# shellcheck disable=SC2154 # os_log_env comes from os-log.sh
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
# shellcheck source=runtime/os-log.sh
source "${BASH_SOURCE[0]%/*}/os-log.sh"
daemons_jobs=System/Library/LaunchDaemons
launchservicesd_job=$daemons_jobs/com.apple.coreservices.launchservicesd.plist
lsd_job=$daemons_jobs/com.apple.lsd.plist
coordination_job=$daemons_jobs/com.apple.FileCoordination.plist
# launchservicesd's stderr, in the prefix.
daemons_errlog=/var/log/apple-launchservicesd.stderr
# launchd drops the image list (about 20 KB) from both the job environment and
# its arguments, so a wrapper exports it and execs the daemon under the same pid.
daemons_wrapper=/usr/local/libexec/apple-launchservicesd.sh

daemons_check() { # DATABASE
    local file
    if [[ $1 == 1 ]]; then
        echo "7edf911d454f62118915abd889929affb2b4d4516b26022fadfdaf5ecaac97c9  $SUGARPLUM_RUNTIME_APPLE/daemons/lsd" | sha256sum -c -
        test -s "$SUGARPLUM_RUNTIME_APPLE/daemons/com.apple.lsd.plist"
    fi
    echo "403019c8ad8fbf1fa37198da87efa396c6ef04b6fdabb09062419e3615dea483  $SUGARPLUM_RUNTIME_APPLE/daemons/filecoordinationd" | sha256sum -c -
    for file in "$SUGARPLUM_RUNTIME_APPLE/daemons"/{launchservicesd,com.apple.FileCoordination.plist} \
        "$SUGARPLUM_RUNTIME_PAYLOAD/shims"/{RunningBoard,libapple-lsd-shim.dylib,libapple-filecoordination-shim.dylib}; do
        test -s "$file" || { echo "Missing $file" >&2; return 1; }
    done
}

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

daemons_install() { # PREFIX DATABASE
    local prefix=$1 rb private images coordination_errlog coordination_wrapper file
    if [[ $2 == 0 ]]; then remove_database_job "$prefix"; fi
    rb=$prefix/System/Library/PrivateFrameworks/RunningBoard.framework/Versions/A
    mkdir -p "$rb"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/shims/RunningBoard" "$rb/RunningBoard"
    private=/System/Library/PrivateFrameworks
    images=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit:$private/RemoteViewServices.framework/Versions/A/RemoteViewServices
    images+=:$(paste -sd: "$SUGARPLUM_RUNTIME_PAYLOAD/images/calculator-boundary-selection.txt")
    if [[ -n ${launchservicesd_extra_images:-} ]]; then images+=:$launchservicesd_extra_images; fi
    mkdir -p "$prefix/${launchservicesd_job%/*}" "$prefix/var/log"
    mkdir -p "$prefix${daemons_wrapper%/*}"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/shims/libapple-lsd-shim.dylib" "$prefix${daemons_wrapper%/*}/libapple-lsd-shim.dylib"
    printf '%s\n' \
        'export DYLD_SHARED_REGION=private' \
        "export DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
        "export DARLING_DYLD_CACHE_PROBE_IMAGE=$images" \
        'export OBJC_DISABLE_PREOPTIMIZATION=YES' \
        'export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-lsd-shim.dylib' \
        "${os_log_env[@]/#/export }" \
        'exec /System/Library/CoreServices/launchservicesd' > "$prefix$daemons_wrapper"
    python3 -I - "$SUGARPLUM_RUNTIME_DARLING_ROOT/$launchservicesd_job" "$prefix/$launchservicesd_job" "$daemons_wrapper" "$daemons_errlog" <<'PY'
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
    chmod 644 "$prefix/$launchservicesd_job"
    rm -f "$prefix$daemons_errlog"
    install -m 0755 "$SUGARPLUM_RUNTIME_APPLE/daemons/launchservicesd" "$prefix/System/Library/CoreServices/launchservicesd"
    # Apps open and save files through filecoordinationd. Darling's own answers in the message format of a later macOS, so Big
    # Sur's Foundation takes it for crashed and an app cannot save. Run Big Sur's, with the same cache selection.
    coordination_errlog=/var/log/apple-filecoordination.stderr
    coordination_wrapper=/usr/local/libexec/apple-filecoordination.sh
    mkdir -p "$prefix/usr/sbin"
    install -m 0755 "$SUGARPLUM_RUNTIME_APPLE/daemons/filecoordinationd" "$prefix/usr/sbin/filecoordinationd"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/shims/libapple-filecoordination-shim.dylib" "$prefix/usr/local/libexec/"
    sed -e '$d' -e 's/libapple-lsd-shim/libapple-filecoordination-shim/' "$prefix$daemons_wrapper" > "$prefix$coordination_wrapper"
    echo 'exec /usr/sbin/filecoordinationd' >> "$prefix$coordination_wrapper"
    rm -f "$prefix$coordination_errlog"
    # The job leaves out com.apple.ProgressReporting, like the one of the finder layer: Finder waited for an answer from it forever.
    python3 -I - "$SUGARPLUM_RUNTIME_APPLE/daemons/com.apple.FileCoordination.plist" "$prefix/$coordination_job" "$coordination_wrapper" "$coordination_errlog" <<'PY'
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
    for file in "$launchservicesd_job" System/Library/CoreServices/launchservicesd "${daemons_wrapper#/}" "usr/local/libexec/libapple-lsd-shim.dylib" \
        System/Library/PrivateFrameworks/RunningBoard.framework/Versions/A/RunningBoard \
        "$coordination_job" usr/sbin/filecoordinationd "${coordination_wrapper#/}" usr/local/libexec/libapple-filecoordination-shim.dylib; do
        [[ -s $prefix/$file ]] || { echo "ERROR: $prefix/$file is missing after the install; refusing to run" >&2; return 1; }
    done
    if [[ $2 == 1 ]]; then daemons_install_database "$prefix"; fi
}

daemons_install_database() { # PREFIX
    local prefix=$1 dbwrapper vault
    # Use Big Sur's system job and the same cache selection as the process manager.
    mkdir -p "$prefix/usr/libexec"
    install -m 0755 "$SUGARPLUM_RUNTIME_APPLE/daemons/lsd" "$prefix/usr/libexec/lsd"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/shims/libapple-db-shim.dylib" "$prefix/usr/local/libexec/"
    dbwrapper=/usr/local/libexec/apple-db.sh
    sed '$d' "$prefix$daemons_wrapper" > "$prefix$dbwrapper"
    # +[_LSDefaults userContainerURL] checks this before calling _dirhelper.
    mkdir -p "$prefix/var/db/aqua-lsd"
    # Big Sur __user_local_dirname(0, 0, ...) on the configured VM.
    # Darwin's vault creation operation returns ENOTSUP on this prefix.
    # Use a private ordinary directory for this isolated test database.
    vault=$prefix/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/0/com.apple.LaunchServices.dv
    # No other link may lead out of the prefix.
    [[ $(realpath -m "$prefix/var") == "$prefix/private/var" && $(realpath -m "$vault") == "$vault" ]] ||
        { echo "$prefix/var is not a link to private/var, or there is a link in $vault" >&2; return 1; }
    (umask 077; mkdir -p "$vault")
    discard_old_database "$vault" "$prefix/usr/local/libexec/libapple-db-shim.dylib" \
        "$prefix/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist"
    cat >> "$prefix$dbwrapper" <<'SH'
export DYLD_INSERT_LIBRARIES=$DYLD_INSERT_LIBRARIES:/usr/local/libexec/libapple-db-shim.dylib
export LS_DATABASE_DIR=/var/db/aqua-lsd
exec /usr/libexec/lsd runAsRoot
SH
    rm -f "$prefix/var/log/apple-db.stderr"
    python3 -I - "$SUGARPLUM_RUNTIME_APPLE/daemons/com.apple.lsd.plist" "$prefix/$lsd_job" "$dbwrapper" <<'PY'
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
}

daemons_install_icons() { # PREFIX
    bash "${BASH_SOURCE[0]%/*}/icons.sh" "$1" "$1$daemons_wrapper"
}

# Dock resolves application URLs inside the prefix. A bundle that is not as Apple's any more is replaced as a whole, since a file
# that somebody or an app put in there must not keep the user from logging in. A link in its place goes, and is not followed.
daemons_install_apps() { # PREFIX
    local prefix=$1 apps=$1/System/Applications src dest new
    [[ ! -L $prefix/System && ! -L $apps ]]
    mkdir -p "$apps"
    for src in "$SUGARPLUM_RUNTIME_APPLE"/apps/{Calculator,TextEdit}.app; do
        dest=$apps/${src##*/}
        # The source can be a link itself, so take what is in it.
        if [[ ! -L $dest && -d $dest ]] && diff -qr --no-dereference "$src/." "$dest/."; then continue; fi
        # What a run that was cut short left.
        for new in "$dest".new-??????; do discard_bundle "$new"; done
        new=$(mktemp -d "$dest.new-XXXXXX")
        cp -a "$src/." "$new"
        diff -qr --no-dereference "$src/." "$new/."
        if [[ -e $dest || -L $dest ]]; then
            mv --exchange -T "$new" "$dest"
            echo "Replaced $dest, which was not as Apple's"
            discard_bundle "$new"
        else
            mv -T "$new" "$dest"
        fi
    done
}
# What cannot be removed stays, as it is in nobody's way.
discard_bundle() { # PATH
    if [[ -d $1 && ! -L $1 ]]; then find "$1" -type d ! -perm -u+rwx -exec chmod u+rwx {} \; || true; fi
    rm -rf "$1" || echo "Could not remove all of $1, going on without"
}

daemons_install_desktop() { # PREFIX
    local prefix=$1 apps=$1/System/Applications
    daemons_install_icons "$prefix"
    test -s "$SUGARPLUM_RUNTIME_PAYLOAD/shims/libapple-dock-prefs-shim.dylib"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/shims/libapple-dock-prefs-shim.dylib" "$prefix/usr/local/libexec/libapple-dock-prefs-shim.dylib"
    test -s "$SUGARPLUM_RUNTIME_PAYLOAD/shims/sugarplum-runningboardd"
    install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD/shims/sugarplum-runningboardd" "$prefix/usr/local/libexec/sugarplum-runningboardd"
    rm -f "$prefix/var/log/apple-runningboardd.stderr"
    python3 -I - "$SUGARPLUM_RUNTIME_DARLING_ROOT/$daemons_jobs/com.apple.runningboard.plist" "$prefix/$daemons_jobs/com.apple.runningboard.plist" "$(id -un)" <<'PY'
import plistlib, sys
source, target, user = sys.argv[1:]
with open(source, "rb") as f:
    job = plistlib.load(f)
assert job["Label"] == "com.apple.runningboard"
job.pop("Program", None)
job["ProgramArguments"] = ["/usr/local/libexec/sugarplum-runningboardd"]
job["UserName"] = user
job["StandardOutPath"] = job["StandardErrorPath"] = "/var/log/apple-runningboardd.stderr"
with open(target, "wb") as f:
    plistlib.dump(job, f)
PY
    chmod 644 "$prefix/$daemons_jobs/com.apple.runningboard.plist"
    daemons_install_apps "$prefix"
    chmod 0755 "$apps/Calculator.app/Contents/MacOS/Calculator" "$apps/TextEdit.app/Contents/MacOS/TextEdit"
}
