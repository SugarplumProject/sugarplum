#!/usr/bin/env bash
# Runs the Mac apps from a read-only system image instead of a prefix that holds the system (issue #214, step 0 of goal 18).
# An image is IMAGES/ID with Darling's own layout (bin/, libexec/darling/). Its libexec/darling is Darling's system directory
# with everything a prefix of the finder layer adds to it: Big Sur's resources, our libraries, and the daemons that
# sugarplum-vm-apple-lsd.sh installs. Darling uses it as the read-only lower layer of the prefix.
#   sugarplum-vm-image.sh build ID [ARCHIVE]  make IMAGES/ID from Darling and prefix-apple-lsd-finder, as `just vm-test
#                                      finder-browse` leaves it. The prefix is only read. Darling is the installed one, or the
#                                      one of ARCHIVE (scripts/cross-build-darling.sh --prefix /opt/sugarplum/current). Refuses
#                                      an ID that exists: an image never changes once it is made
#   sugarplum-vm-image.sh run ID COMMAND      run COMMAND (a shell command line) with the image. The runners see its name in
#                                      SUGARPLUM_HARNESS_IMAGE. With Darling from an archive, /opt/sugarplum/current becomes a
#                                      link to the image, and stays one. Else the image is mounted over the installed Darling's
#                                      system directory in a mount namespace of its own, which only COMMAND sees
#   sugarplum-vm-image.sh switch ID ID        the switch test: writes a file and a preference in a new prefix on the first
#                                      image, then boots the second one on it. PASS|FAIL lines, exit 1 on a FAIL
#   sugarplum-vm-image.sh hidden ID [PREFIX]  list the files of the prefix (default prefix-image) that hide one of the image
#   sugarplum-vm-image.sh remove ID           delete an image
# `SUGARPLUM_HARNESS_IMAGE=ID just vm-test paired|finder-browse` runs those modes this way.
# IMAGES is /opt/sugarplum/images. Sourced, it only defines the functions for the runners:
#   image_system PREFIX         the directory with the system's files: the image's, or PREFIX without an image
#   image_prefix_ensure PREFIX  a new prefix with nothing of ours in it, or the one an earlier run made
# Runs on the VM from ~/sugarplum-work/stage.
# shellcheck disable=SC2154

image_root=/opt/sugarplum/images
image_current=/opt/sugarplum/current
image_darling=/usr/local/libexec/darling

image_system() {
    if [[ -n ${SUGARPLUM_HARNESS_IMAGE:-} ]]; then echo "$image_root/$SUGARPLUM_HARNESS_IMAGE/libexec/darling"; else echo "$1"; fi
}

# The marker keeps a prefix with a system in it from being taken for one of these.
image_prefix_ensure() {
    local prefix=$1
    if [[ -f $prefix/.sugarplum-image-prefix ]]; then return 0; fi
    [[ ! -e $prefix && ! -L $prefix ]] || { echo "$prefix exists and is not a prefix for images" >&2; return 1; }
    mkdir "$prefix"
    if ! aqua_prefix_init "$prefix" >&2; then
        rm -rf "$prefix"
        echo "could not start Darling in a new prefix" >&2
        return 1
    fi
    : > "$prefix/.sugarplum-image-prefix"
}

# Not by comparing the path with $0: the switch test sources sugarplum-vm-runtime.sh, which sources this file again.
if ((${#BASH_SOURCE[@]} > 1)); then return 0; fi

set -Eeuo pipefail
work=$HOME/sugarplum-work
stage=$work/stage
export SUDO_ASKPASS=$stage/vm-askpass.sh
die() { echo "sugarplum-vm-image: $*" >&2; exit 1; }
image_path() {
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "not an image name: $1"
    printf '%s\n' "$image_root/$1"
}
existing_image() {
    local image
    image=$(image_path "$1")
    [[ -s $image/libexec/darling/usr/lib/dyld ]] || die "there is no image $image"
    printf '%s\n' "$image"
}
# A running server has its image mounted, and a command on the same prefix would join it.
darling_runs() { pgrep -f "^(darlingserver|$image_current/bin/darlingserver) " > /dev/null; }
own_prefix() { [[ $1 == "$work"/prefix-* && -d $1 && ! -L $1 ]] || die "not a prefix of ours: $1"; }

build_image() {
    local image new prefix=$work/prefix-apple-lsd-finder archive=${2:-} system
    image=$(image_path "$1")
    own_prefix "$prefix"
    [[ -s $prefix/.sugarplum-prefix && -s $prefix/usr/local/libexec/apple-launchservicesd.sh ]] || die "$prefix is not prepared: run just vm-test finder-browse first"
    if grep -q OS_ACTIVITY_MODE=debug "$prefix"/usr/local/libexec/apple-*.sh; then die "$prefix is from a run with debug logging, which would stay in the image: run just vm-test finder-browse without it"; fi
    [[ ! -e $image ]] || die "$image exists"
    [[ -z $archive || -s $archive ]] || die "there is no archive $archive"
    DPREFIX=$prefix timeout -k 2 10 darling shutdown </dev/null >/dev/null 2>&1 || true
    new=$image.new.$$
    system=$new/libexec/darling
    # shellcheck disable=SC2064 # the path of now
    trap "sudo -A rm -rf '$new'" EXIT
    sudo -A install -d -m 0755 "$image_root" "$new"
    if [[ -n $archive ]]; then
        # It is compiled for the link, not for the image's own path.
        sudo -A tar --zstd -xpf "$archive" -C "$new" --strip-components=3 "${image_current#/}"
        sudo -A setcap cap_sys_admin+ep "$system/usr/sbin/fseventsd"
        # Which Darling this is, for the runners' check of the binaries.
        sudo -A sh -c 'echo "${1##*/} $(sha256sum < "$1" | cut -d" " -f1)" > "$2"' sh "$archive" "$new/for-current"
    else
        sudo -A install -d -m 0755 "$new/libexec"
        sudo -A cp -a "$image_darling" "$system"
    fi
    # A prefix has a real directory here, and Darling a link.
    sudo -A rm -f "$system/System/Volumes/Data"
    # Not what the user and the running system write. The Mach relay and its job are of one run.
    sudo -A rsync -a --chown=root:root --chmod=go-w,a+rX \
        --exclude='/.*' --exclude=/private --exclude=/var --exclude=/Users --exclude=/Volumes --exclude=/proc \
        --exclude='/Library/Caches/*' --exclude='/System/Library/Caches/*' --exclude='/Library/Keychains/*' --exclude='/Library/Preferences/*' \
        --exclude='/System/Library/CoreServices/SystemVersion*.plist' --exclude='sugarplum-mach-relay*' --exclude='org.sugarplum.mach-relay.plist' --exclude='libsugarplum-trace.dylib' \
        --exclude='/System/Library/Security/Certificates.bundle/Contents/Resources/certs*' \
        "$prefix/" "$system/"
    sudo -A install -m 0755 "$stage/libaqua-app-metadata-test.dylib" "$system/usr/lib/libaqua-app-metadata-test.dylib"
    sudo -A sh -c 'echo "$1" > "$2"' sh "$1" "$system/usr/share/sugarplum-image"
    # Darling repeats its setup of a prefix when a folder in the top levels of the image is newer than at the last boot.
    sudo -A touch "$system"
    sudo -A sh -c 'cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > "$2/files.sha256"' sh "$system" "$new"
    sudo -A mv -T "$new" "$image"
    trap - EXIT
    echo "IMAGE $image files=$(wc -l < "$image/files.sha256") sha256=$(sha256sum < "$image/files.sha256" | cut -d' ' -f1) size=$(du -sh "$image" | cut -f1)"
}

# sudo drops the environment and every descriptor from 3 on. The environment goes through a file.
run_in_image() {
    local image environment status=0
    image=$(existing_image "$1")
    export SUGARPLUM_HARNESS_IMAGE=$1
    if [[ -e $image/for-current ]]; then
        [[ ! -e $image_current || -L $image_current ]] || die "$image_current is not a link"
        if [[ $(readlink "$image_current" 2>/dev/null) != "$image" ]]; then
            # A running server finds its image through the link.
            if darling_runs; then die 'Darling is running: shut it down before the switch'; fi
            sudo -A ln -sfn "$image" "$image_current.new"
            sudo -A mv -T "$image_current.new" "$image_current"
        fi
        PATH=$image_current/bin:$PATH bash -c "cd; $2" || status=$?
        return "$status"
    fi
    if darling_runs; then die 'Darling is running: shut it down first'; fi
    environment=$(mktemp)
    export -p > "$environment"
    # shellcheck disable=SC2016 # expanded by the inner shells
    sudo -A unshare --mount --propagation private bash -c '
        set -e
        mount --bind "$1/libexec/darling" "$2"
        mount -o remount,bind,ro "$2"
        exec setpriv --reuid="$3" --regid="$4" --init-groups bash -c '\''. "$1"; rm -f "$1"; cd; exec bash -c "$2"'\'' image "$5" "$6"
    ' image "$image" "$image_darling" "$(id -u)" "$(id -g)" "$environment" "$2" || status=$?
    rm -f "$environment"
    return "$status"
}

hidden_files() {
    local image prefix=${2:-$work/prefix-image} path
    image=$(existing_image "$1")/libexec/darling
    own_prefix "$prefix"
    (cd "$prefix" && find . -xdev \( -type f -o -type l -o -type c \) -printf '%P\n' 2>/dev/null) | LC_ALL=C sort | while IFS= read -r path; do
        if [[ ! -e $image/$path && ! -L $image/$path ]]; then continue; fi
        if [[ -c $prefix/$path ]]; then echo "deleted $path"; continue; fi
        if [[ -L $prefix/$path && -L $image/$path && $(readlink "$prefix/$path") == "$(readlink "$image/$path")" ]] ||
            cmp -s "$prefix/$path" "$image/$path"; then echo "same $path"; else echo "differs $path"; fi
    done
}

# The part of the switch test that runs in an image. The preference goes through `defaults`, as an app's would.
switch_step() { # write|read EXPECTED-MARKER
    local failed=0 marker file preference
    export DPREFIX=$work/prefix-image-switch
    # shellcheck source=harness/tests/sugarplum-vm-runtime.sh
    source "$stage/sugarplum-vm-runtime.sh"
    # shellcheck source=runtime/prefix.sh
    source "$payload/runtime/prefix.sh"
    image_prefix_ensure "$DPREFIX"
    if [[ $1 == write ]]; then
        # shellcheck disable=SC2016 # expanded by Darling's shell
        timeout -k 3 40 darling shell /bin/bash -c 'echo kept > "$HOME/switch-test.txt" && defaults write org.sugarplum.switch-test kept -int 42' </dev/null
    fi
    # shellcheck disable=SC2016
    file=$(timeout -k 3 40 darling shell /bin/bash -c 'cat "$HOME/switch-test.txt"' </dev/null) || true
    preference=$(timeout -k 3 40 darling shell /usr/bin/defaults read org.sugarplum.switch-test kept </dev/null) || true
    marker=$(timeout -k 3 40 darling shell /bin/cat /usr/share/sugarplum-image </dev/null) || true
    timeout -k 2 10 darling shutdown </dev/null
    check() { if [[ $2 == "$3" ]]; then echo "PASS switch $1"; else echo "FAIL switch $1: got '$2', expected '$3'"; failed=1; fi; }
    check "$1 file" "${file%$'\r'}" kept
    check "$1 preference" "${preference%$'\r'}" 42
    check "$1 system file of the image" "${marker%$'\r'}" "$2"
    return "$failed"
}

case ${1:-}:$# in
    build:[23]) build_image "${@:2}" ;;
    run:3) run_in_image "$2" "$3" ;;
    hidden:[23]) hidden_files "${@:2}" ;;
    switch:3)
        [[ ! -e $work/prefix-image-switch ]] || die "$work/prefix-image-switch exists: the test needs a new prefix"
        run_in_image "$2" "bash $stage/sugarplum-vm-image.sh switch-step write $2"
        run_in_image "$3" "bash $stage/sugarplum-vm-image.sh switch-step read $3" ;;
    switch-step:3) switch_step "$2" "$3" ;;
    remove:2)
        image=$(existing_image "$2")
        [[ $(readlink "$image_current" 2>/dev/null) != "$image" ]] || die "$image_current is a link to it"
        if darling_runs; then die 'Darling is running, maybe on this image: shut it down first'; fi
        sudo -A rm -rf "$image" ;;
    *) sed -n '2,21s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
esac
