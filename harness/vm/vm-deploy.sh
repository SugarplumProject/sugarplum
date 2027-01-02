#!/usr/bin/env bash
# Deploys the current working tree to the VM's sugarplum SDDM session, for every user of the VM, the way a user gets an update. Takes the
# VM's lock (vm-lock.sh), and refuses while anybody has a session. Does not rebuild Darling.
#   just deploy             makes the VM's files current (vm-current.sh: builds, then copies what differs to ~/sugarplum-work), and has
#                           `sugarplum update --from ~/sugarplum-work/stage/payload --name BRANCH` install them. That is the command of the
#                           package, so if the VM has another one than this tree, or none, this does what --package does first. The
#                           versions of other branches stay, and `sugarplum switch NAME` on the VM goes to one of them (`sugarplum versions` lists them)
#   just deploy --package   builds the Debian package (scripts/build-package.sh), installs it with apt, and runs `sugarplum update`, so
#                           the version has no name. It is only needed to try the package itself
# At the end it prints the hashes of the installed programs and runs `sugarplum doctor`, which has to find no problem.
# shellcheck disable=SC2034,SC2154 # build_unneeded is for vm-current.sh, which sets root
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
with_package=
case $# in
    0) ;;
    1) [[ $1 == --package ]] || { echo 'Usage: just deploy [--package]' >&2; exit 2; }
        with_package=1 ;;
    *) echo 'Usage: just deploy [--package]' >&2; exit 2 ;;
esac
# shellcheck source=vm-env.sh
. "$here/vm-env.sh"
vm_select_env
vm_require debian
build_unneeded=none
# shellcheck source=vm-current.sh
. "$here/vm-current.sh"
# shellcheck source=../../scripts/lib/package.sh
. scripts/lib/package.sh
trap vm_unlock EXIT
[[ -z $build_override ]] || die 'just deploy installs the current tree: unset SUGARPLUM_HARNESS_WINDOWSERVER_BIN'
# install.sh looks again, but only after everything was copied.
# shellcheck disable=SC2016 # the remote shell expands these
idle='if p=$(pgrep -f "bash /usr/local/bin/sugarplum-session$"); then
    echo "A Sugarplum session is running (pid $p). Log out first." >&2
    exit 1
fi'
no_session() { "$here/vm-ssh.sh" "$idle" || exit 1; }
# Fails unless the VM has the files of the package that `sugarplum update` itself consists of, as they are in this tree. Says which differ.
same_command() {
    local file place hash wanted='' out line differ=''
    while IFS='|' read -r file place _; do
        hash=$(sha_of_input < "$file") || die "could not read $file"
        wanted+="$hash  /$place"$'\n'
    done < <(package_command_table)
    # sha256sum fails if one differs.
    out=$("$here/vm-ssh.sh" 'LC_ALL=C sha256sum -c - 2>/dev/null; echo checked' <<< "${wanted%$'\n'}") || true
    [[ $out == *checked ]] || die 'could not check the package on the VM (is it running? just vm-up)'
    while IFS= read -r line; do
        case $line in
            *': FAILED open or read') differ+="  ${line%%: FAILED*} is missing"$'\n' ;;
            *': FAILED') differ+="  ${line%%: FAILED*} is another one"$'\n' ;;
        esac
    done <<< "$out"
    [[ -z $differ ]] || { log "the VM does not have the Sugarplum package of this tree, whose command installs updates:
${differ%$'\n'}"; return 1; }
}
# Somebody else can have installed another package before this had the lock.
ready() { no_session; same_command || die 'the package on the VM changed meanwhile. Nothing was copied. Run this again'; }
prove='cd /opt/sugarplum/payload
sha256sum bin/*
sugarplum doctor'

if [[ -z $with_package ]]; then
    version_name=$(vm_version_name) || exit 1
    vm_load
    build_all
    no_session
    if ! same_command; then
        log 'installing the package first'
        "$here/vm-deploy.sh" --package || die 'could not install the package'
    fi
    vm_make_current 'just deploy' ready
    vm_run_locked "set -e
bash ~/sugarplum-work/stage/sugarplum-vm-install.sh --name $version_name update ~/sugarplum-work/stage/payload
$prove"
    exit
fi
vm_load
version=$(package_version)
scripts/build-package.sh
[[ $(package_version) == "$version" ]] || die 'the commit changed while the package was built. Run this again'
deb=$(package_file "$version")
[[ -s $deb ]] || die "$deb is missing"
vm_lock 'just deploy --package' || exit 1
no_session
log "copying ${deb##*/}"
vm_write_guest_askpass sugarplum-work/stage/vm-askpass.sh || die 'could not write the askpass script on the VM'
# With the scripts of this tree, as nothing is staged here. The folder can be there from a run that was cut short.
COPYFILE_DISABLE=1 tar --no-xattrs -cf - -C "$root/${deb%/*}" "${deb##*/}" -C "$root/harness/tests" sugarplum-vm-install.sh sugarplum-vm-back.sh |
    "$here/vm-ssh.sh" 'rm -rf ~/sugarplum-work/package && mkdir -p ~/sugarplum-work/package && tar -xf - -C ~/sugarplum-work/package' ||
    die 'could not copy the package to the VM'
vm_run_locked "set -e
trap 'rm -rf ~/sugarplum-work/package' EXIT
bash ~/sugarplum-work/package/sugarplum-vm-install.sh package ~/sugarplum-work/package/'${deb##*/}'
$prove"
