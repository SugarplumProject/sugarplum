#!/usr/bin/env bash
# Sourced: puts in a prefix what Big Sur's daemons need there. They themselves, their jobs and wrappers are in the system image
# (image.manifest), and are the same for everybody.
#   prefix_prepare PREFIX   writes the jobs that run as the user, the switches of this run, and the folders of the databases. Darling
#                           has to be down, and the user who runs this has to be the one who made the prefix
# A caller can set launchservicesd_extra_images, a colon-separated list of more images. They are for launchservicesd, and the
# other daemons get them too. With icon_services_debug=1 the two icon services have debug-level os_log, whatever os-log.sh says.
# shellcheck disable=SC2154 # os_log_env comes from os-log.sh
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
# shellcheck source=runtime/os-log.sh
source "${BASH_SOURCE[0]%/*}/os-log.sh"
# launchservicesd's stderr, in the prefix.
# shellcheck disable=SC2034 # used by the scripts that source this file
daemons_errlog=/var/log/apple-launchservicesd.stderr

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

prefix_prepare() { # PREFIX
    # In a shell of its own, with errexit, so that nothing goes on after a failure also if the caller tests the result.
    bash -c 'set -Eeuo pipefail; source "$1/daemons.sh"; launchservicesd_extra_images=$3 icon_services_debug=$4; prepare_in_prefix "$2"' \
        _ "$(readlink -f "${BASH_SOURCE[0]%/*}")" "$1" "${launchservicesd_extra_images:-}" "${icon_services_debug:-}"
}
prepare_in_prefix() {
    local prefix=$1 image=$SUGARPLUM_RUNTIME_DARLING_ROOT vault
    # Big Sur __user_local_dirname(0, 0, ...) on the configured VM.
    vault=$prefix/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/0/com.apple.LaunchServices.dv
    # No other link may lead out of the prefix.
    [[ $(realpath -m "$prefix/var") == "$prefix/private/var" && $(realpath -m "$vault") == "$vault" ]] ||
        { echo "$prefix/var is not a link to private/var, or there is a link in $vault" >&2; return 1; }
    [[ $(realpath -m "$prefix/private/tmp") == "$prefix/private/tmp" ]] || { echo "$prefix/private/tmp is a link, or is in one" >&2; return 1; }
    # The apps' /tmp, where everybody in the prefix can write. In the image nobody can: a file there would be in the /tmp of every
    # user, and would change the image. The mode of the prefix's folder is the one that the apps see.
    mkdir -p "$prefix/private/tmp"
    chmod 1777 "$prefix/private/tmp"
    # A log of an earlier run would be taken for one of this run.
    rm -f "$prefix/var/log"/{apple-{launchservicesd,filecoordination,appleeventsd,db,fontd,fontworker,cvmserver,cvmcompiler,cvmcompiler-1,runningboardd},iconservices{d,agent}}.stderr
    # +[_LSDefaults userContainerURL] checks the first of these before calling _dirhelper.
    mkdir -p "$prefix/var"/{log,db/{aqua-lsd,aqua-icon-cache,sugarplum/fonts,CVMS}}
    # CVMServer writes each library that it has compiled there for a moment. Those of a run that was cut short stay.
    rm -f "$prefix/var/db/CVMS"/cvmsCodeSignObj*
    # Darwin's vault creation operation returns ENOTSUP on this prefix, so this is an ordinary directory that only the user can enter.
    (umask 077; mkdir -p "$vault")
    discard_old_database "$vault" "$image/usr/local/libexec/libapple-db-shim.dylib" "$image/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist"
    # The daemons' wrappers source this (image/daemon-environment.sh).
    {
        if ((${#os_log_env[@]})); then printf 'export %q\n' "${os_log_env[@]}"; fi
        if [[ -n $launchservicesd_extra_images ]]; then printf 'extra_images=%q\n' "$launchservicesd_extra_images"; fi
        if [[ $icon_services_debug == 1 ]]; then echo 'icon_services_debug=1'; fi
    } > "$prefix/var/db/sugarplum/daemons.env"
    # The icon services' agent, the font daemons, OpenCL's compilers and our runningboardd run as the user. launchd starts no job of a
    # user whom the prefix does not know, and it knows only the one who made it.
    mkdir -p "$prefix/System/Library/LaunchDaemons"
    python3 -I - "$image/usr/share/sugarplum/user-jobs" "$prefix/System/Library/LaunchDaemons" "$(id -un)" <<'PY'
import os, plistlib, sys
templates, jobs, user = sys.argv[1:]
names = os.listdir(templates)
if not names:
    sys.exit(f"{templates} has no jobs")
for name in names:
    with open(os.path.join(templates, name), "rb") as f:
        job = plistlib.load(f)
    job["UserName"] = user
    new = os.path.join(jobs, name + ".new")
    with open(new, "wb") as f:
        plistlib.dump(job, f)
    os.chmod(new, 0o644)
    os.rename(new, os.path.join(jobs, name))
PY
}
