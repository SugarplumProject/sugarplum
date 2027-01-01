#!/usr/bin/env bash
# `just vm-test MODE`: builds what is out of date with the working tree, copies what differs to the VM (vm-current.sh), installs
# it there for everybody (sugarplum-vm-install.sh), then runs MODE there with what is installed. That is a temporary version with the
# name of the branch: when the run is over, also if it failed or was stopped, the VM goes back to the version that it had before
# (vm-lock-holder.sh). No build, vm-stage or deploy is needed before it, and a failed build, copy or install ends it before the test.
# An install fails while somebody has a Sugarplum session on the VM. The runner fails if the files or the running compositor are not the
# ones staged here (sugarplum-vm-binaries.sh).
# From the copying on it has the VM for itself, and it stops before that if somebody else has it (vm-lock.sh).
# SUGARPLUM_HARNESS_WINDOWSERVER_BIN=PATH tests another compositor on purpose, a file on this Mac; the run then says
# `NOT THE CURRENT TREE`.
# SUGARPLUM_HARNESS_BACKEND=drm (and SUGARPLUM_HARNESS_VT) are forwarded to the VM runners.
# Stream macOS Foundation thermal states to the VM over this test's SSH connection.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=vm-env.sh
. "$here/vm-env.sh"
vm_select_env
vm_require debian
# shellcheck source=vm-current.sh
. "$here/vm-current.sh"
trap vm_unlock EXIT
menu_files=()
session_user=${SUGARPLUM_HARNESS_SESSION_USER:-}
case ${1:-paired} in
    desktop-session|controlcenter)
        [[ -z $session_user ]] || die "$1 runs only for the user of the VM: SUGARPLUM_HARNESS_SESSION_USER is for sddm-session" ;;
esac
stage="\$HOME/sugarplum-work/stage"
native="bash $stage/sugarplum-vm-native-events.sh"
finder="bash $stage/sugarplum-vm-finder.sh"
suite="bash $stage/sugarplum-vm-startup-suite.sh"
session="bash $stage/sugarplum-vm-sddm-session.sh"
case ${1:-paired} in
    menus)
        export SUGARPLUM_HARNESS_BACKEND=drm
        command="SUGARPLUM_HARNESS_MODE=menus SUGARPLUM_HARNESS_FINDER_INPUT=1 SUGARPLUM_HARNESS_CHECK_FREADLINK=1 $finder" ;;
    menu-perf)
        export SUGARPLUM_HARNESS_BACKEND=drm
        command="SUGARPLUM_HARNESS_MODE=menu-perf SUGARPLUM_HARNESS_FINDER_INPUT=1 SUGARPLUM_HARNESS_CHECK_FREADLINK=1 $finder" ;;
    finder-browse)
        browse=
        if [[ -n ${SUGARPLUM_HARNESS_FINDER_ALPHA_POINT:-} ]]; then
            browse+="SUGARPLUM_HARNESS_FINDER_ALPHA_POINT=$(printf %q "$SUGARPLUM_HARNESS_FINDER_ALPHA_POINT") "
        fi
        if [[ -n ${SUGARPLUM_HARNESS_FINDER_BROWSE_ARROW:-} ]]; then
            browse+="SUGARPLUM_HARNESS_FINDER_BROWSE_ARROW=$(printf %q "$SUGARPLUM_HARNESS_FINDER_BROWSE_ARROW") "
        fi
        command="${browse}SUGARPLUM_HARNESS_FINDER_INPUT=1 SUGARPLUM_HARNESS_CHECK_FREADLINK=1 $finder" ;;
    controlcenter)
        core=$root/media/20G1443/extras/System/Library/CoreServices
        menu_files=("$core/SystemUIServer.app" "$core/ControlCenter.app" "$core/Menu Extras/Eject.menu" "$core/Menu Extras/TimeMachine.menu")
        command="$session controlcenter" ;;
    desktop-session) command="$session desktop && $session desktop" ;;
    sddm-session) command="$session login" ;;
    memory-entry) command="bash $stage/sugarplum-vm-memory-entry.sh" ;;
    mach-latency) command="bash $stage/sugarplum-vm-mach-latency.sh" ;;
    drm-smoke) command='bash ~/sugarplum-work/stage/sugarplum-vm-drm-smoke.sh' ;;
    image-update) command="bash $stage/sugarplum-vm-image-update.sh" ;;
    lifecycle|icons|dock-launch)
        export SUGARPLUM_HARNESS_BACKEND=drm
        command="bash $stage/sugarplum-vm-dock.sh $1" ;;
    suite) command=$suite ;;
    paired|calculator|layout-de|textedit-windows|scroll) command="SUGARPLUM_HARNESS_MODE=${1:-paired} $native" ;;
    *) echo "Usage: $0 [paired|calculator|layout-de|textedit-windows|scroll|finder-browse|menus|menu-perf|lifecycle|icons|dock-launch|suite|drm-smoke|memory-entry|mach-latency|image-update|sddm-session|desktop-session|controlcenter]" >&2; exit 2 ;;
esac
# It has no character that a shell acts on.
version_name=$(vm_version_name) || exit 1
vm_make_current "just vm-test ${1:-paired}"
if ((${#menu_files[@]})); then "$here/vm-scp.sh" -r "${menu_files[@]}" vm:sugarplum-work/stage/ || exit 1; fi
command="export SUGARPLUM_HARNESS_MANIFEST=$VM_MANIFEST; bash $stage/sugarplum-vm-install.sh --name $version_name --temporary || exit 1; $command"
# Forward the harness variables (SUGARPLUM_HARNESS_BACKEND=drm just vm-test calculator) to the whole remote command line.
# shellcheck source=vm-forward.sh
. "$here/vm-forward.sh"
command=$(vm_forward_env "$command")
status=0
if [[ $(uname -s) != Darwin ]]; then
    vm_run_locked "$command" || status=$?
    vm_say_not_current
    exit "$status"
fi
# Redirect stdin away from the tested programs. SSH closing the pipe ends the sampler. Neither may keep the lock when this
# script is killed.
command=$(vm_locked_command "exec 3<&0 </dev/null; export SUGARPLUM_HARNESS_THERMAL_STREAM=1; $command")
{ exec 9>&-; while :; do
    state=$("$here/host-thermal.sh" --level) || state=unknown
    printf '%s\n' "$state" || break
    sleep 3
done; } | "$here/vm-ssh.sh" "$command" 9>&- || status=$?
vm_lock_held || status=1
vm_say_not_current
exit "$status"
