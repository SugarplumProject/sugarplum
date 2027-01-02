#!/usr/bin/env bash
# Apple's files that the builds, the VM and the tools here use: media/20G1443, as `sugarplum extract --extras` writes it.
#   harness/tools/media.sh extract [INSTALLER]   makes it from the user's own Big Sur 11.7.11 (20G1443) installer: `just extract-media`
#   harness/tools/media.sh check                 says whether it is there, and exits 1 with what to do if it is not
# INSTALLER is InstallAssistant.pkg, SharedSupport.dmg, or a USB stick or image made by createinstallmedia. Default:
# SUGARPLUM_HARNESS_INSTALLER, then InstallAssistant.pkg in the repository. It is only read.
# `sugarplum extract` compares the files with the ones that Apple shipped before the folder gets its name, so what `check` looks for is
# that each of its folders is there. Nothing here removes or changes a folder that exists. Needs 4 GB.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
build=20G1443
media=$root/media/$build
trees=(dyld daemons ui opencl core finder-icons wallpaper menu-bar apps extras)

# Whether media/ is what the scripts before `sugarplum extract` wrote, which nothing reads any more.
old_layout() { [[ -e $media/root || -e $media/ui-resources || -e $media/manifest.txt ]]; }

state() { # what is wrong with the folder, or nothing
    local tree missing=() old=()
    if old_layout; then
        for tree in "$build" lsd-probe icons; do
            if [[ -e $root/media/$tree ]]; then old+=("media/$tree"); fi
        done
        echo "media/$build has the layout of the scripts before \`sugarplum extract\`, which nothing reads any more. Remove ${old[*]} (first save what you put there yourself), then run: just extract-media INSTALLER"
    elif [[ ! -e $media ]]; then
        echo "there is no media/$build. Run: just extract-media INSTALLER"
    else
        for tree in "${trees[@]}"; do
            if [[ ! -d $media/$tree ]]; then missing+=("$tree"); fi
        done
        if ((${#missing[@]})); then
            echo "media/$build lacks ${missing[*]}. Remove media/$build, then run: just extract-media INSTALLER"
        fi
    fi
}

why=$(state)
case ${1:-}:$# in
    check:1)
        if [[ -n $why ]]; then echo "$why"; exit 1; fi
        echo "media/$build is complete" ;;
    extract:1 | extract:2)
        if [[ -z $why ]]; then echo "media/$build is complete, so there is nothing to extract"; exit 0; fi
        if [[ -e $media ]]; then echo "ERROR: $why" >&2; exit 1; fi
        installer=${2:-${SUGARPLUM_HARNESS_INSTALLER:-$root/InstallAssistant.pkg}}
        [[ -e $installer ]] || { echo "ERROR: there is no installer $installer (name it, or set SUGARPLUM_HARNESS_INSTALLER)" >&2; exit 1; }
        installer=$(realpath "$installer")
        mkdir -p "$root/media"
        exec "$root/scripts/in-submodule.sh" rust cargo run --release -p sugarplum-installer-cli -- extract --extras --out "$media" "$installer" ;;
    *) echo "Usage: $0 extract [INSTALLER] | check" >&2; exit 2 ;;
esac
