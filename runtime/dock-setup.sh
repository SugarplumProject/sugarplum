#!/usr/bin/env bash
# Sourced before Darling boots: writes the Dock's preferences, with one tile, and the environment in which RunningBoard starts
# apps, for the user who runs this. Those apps are on Apple's SkyLight: the Mach relay has to run before the first one starts.
# The caller supplies DPREFIX, logs and sock. dock_magnify=1 gives a Dock that magnifies its tiles.
# Calculator's logs are in $logs/calculator. RunningBoard appends to app.log, so a second Calculator of the same session is in
# there too.
# SUGARPLUM_RUNTIME_RENDER_SERVER=1 leaves the readback library out of that environment. RunningBoard has only the one, so this is
# for every app that it starts, from the Dock or from Finder, and not for Calculator alone. Dock and Finder themselves are not
# started by it (desktop.sh).
# shellcheck disable=SC2154
# shellcheck source=runtime/apps.sh
source "${BASH_SOURCE[0]%/*}/apps.sh"
# shellcheck source=runtime/skylight.sh
source "${BASH_SOURCE[0]%/*}/skylight.sh"
prefs=$DPREFIX/Users/$(id -un)/Library/Preferences
mkdir -p "$prefs"
python3 -I - "$prefs/com.apple.dock.plist" "${dock_magnify:-}" <<'PY'
import plistlib, sys
plist = {
    "persistent-apps": [
        {
            "tile-data": {
                "file-data": {
                    "_CFURLString": "/System/Applications/Calculator.app",
                    "_CFURLStringType": 0,
                },
                "file-label": "Calculator",
                "bundle-identifier": "com.apple.calculator",
            },
            "tile-type": "file-tile",
        }
    ],
    "persistent-others": [],
    "show-recents": False,
    "mod-count": 1,
    "version": 1,
}
if sys.argv[2]:
    plist |= {"magnification": True, "tilesize": 48, "largesize": 96}
with open(sys.argv[1], "wb") as f:
    plistlib.dump(plist, f)
PY
mkdir -p "$DPREFIX/var/db" "$logs/calculator"
readback_setup "$logs/calculator"
cat > "$DPREFIX/var/db/sugarplum-runningboard.env" <<EOF
HOME=/Users/$(id -un)
USER=$(id -un)
LOGNAME=$(id -un)
PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
STUB_VERBOSE=1
SUGARPLUM_LOG=info,${SUGARPLUM_RUNTIME_APP_LOG:-sugarplum_layer_readback=debug,sugarplum_presenter=debug}
$(printf '%s\n' "${readback_env[@]}")
SUGARPLUM_RBS_CHILD_LOG=/Volumes/SystemRoot$logs/calculator/app.log
DYLD_PRINT_LIBRARIES=1
DYLD_SHARED_REGION=private
DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld
DARLING_DYLD_CACHE_PROBE_IMAGE=$calc:$apple_skylight
OBJC_DISABLE_PREOPTIMIZATION=YES
DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/lib/libaqua-app-metadata-test.dylib$db_inserts$readback_inserts
EOF
if ((${#os_log_env[@]})); then printf '%s\n' "${os_log_env[@]}" >> "$DPREFIX/var/db/sugarplum-runningboard.env"; fi
chmod 644 "$DPREFIX/var/db/sugarplum-runningboard.env"
