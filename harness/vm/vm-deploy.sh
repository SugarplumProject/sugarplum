#!/usr/bin/env bash
# Deploys the current working tree to the VM's sugarplum SDDM session (`just deploy`): makes the VM's files current
# (vm-current.sh: builds, then copies what differs to ~/sugarplum-work), then has runtime/install.sh install them for every user
# of the VM, in /opt/sugarplum and with the session files, under the VM's lock (vm-lock.sh). Refuses while anybody has a session.
# The next login updates the user's prefix. Does not rebuild Darling.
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
# install.sh looks again, but only after everything was copied.
# shellcheck disable=SC2016 # the remote shell expands these
idle='if p=$(pgrep -f "bash /usr/local/bin/sugarplum-session$"); then
    echo "A Sugarplum session is running (pid $p). Log out first." >&2
    exit 1
fi'
no_session() { "$here/vm-ssh.sh" "$idle" || exit 1; }
vm_make_current 'just deploy' no_session
vm_run_locked 'set -e
cd ~/sugarplum-work
bash stage/sugarplum-vm-sddm-session.sh install
cd /opt/sugarplum/payload
sha256sum bin/* overlays/usr/lib/libsugarplum-layer-readback.dylib'
