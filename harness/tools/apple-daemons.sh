#!/usr/bin/env bash
# apple-daemons.sh OUT: collects Big Sur's daemons that we run into OUT, with their jobs and sandbox profiles, as they were
# extracted from the installer. runtime/image.py takes the Intel part of each for the system image, and checks it.
set -euo pipefail
[[ $# -eq 1 && -n $1 ]] || { echo "Usage: $0 OUT" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
root=$("$repo/harness/tools/launchservicesd-root.sh")
probe=$repo/media/lsd-probe/out/20G1443__MacOS icons=$repo/media/icons/out/20G1443__MacOS
system=System/Library
# iconservicesagent has a second job of the same name in LaunchDaemons, which runs it as root.
files=("$root/$system/CoreServices/launchservicesd"
    "$probe"/{usr/libexec/lsd,usr/sbin/filecoordinationd,"$system"/LaunchDaemons/com.apple.{lsd,FileCoordination}.plist}
    "$icons/$system"/CoreServices/iconservices{agent,d}
    "$icons/$system"/{LaunchAgents/com.apple.iconservices.iconservicesagent,LaunchDaemons/com.apple.iconservices.iconservicesd}.plist
    "$icons/$system"/Sandbox/Profiles/{system,com.apple.iconservicesagent,com.apple.iconservicesd}.sb)
rm -rf "$1"
mkdir -p "$1"
for file in "${files[@]}"; do
    mode=0755
    if [[ $file == *.plist || $file == *.sb ]]; then mode=0644; fi
    install -m "$mode" "$file" "$1/"
done
