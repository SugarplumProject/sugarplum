#!/usr/bin/env bash
# VM side: installs what is staged in ~/sugarplum-work for everybody on the VM (runtime/install.sh, with sudo), so that the payload, the
# system image and /opt/sugarplum/current belong together. `just vm-test` runs it before each mode, and `just deploy` and
# `just vm-bootstrap --prefixes` too, always with the VM's lock. If everything is installed already, that takes some seconds. It
# does not restart SDDM, and changes no prefix.
#   sugarplum-vm-install.sh [PAYLOAD]    PAYLOAD is another one than stage/payload (sugarplum-vm-image-update.sh)
#   sugarplum-vm-install.sh uninstall    removes it again. The users' prefixes stay
# install.sh refuses while somebody has a session, and to switch to another image while a Darling of one runs. A runner that was killed can leave its Darling, so
# those of the harness's own prefixes are shut down first. No other is touched: neither that of a session, nor one of /usr/local,
# which runners of older working trees use.
set -Eeuo pipefail
umask 022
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
# Where install.sh looks for Apple's files. The trees are where harness/vm/vm-bootstrap.sh staged them.
link_apple_files() {
    local tree
    mkdir -p "$work/media/apps"
    for tree in ui opencl core finder-icons; do
        ln -sfn "../stage/bootstrap/$tree" "$work/media/$tree"
        ln -sfn "../stage/bootstrap/$tree.sig" "$work/media/$tree.sig"
    done
    ln -sfn ../../stage/media/20G1443/root/System/Applications/Calculator.app "$work/media/apps/Calculator.app"
    ln -sfn ../../stage/textedit/TextEdit.app "$work/media/apps/TextEdit.app"
}

stop_own_darlings
if [[ ${1:-} == uninstall ]]; then
    sudo -A bash "$stage/payload/runtime/install.sh" uninstall
    exit
fi
payload=${1:-$stage/payload} key=$work/secrets/dsmos-key
if [[ ! -s $key ]]; then echo "$key is missing; run harness/vm/vm-stage-dsmos-key.sh on the Mac" >&2; exit 1; fi
link_apple_files
sudo -A bash "$payload/runtime/install.sh" install --payload "$payload" --apple "$work/media" --key "$key"
# The session's files from before the project had its name.
sudo -A rm -f /usr/local/share/wayland-sessions/aqua4darling.desktop /usr/local/bin/aqua4darling-session /etc/sddm.conf.d/aqua4darling.conf
