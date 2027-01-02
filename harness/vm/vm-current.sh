#!/usr/bin/env bash
# Sourced by vm-test.sh, vm-stage.sh, vm-deploy.sh and vm-bootstrap.sh: makes the files the VM runs the ones of the current
# working tree. vm_make_current does it all: it builds what is out of date, copies what differs on the VM and sets
# VM_MANIFEST. A failed build or copy, or a missing file, ends the script. Between the builds and the copying it takes the VM's
# lock (vm-lock.sh). When everything is current it costs a few seconds: local hashing and two ssh calls.
#
# 1. Builds. scripts/lib/builds.sh has the list of them, and says when one is current.
# 2. Files. vm_file_table is the only list of files copied to the VM: those of the payload, which scripts/lib/builds.sh lists too,
#    and those of the harness. Their sha256 hashes form the manifest (stage/manifest.sha256 on the VM). The VM checks its own files
#    against it, and only those that differ are copied, under a temporary name and then renamed.
# 3. Install. Before the runner, sugarplum-vm-install.sh installs what is staged in /opt/sugarplum on the VM, with the system image
#    that it makes from it, as a temporary version with the name of the branch (vm_version_name). The runner uses only that. When the run
#    is over, the VM goes back to the version that it had (vm-lock-holder.sh). `just deploy` has `sugarplum update` install it to stay.
# 4. Proof. vm-test.sh passes the manifest's hash to the runner, and aqua_check_binaries
#    (harness/tests/sugarplum-vm-binaries.sh) fails the run unless the staged and the installed files, the image and the running
#    compositor match it.
#
# To test another compositor on purpose: SUGARPLUM_HARNESS_WINDOWSERVER_BIN=PATH-ON-THE-MAC just vm-test MODE. The compositor
# is then not built, PATH takes its place in the payload until the next run without this, and vm-test, the runner and the manifest
# say `NOT THE CURRENT TREE`. They also say it when the archive in dist/ is not of the Darling commit that the submodule pins.
#
# Needs $here (harness/vm), and vm-env.sh sourced with the VM selected. Changes to the repository root.
# shellcheck disable=SC2154,SC2034

build_override=${SUGARPLUM_HARNESS_WINDOWSERVER_BIN:-}
if [[ -n $build_override && $build_override != /* ]]; then build_override=$PWD/$build_override; fi
root=$(cd "$here/../.." && pwd)
cd "$root" || exit 1
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf '[%s] ERROR: %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }
build_unneeded=${build_unneeded:-sugarplum} # only the Debian package has it, and just deploy compares it
# shellcheck source=../../scripts/lib/builds.sh
. scripts/lib/builds.sh
# shellcheck source=vm-trees.sh
. "$here/vm-trees.sh"
# shellcheck source=vm-lock.sh
. "$here/vm-lock.sh"

# Prints whether Apple's files are extracted, and fails if they are not.
media_state() { "$root/harness/tools/media.sh" check; }

# ---------------------------------------------------------------- files
# "source|destination|mode" for every file, from the repository root to the VM's home directory.
vm_file_table() {
    local stage=sugarplum-work/stage payload=sugarplum-work/stage/payload o=dist/overlays f place mode rows
    for f in harness/tests/sugarplum-vm-*.sh harness/tests/sugarplum-vm-*.py; do echo "$f|$stage/${f##*/}|700"; done
    for f in harness/tests/sugarplum-vm-*.gdb config/cache-allowlists/{systemuiserver,controlcenter}-images.txt; do
        echo "$f|$stage/${f##*/}|644"
    done
    rows=$(payload_table) || exit 1
    while IFS='|' read -r f place mode; do echo "$f|$payload/$place|$mode"; done <<< "$rows"
    echo "dist/$darling_build.tar.zst.sha256|$stage/darling-archive.sha256|644"
    for f in $o/finder/libfinder-page-trace.dylib \
        dist/probes/{memory-entry-probe,xpc-shmem-probe,mach-latency-probe,freadlink-probe,finder-services-probe}; do
        echo "$f|$stage/${f##*/}|755"
    done
    # Test programs of ours.
    for f in dist/apple-lsd/*/{apple-lsd-list,apple-db-query}; do
        if [[ -e $f ]]; then echo "$f|$stage/apple-lsd/${f##*/}|$(file_mode "$f")"; fi
    done
    # Apple's daemons, with their jobs and sandbox profiles, as they are in the installer.
    for f in media/20G1443/daemons/*; do echo "$f|sugarplum-work/media/daemons/${f##*/}|$(file_mode "$f")"; done
    if [[ ${SUGARPLUM_HARNESS_SKYLIGHT_TRACE:-} == 1 ]]; then
        echo "dist/macos-probe/libsugarplum-trace.dylib|$stage/libsugarplum-trace.dylib|755"
    fi
}

# Files that were staged under these names before the payload had them. Nothing else goes by a list like this one: other working
# trees still stage and read files of their own.
vm_superseded_files=(sugarplum-session.sh sddm/sugarplum.desktop sddm/sugarplum-sddm.conf
    sugarplum-vm-{apps,desktop,dock-setup,icons,os-log,prefix}.sh sugarplum-vm-keyboard-layout.py)

# What the installed version of this working tree is called on the VM: its branch, or its commit if no branch is checked out. install.sh says
# which names there can be.
vm_version_name() {
    local name
    name=$(git branch --show-current)
    if [[ -z $name ]]; then name=commit-$(git rev-parse --short HEAD) || die 'could not say which commit this is'; fi
    name=$(printf %s "$name" | LC_ALL=C tr -c 'A-Za-z0-9._/+-' -)
    # 12 such digits would be an ID.
    if [[ ! $name =~ ^[A-Za-z0-9] || $name =~ ^[0-9a-f]{12}$ ]]; then name=branch-$name; fi
    printf %.100s "$name"
}

# The same on stderr, where it stands out.
vm_say_not_current() {
    local line
    while IFS= read -r line; do
        if [[ -n $line ]]; then printf '\n*** %s ***\n\n' "$line" >&2; fi
    done <<< "$(not_current)"
}

# Write the manifest of vm_file_table to OUT: comment lines, which sha256sum skips, then `sha256  destination` lines. The table
# itself goes to OUT.table.
vm_manifest() { # OUT
    local src dest mode srcs=() dests=() name
    (vm_file_table) > "$1.table" || exit 1
    while IFS='|' read -r src dest mode; do
        [[ -s $src ]] || die "$src is missing or empty, so it cannot be staged"
        srcs+=("$src")
        dests+=("$dest")
    done < "$1.table"
    {
        echo "# commit $(git describe --always --dirty 2>/dev/null || echo unknown)"
        for name in "${build_submodules[@]}"; do
            echo "# submodule $name $(git -C "$name" rev-parse HEAD)$([[ -z $(git -C "$name" status --porcelain) ]] || echo -dirty)"
        done
        echo "# submodule darling $darling_pin"
        echo "# submodule darling-dyld $dyld_pin"
        for name in $(build_names); do
            # None of its files is staged. Whether this command needs it must not make another manifest.
            if [[ $name == sugarplum ]]; then continue; fi
            echo "# build $name $(head -1 "target/vm-builds/$name" 2>/dev/null)"
        done
        not_current | sed 's/^/# /'
        paste -d' ' <(shasum -a 256 -- "${srcs[@]}" | cut -c1-64) <(printf ' %s\n' "${dests[@]}")
    } > "$1"
    [[ $(grep -Ec '^[0-9a-f]{64}  [^ ]' "$1") -eq ${#srcs[@]} ]] || die 'could not hash the files to stage'
}

# The destinations in the manifest FILE whose file on the VM is missing or different, and the files in the payload that
# are not in it, one per line. One ssh call.
vm_files_differ() {
    local out line askpass
    # shellcheck disable=SC2016 # the VM's shell expands these
    out=$("$here/vm-ssh.sh" 'cd && m=$(mktemp) && cat > "$m" || exit 1
        cmp -s "$m" sugarplum-work/stage/manifest.sha256 || echo "sugarplum-work/stage/manifest.sha256: FAILED"
        LC_ALL=C sha256sum --quiet -c "$m" 2>/dev/null
        # A file of the payload that is no longer built must go: install.sh takes all that is there.
        find sugarplum-work/stage/payload -type f 2>/dev/null |
            while read -r f; do grep -q "  $f\$" "$m" || echo "$f: FAILED"; done
        if [ -x sugarplum-work/stage/vm-askpass.sh ]; then echo "askpass $(sha256sum < sugarplum-work/stage/vm-askpass.sh)"; else echo askpass; fi
        rm -f "$m"
        echo checked' < "$1") || true
    [[ $out == *checked ]] || die 'could not check the files on the VM (is it running? just vm-up)'
    askpass=$(vm_guest_askpass_content | sha_of_input)
    while IFS= read -r line; do
        case $line in
            *': FAILED' | *': FAILED open or read') echo "${line%%: FAILED*}" ;;
            "askpass $askpass"*) ;;
            askpass*) echo sugarplum-work/stage/vm-askpass.sh ;;
        esac
    done <<< "$out"
}

vm_copy_files() { # MANIFEST DESTINATIONS
    local src dest mode tree=$1.files wanted=$'\n'$2$'\n'
    # shellcheck disable=SC2016 # the VM's shell expands HOME
    "$here/vm-ssh.sh" 'flock "$HOME/.sugarplum-workspace.lock" sh -s' < "$here/vm-migrate-workspace.sh" || die 'could not prepare the workspace on the VM'
    rm -rf "$tree"
    mkdir -p "$tree"
    while IFS='|' read -r src dest mode; do
        [[ $wanted == *$'\n'$dest$'\n'* ]] || continue
        log "staging ~/$dest"
        mkdir -p "$tree/${dest%/*}"
        cp "$src" "$tree/$dest" || die "could not read $src"
        chmod "$mode" "$tree/$dest"
    done < <(cat "$1.table"; echo "$1|sugarplum-work/stage/manifest.sha256|644")
    # shellcheck disable=SC2016 # the VM's shell expands these
    COPYFILE_DISABLE=1 tar --no-xattrs -C "$tree" -cf - . | "$here/vm-ssh.sh" 'set -e
        mkdir -p ~/sugarplum-work/stage
        new=$(mktemp -d ~/sugarplum-work/stage/.incoming.XXXXXX)
        trap "rm -rf \"$new\"" EXIT
        tar -xpf - -C "$new"
        cd "$new"
        find . -type f | while read -r f; do mkdir -p ~/"${f%/*}"; mv -f "$f" ~/"$f"; done
        cd
        find sugarplum-work/stage/payload -type f | while read -r f; do
            grep -q "  $f\$" sugarplum-work/stage/manifest.sha256 || { echo "removing ~/$f, which is not built any more"; rm -f "$f"; }
        done
        cd sugarplum-work/stage && rm -f '"${vm_superseded_files[*]}" || die 'could not copy the files to the VM'
    if [[ $wanted == *$'\n'sugarplum-work/stage/vm-askpass.sh$'\n'* ]]; then
        vm_write_guest_askpass sugarplum-work/stage/vm-askpass.sh || die 'could not write the askpass script on the VM'
    fi
    rm -rf "$tree"
}

# Copy what differs, and have the VM check it again. Sets VM_MANIFEST, the manifest's hash.
vm_stage_files() {
    local manifest=target/vm-stage/manifest.sha256 pass differ
    mkdir -p "${manifest%/*}"
    for pass in 1 2 3; do
        vm_manifest "$manifest"
        VM_MANIFEST=$(sha_of_input < "$manifest")
        differ=$(vm_files_differ "$manifest") || exit 1
        if [[ -z $differ ]]; then
            log "the VM has the current files (manifest ${VM_MANIFEST:0:12})"
            return 0
        fi
        vm_lock_held || exit 1
        vm_copy_files "$manifest" "$differ"
    done
    die "these files still differ on the VM after copying them: $(paste -sd' ' - <<< "$differ")"
}

vm_make_current() { # WHAT [CHECK]: the command that has the lock, and a function to call before anything is copied
    local media
    vm_load
    if [[ -n $build_override && ! -s $build_override ]]; then die "SUGARPLUM_HARNESS_WINDOWSERVER_BIN: there is no file $build_override on this Mac"; fi
    media=$(media_state) || die "$media"
    build_all
    vm_lock "$1" || exit 1
    # The sources may have changed during the wait.
    if ((vm_lock_waited)); then build_all; fi
    if (($# > 1)); then "$2"; fi
    vm_stage_files
    vm_say_not_current
}
