#!/usr/bin/env bash
# `just vm-run 'COMMAND'`: runs COMMAND on the Debian VM under the VM's lock (vm-lock.sh), like a test. For runners and other
# scripts started by hand: no `just vm-test` starts while it runs. Builds and stages nothing (`just vm-stage` does). What COMMAND
# leaves running in its session is ended with it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=vm-env.sh
. "$here/vm-env.sh"
vm_select_env
vm_require debian
[[ $# -eq 1 && -n $1 ]] || vm_die "usage: just vm-run 'COMMAND'"
# shellcheck source=vm-lock.sh
. "$here/vm-lock.sh"
trap vm_unlock EXIT
vm_lock "$1" || exit 1
vm_run_locked "$1"
