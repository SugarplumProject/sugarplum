#!/usr/bin/env bash
# Sourced: makes the prefixes. The system is in the read-only image that /opt/sugarplum/current leads to (image.py), and Darling lays a
# prefix over it. So a prefix has only what the user and the running system write, and an update never makes it anew.
#   prefix_ensure PREFIX    makes PREFIX if there is none, and gets one that is there ready for the image that is in use. It takes
#                           nothing from it for good: what has to go out of the way is moved beside it
# A prefix has the file .sugarplum-image-prefix: the version of this layout, and the ID of the image that it was last used with.
#   - A file in it that hides one of the image would be of an old system, or keep an app from a new library, or somebody overwrote or
#     deleted a file of the system. All but those of prefix_own are moved to PREFIX.set-aside/ID/PATH, where ID is the image. This is
#     done every time, so a login also repairs the system. A prefix that has nothing to move is left alone.
#   - One with .sugarplum-prefix instead is of the time when a prefix had the whole system in it. A new one is made, gets the user's files
#     of the old one, and takes its place in one step. The old one stays, as PREFIX.before-images.
#   - One with neither was not made by us, and is refused.
# A new prefix is made beside its place, as PREFIX.new-XXXXXX. PREFIX.workdir is Darling's, and has to stay.
# What daemons.sh puts in a prefix comes after this.
# Run directly: prefix.sh check|ensure [PREFIX], by default that of the session. check says ok, missing, `other image`, old or unknown,
# and exits 0, 3, 4, 5 or 6.
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
prefix_self=$(readlink -f "${BASH_SOURCE[0]}")
prefix_version=1
# What the prefix may have in the place of a file of the image. Anything else there would keep the user on an old system file.
# `*` stands for any number of characters, also slashes. Users and private/var are always the prefix's own, and never looked at.
prefix_own=(
    # Darling writes these at every start.
    'System/Library/CoreServices/SystemVersion*.plist'
    'Library/Preferences/.GlobalPreferences.plist'
    # The host's certificates, which it takes over.
    'System/Library/Security/Certificates.bundle/Contents/Resources/certs*.data' 'private/etc/ssl/cert.pem' 'Library/Keychains/*'
    # The host's names, and the users of the prefix.
    private/etc/{hosts,shells,passwd,master.passwd,group,memberd.conf}
    # Its own files at the top, and the link var -> private/var.
    '.*' var
    # What the running system and the apps write.
    'Library/Caches/*' 'System/Library/Caches/*' 'Library/Preferences/*'
    # The jobs that daemons.sh, relay.sh and render-server.sh put in a prefix.
    System/Library/LaunchDaemons/{com.apple.{runningboard,iconservices.iconservicesagent,fontd.useragent,FontWorker,cvmsCompAgent_x86_64,cvmsCompAgent_x86_64_1},org.sugarplum.{mach-relay,render-server}}.plist
)

prefix_log() { printf 'prefix: %s\n' "$*" >&2; }
prefix_die() { prefix_log "ERROR: $*"; return 1; }
# Darling goes on after the command that started it, so every `darling` in here is run without the descriptors of the locks that
# prepare.sh has, or they would stay locked.
prefix_shutdown() { DPREFIX=$1 timeout -k 2 10 darling shutdown </dev/null 8<&- 9>&-; } # PREFIX

# The ID of the image that is in use. It is at the start of image.json, which has 20 MB.
prefix_image() {
    local id
    id=$(head -c 100 "$SUGARPLUM_RUNTIME_CURRENT/image.json" 2>/dev/null | sed -nE '1s/^\{"format": 1, "id": "([0-9a-f]{16})".*/\1/p')
    [[ -n $id ]] || { prefix_die "$SUGARPLUM_RUNTIME_CURRENT does not lead to a system image. Install Sugarplum again (install.sh)"; return 1; }
    echo "$id"
}
prefix_marker() { printf 'version %s\nimage %s\n' "$prefix_version" "$1"; } # IMAGE-ID

# True while a Sugarplum session runs.
prefix_busy() {
    local pid
    pid=$(cat "$SUGARPLUM_RUNTIME_STATE/session/windowserver.pid" 2>/dev/null) || return 1
    kill -0 "$pid" 2>/dev/null
}

# Fresh Darling init into the empty directory $1: first boot, host certificate import, shutdown.
prefix_init() (
    set -e
    # Not local, or the trap could not see it any more.
    copy=$1
    trap 'prefix_shutdown "$copy" || true' EXIT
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
    prefix_shutdown "$copy"
    trap - EXIT
)

# Remove a prefix that was not finished, whose Darling is down, with the work directory that Darling's overlay had beside it. Some of
# the latter is root's, so a folder of a few KB, PREFIX.new-XXXXXX.workdir, can stay after a prefix was made. Only root can remove it,
# and it does no harm.
prefix_remove_copy() { # COPY
    # A document's older versions are in a folder without write permission.
    find "$1" -type d ! -perm -u+w -exec chmod u+w {} + || true
    rm -rf "$1.workdir" 2>/dev/null || true
    rm -rf "$1"
}
# Remove what runs that were cut short left beside PREFIX. No other may be running. What cannot be removed stays, as it is in nobody's
# way.
prefix_remove_copies() { # PREFIX
    local copy
    for copy in "$1".new-??????; do
        [[ -d $copy && ! -L $copy ]] || continue
        # An old prefix that a new one has just taken the place of. It is the user's only copy of what was not carried over.
        if [[ -e $copy/.sugarplum-prefix ]]; then
            prefix_keep_old "$copy" "$1" || true
            continue
        fi
        prefix_shutdown "$copy" >/dev/null 2>&1 || true
        prefix_log "removing $copy, which was not finished"
        prefix_remove_copy "$copy" || prefix_log "could not remove all of $copy, going on without"
    done
    rm -rf "$1".new-??????.workdir 2>/dev/null || true
}
prefix_keep_old() { # OLD PREFIX: gives the old prefix the name that it keeps
    local kept=$2.before-images number=1
    while [[ -e $kept || -L $kept ]]; do number=$((number + 1)) kept=$2.before-images-$number; done
    mv -T "$1" "$kept" || { prefix_log "could not rename the old prefix, which is $1"; return 1; }
    prefix_log "the old prefix is $kept. Nothing in it was changed. The new one has what you had in Users, Library, Applications, opt and usr/local, without the caches. All else, such as private/var and private/etc, is only in the old one. Delete it when you miss nothing"
}

# Fills the empty folder COPY, with what the user has in the old prefix OLD, if there is one.
prefix_fill() { # COPY IMAGE-ID [OLD]
    umask 022
    prefix_init "$1" >&2
    if [[ -n ${3:-} ]]; then
        python3 -I "${prefix_self%/*}/prefix-files.py" carry-over "$3" "$1" "$SUGARPLUM_RUNTIME_DARLING_ROOT" "$(id -un)"
    fi
    # For its user alone, as Darling makes it.
    chmod 700 "$1"
    prefix_marker "$2" > "$1/.sugarplum-image-prefix"
    # After a power loss there must not be a prefix with its name and empty files.
    sync -f "$1"
}
prefix_make() { # PREFIX IMAGE-ID [OLD]
    local prefix=$1 copy
    prefix_log "making $prefix"
    copy=$(mktemp -d "$prefix.new-XXXXXX") || return 1
    # In a bash of its own, so that errexit is active in there also if the caller tests the result.
    if ! bash "$prefix_self" fill "$copy" "${@:2}"; then
        prefix_shutdown "$copy" >/dev/null 2>&1 || true
        prefix_remove_copy "$copy"
        prefix_die "could not make $prefix${3:+, which stays as it was}"
        return 1
    fi
    if [[ -z ${3:-} ]]; then
        mv -T "$copy" "$prefix" || return 1
        rm -rf "$copy.workdir" 2>/dev/null || true
    else
        if ! mv --exchange -T "$copy" "$prefix"; then
            prefix_remove_copy "$copy"
            prefix_die "could not put the new prefix in the place of $prefix, which stays as it was"
            return 1
        fi
        rm -rf "$copy.workdir" 2>/dev/null || true
        # If this is cut short, prefix_remove_copies does the rest.
        prefix_keep_old "$copy" "$prefix" || true
    fi
    prefix_log "made $prefix"
}

# Prints what PREFIX is, as `check` says it.
prefix_state() { # PREFIX IMAGE-ID
    local marker=$1/.sugarplum-image-prefix version
    [[ $1 == /*/prefix* && ! -L $1 ]] || { prefix_die "refusing prefix path $1"; return 1; }
    if [[ ! -e $1 ]]; then echo missing; return 3; fi
    if [[ -f $marker ]]; then
        # One that is empty or has something else in it is what a power loss can leave. Then the image is not known.
        version=$(sed -nE '1s/^version ([0-9]+)$/\1/p' "$marker" 2>/dev/null) || version=
        [[ -z $version || $version == "$prefix_version" ]] || { prefix_die "$1 was made by another version of Sugarplum, with the layout $version"; return 1; }
        if prefix_marker "$2" | cmp -s - "$marker"; then echo ok; return 0; fi
        echo 'other image'
        return 4
    fi
    if [[ -f $1/.sugarplum-prefix ]]; then echo old; return 5; fi
    echo unknown
    return 6
}

prefix_ensure() { # PREFIX
    local prefix=$1 image state status=0
    image=$(prefix_image) || return 1
    state=$(prefix_state "$prefix" "$image") || status=$?
    case $state in
        ok)
            # The session has the prefix, and it was looked at when that started.
            if prefix_busy; then return 0; fi ;;
        missing) prefix_make "$prefix" "$image"; return ;;
        unknown)
            prefix_die "$prefix was not made by prefix.sh; I will not touch it. Move or delete it (stop its darling first) and run again."
            return 1 ;;
        'other image' | old)
            if prefix_busy; then
                prefix_die "$prefix has to be changed for the image $image but a Sugarplum session is running; log out, then run again."
                return 1
            fi ;;
        *) return "$status" ;;
    esac
    prefix_shutdown "$prefix" >/dev/null 2>&1 || true
    if [[ $state == old ]]; then
        prefix_log "$prefix has the whole system in it, which is in the image now"
        prefix_make "$prefix" "$image" "$prefix"
        return
    fi
    if [[ $state != ok ]]; then prefix_log "$prefix was last used with another image than $image"; fi
    # Every file is moved by a rename. A run that was cut short goes on where it was, since the marker comes last.
    python3 -I "${prefix_self%/*}/prefix-files.py" set-aside "$prefix" "$prefix.set-aside/$image" \
        "$SUGARPLUM_RUNTIME_DARLING_ROOT" "${prefix_own[@]}" || {
        # One file that cannot be moved must not keep the user from logging in. It is tried again the next time.
        (($? == 3)) || { prefix_die "could not get $prefix ready for the image $image"; return 1; }
        prefix_log "going on with $prefix as it is"
        return 0
    }
    if [[ $state == ok ]]; then return 0; fi
    # Its content has to be on the disk before it gets the name, or a power loss can leave an empty one.
    prefix_marker "$image" > "$prefix/.sugarplum-image-prefix.new" && sync "$prefix/.sugarplum-image-prefix.new" &&
        mv -f "$prefix/.sugarplum-image-prefix.new" "$prefix/.sugarplum-image-prefix"
}

# Run directly: see above, and fill COPY IMAGE-ID [OLD], which prefix_make uses.
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -Eeuo pipefail
    case ${1:-} in
        fill) prefix_fill "${@:2}" ;;
        check) image=$(prefix_image); prefix_state "${2:-$SUGARPLUM_RUNTIME_PREFIX}" "$image" || exit $? ;;
        ensure) prefix_ensure "${2:-$SUGARPLUM_RUNTIME_PREFIX}" ;;
        *) echo "Usage: $0 check|ensure [PREFIX] (or source it)" >&2; exit 2 ;;
    esac
fi
