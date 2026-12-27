#!/usr/bin/env bash
# Deploys the current working tree to the VM's sugarplum SDDM session (`just deploy`): makes the VM's files current
# (vm-current.sh: builds, then copies the compositor to ~/sugarplum-work/bin and the rest to stage/), then updates
# prefix-apple-desktop and the session files from them, under the VM's lock (vm-lock.sh). Refuses while a session is running.
# Does not rebuild Darling.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=vm-env.sh
. "$here/vm-env.sh"
vm_select_env
vm_require debian
# shellcheck source=vm-current.sh
. "$here/vm-current.sh"
trap vm_unlock EXIT
[[ -z $vm_override ]] || die 'just deploy installs the current tree: unset SUGARPLUM_HARNESS_WINDOWSERVER_BIN'
# shellcheck disable=SC2016 # the remote shell expands these
idle='for work in ~/sugarplum-work ~/aqua4darling-work; do
    p=$(cat "$work/session/windowserver.pid" 2>/dev/null) || continue
    echo "A Sugarplum session is running or left a pid file (pid $p). Log out first." >&2
    exit 1
done'
no_session() { "$here/vm-ssh.sh" "$idle" || exit 1; }
vm_make_current 'just deploy' no_session
# `install` creates the prefix on first use and puts the daemons, the shims and the overlay files in it.
# shellcheck disable=SC2016 # the remote shell expands these
vm_run_locked 'set -e
cd ~/sugarplum-work
bash stage/sugarplum-vm-sddm-session.sh install
sha256sum bin/sugarplum-windowserver prefix-apple-desktop/usr/lib/libsugarplum-layer-readback.dylib \
    prefix-apple-desktop/usr/lib/libdarling_crash_trace.dylib prefix-apple-desktop/usr/lib/system/libsystem_eligibility.dylib'
