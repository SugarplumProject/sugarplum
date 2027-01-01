#!/usr/bin/env bash
# VM side: goes back from the temporary version that `just vm-test` installed to the one that was chosen on the VM. vm-lock-holder.sh runs
# it at the end of each run and, for a run that ended without that, at the start of the next one. It first shuts down the Darlings that
# the run left in the harness's own prefixes, or install.sh would refuse. No other is touched: neither that of a session, nor one of
# /usr/local, which runners of older working trees use.
# Sourced, it only gives stop_own_darlings (sugarplum-vm-install.sh).
work=${SUGARPLUM_HARNESS_WORK:-$HOME/sugarplum-work}
stage=$work/stage
export SUDO_ASKPASS=$stage/vm-askpass.sh
proc=${proc:-/proc} # tests override it

# Sets darling_exe and darling_prefix if PID is the server of a Darling of an image that has a prefix of the harness.
own_darling() { # PID
    local words
    darling_exe=$(sudo -A readlink "$proc/$1/exe") || return 1
    mapfile -d '' -t words 2>/dev/null < "$proc/$1/cmdline" || return 1
    darling_prefix=${words[1]:-}
    [[ $darling_exe == /opt/sugarplum/images/*/bin/darlingserver* && $darling_prefix == "$work"/prefix-* &&
        ${darling_prefix#"$work"/} =~ ^prefix-[A-Za-z0-9.-]+$ ]]
}
stop_own_darlings() {
    local pid i
    for pid in $(pgrep -x darlingserver || true); do
        own_darling "$pid" || continue
        echo "install: a run left the Darling of $darling_prefix (pid $pid): shutting it down"
        # That of the same image.
        DPREFIX=$darling_prefix timeout -k 2 10 "${darling_exe%/*}/darling" shutdown < /dev/null || true
        for ((i = 0; i < 50; i++)); do [[ -e $proc/$pid ]] || break; sleep .2; done
    done
}
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then return 0; fi

set -Eeuo pipefail
umask 022
# Without the link there is nothing to do. And if `payload` is a folder, an install.sh that did not know versions has installed since: the
# next one puts that in order.
[[ -L /opt/sugarplum/chosen && -L /opt/sugarplum/payload ]] || exit 0
stop_own_darlings
# The one in use knows `back`, since it has made the link.
sudo -A bash /opt/sugarplum/payload/runtime/install.sh back
