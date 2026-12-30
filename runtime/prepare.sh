#!/usr/bin/env bash
# Gets the prefix of the user's session ready. The launcher runs it at every login, before the compositor starts: it makes the
# prefix if there is none, moves away what in it hides a file of the system image (prefix.sh), and writes what the daemons need in it
# (daemons.sh).
# If nothing has changed, it only writes some small files. It never reads the image as a whole, or the shared cache.
# On SIGTERM, SIGHUP or SIGINT it stops all that it started and removes the prefix that it was making. What it could not remove,
# since it was killed or the machine went down, it removes the next time.
# It has the locks of a session (sugarplum-session.sh) for as long as it or anything of its work runs: those of the launcher, which
# are its descriptors 8 and 9 then, or its own if it is run alone. So it fails while the user has a session, and there is no
# second one of it, also not after its launcher was killed.
set -Eeuo pipefail
umask 022
# shellcheck source=runtime/prefix.sh
source "${BASH_SOURCE[0]%/*}/prefix.sh"
prefix=$SUGARPLUM_RUNTIME_PREFIX

# The work is done by a second one of these, so that this one can act on a signal in the middle of it. The kernel kills it when
# this one ends (setpriv), but not if that was before it had asked for that.
if [[ ${1:-} == work ]]; then
    [[ $PPID == "$2" ]] || exit 1
    # shellcheck source=runtime/daemons.sh
    source "${BASH_SOURCE[0]%/*}/daemons.sh"
    # shellcheck source=runtime/relay.sh
    source "${BASH_SOURCE[0]%/*}/relay.sh"
    # shellcheck source=runtime/render-server.sh
    source "${BASH_SOURCE[0]%/*}/render-server.sh"
    prefix_ensure "$prefix"
    # A session that was killed leaves Darling running, and the jobs of its Mach relay and its render server behind.
    prefix_shutdown "$prefix" >/dev/null 2>&1 || true
    relay_remove "$prefix"
    render_server_remove "$prefix"
    prefix_prepare "$prefix"
    exit 0
fi

is_open_as() { # FILE DESCRIPTOR
    [[ -e $1 && $(stat -L -c %i "/dev/fd/$2" 2>/dev/null) == "$(stat -c %i "$1" 2>/dev/null)" ]]
}
user_lock=$SUGARPLUM_RUNTIME_STATE/session/lock install_lock=${SUGARPLUM_RUNTIME_PAYLOAD%/*}/lock
(umask 077; mkdir -p "${user_lock%/*}" "${prefix%/*}")
if ! is_open_as "$user_lock" 9; then exec 9>> "$user_lock"; fi
# This succeeds if the launcher has locked it through the same descriptor.
flock -n 9 || { echo 'prepare: this user has a session, or another prepare.sh is running' >&2; exit 1; }
# A payload that is not installed has none.
if [[ -e $install_lock ]]; then
    if ! is_open_as "$install_lock" 8; then exec 8< "$install_lock"; fi
    flock -s -n 8 || { echo 'prepare: Sugarplum is being installed or removed' >&2; exit 1; }
fi
# install.sh replaces the payload and switches the image one after the other. If it was cut short in between, they do not match.
image=$(prefix_image)
if [[ $(cat "$SUGARPLUM_RUNTIME_PAYLOAD/image-id" 2>/dev/null) != "$image" ]]; then
    echo "prepare: the system image $image is not the one of the installed files: an update was cut short. Install Sugarplum again (install.sh)" >&2
    exit 1
fi

descendants() { # PID: it and all that it started, also indirectly
    ps -A -o pid=,ppid= | awk -v root="$1" '
        { parent[$1] = $2 }
        END { for (pid in parent) { p = pid; while (p != root && p in parent && parent[p] != p) p = parent[p]; if (p == root) print pid } }'
}
worker=
# shellcheck disable=SC2329,SC2317 # run by the traps
stop() {
    local pids i
    trap '' TERM HUP INT
    # The signal can come after the worker was started and before $worker is set.
    worker=${worker:-${!:-}}
    echo 'prepare: stopped by a signal'
    if [[ -n $worker ]]; then
        mapfile -t pids < <(descendants "$worker")
        kill -TERM "${pids[@]}" 2>/dev/null || true
        for ((i = 0; i < 50; i++)); do
            kill -0 "${pids[@]}" 2>/dev/null || break
            sleep .1
        done
        kill -KILL "${pids[@]}" 2>/dev/null || true
    fi
    prefix_remove_copies "$prefix" || true
    exit 143
}
trap stop TERM HUP INT
prefix_remove_copies "$prefix"
setpriv --pdeathsig KILL bash "${BASH_SOURCE[0]}" work "$$" &
worker=$!
status=0
wait "$worker" || status=$?
if ((status)); then
    prefix_remove_copies "$prefix" || true
    echo "prepare: failed with status $status after $SECONDS s"
    exit "$status"
fi
echo "prepare: ready after $SECONDS s"
