#!/usr/bin/env bash
# VM side: installs what is staged in ~/sugarplum-work for everybody on the VM, so that the payload, the system image and
# /opt/sugarplum/current belong together. `just vm-test` runs it before each mode, and `just deploy` and `just vm-bootstrap --prefixes`
# too, always with the VM's lock. If everything is installed already, that takes some seconds. It does not restart SDDM, and changes no
# prefix.
#   sugarplum-vm-install.sh [PAYLOAD]       with runtime/install.sh and Apple's staged files. PAYLOAD is another one than stage/payload
#                                           (sugarplum-vm-image-update.sh)
#   sugarplum-vm-install.sh update FOLDER   with `sugarplum update --from FOLDER`, as a user does it. It needs our Debian package
#   sugarplum-vm-install.sh package DEB     installs that package, and then its files with `sugarplum update`
#   sugarplum-vm-install.sh uninstall       removes it again. The users' prefixes and the package stay
# `sugarplum update` leaves Apple's files and the key as they are. Where there are none yet, or others than the staged ones, these two run
# install.sh for them first.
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

install_all() { # PAYLOAD [OPTION...]
    local key=$work/secrets/dsmos-key
    if [[ ! -s $key ]]; then echo "$key is missing; run harness/vm/vm-stage-dsmos-key.sh on the Mac" >&2; exit 1; fi
    link_apple_files
    sudo -A bash "$1/runtime/install.sh" install --payload "$1" --apple "$work/media" --key "$key" "${@:2}"
    # The session's files from before the project had its name.
    sudo -A rm -f /usr/local/share/wayland-sessions/aqua4darling.desktop /usr/local/bin/aqua4darling-session /etc/sddm.conf.d/aqua4darling.conf
}
# Fails if the key or one of Apple's files that are staged is not the installed one. What is not staged is not compared. The payload's
# install.sh has the names, and compares all contents then. Here the signatures stand for the trees that have one, and the size and the
# UUID for the cache, which has 2.4 GB.
staged_is_installed() { # PAYLOAD
    local installed=/opt/sugarplum/apple/20G1443 name apple_trees apple_signatures apple_daemons cache
    eval "$(sed -nE '/^apple_[a-z]+=\(/{:more; /\)$/!{N; b more}; p}; /^cache=/p' "$1/runtime/install.sh")"
    link_apple_files
    # Only root may have to be able to read it, and cmp -s says nothing.
    if [[ -s $work/secrets/dsmos-key ]]; then sudo -A cmp -s "$work/secrets/dsmos-key" /etc/sugarplum/dsmos-key || return 1; fi
    for name in "${apple_signatures[@]}" "${apple_daemons[@]}"; do
        if [[ -e $work/media/$name ]]; then cmp -s "$work/media/$name" "$installed/$name" || return 1; fi
    done
    for name in "${apple_trees[@]}"; do
        if [[ -d $work/media/$name && ! -e $work/media/$name.sig ]]; then
            diff -rq --no-dereference "$work/media/$name/" "$installed/$name/" > /dev/null 2>&1 || return 1
        fi
    done
    if [[ -e $work/media/$cache ]]; then [[ $(id_of_cache "$work/media/$cache") == "$(id_of_cache "$installed/$cache")" ]] || return 1; fi
}
id_of_cache() { stat -L -c %s "$1" 2>/dev/null && od -An -tx1 -j88 -N16 "$1"; } # FILE
# What `sugarplum update` needs, and only a setup or install.sh brings.
install_first() { # PAYLOAD [OPTION...]
    if [[ ! -d /opt/sugarplum/apple/20G1443 || ! -s /etc/sugarplum/dsmos-key ]]; then
        echo "install: Apple's files or the key are not installed yet, so install.sh installs everything first"
    elif ! staged_is_installed "$1"; then
        echo "install: the staged files of Apple's or the staged key are not the installed ones, so install.sh installs everything first"
    else
        return 0
    fi
    install_all "$@"
}
usage() { echo "Usage: ${0##*/} [PAYLOAD | update FOLDER | package DEB | uninstall]" >&2; exit 2; }

case ${1:-} in
    update | package) [[ $# == 2 && $2 == /* ]] || usage ;;
    *) (($# < 2)) || usage ;;
esac
stop_own_darlings
# `sugarplum` runs as root here: it would call sudo without SUDO_ASKPASS, and over ssh there is no terminal to ask on.
case ${1:-} in
    uninstall) sudo -A bash "$stage/payload/runtime/install.sh" uninstall ;;
    update)
        install_first "$2" --development
        sudo -A sugarplum update --from "$2" ;;
    package)
        # Of the same commit there can be several packages with the same version, and one of an older tree is wanted too.
        sudo -A env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends --reinstall --allow-downgrades "$2"
        install_first /usr/lib/sugarplum/payload
        sudo -A sugarplum update ;;
    *) install_all "${1:-$stage/payload}" --development ;;
esac
