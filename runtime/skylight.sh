#!/usr/bin/env bash
# Sourced: what puts an app on Apple's own SkyLight, and the keyboard layout that the apps have there. The caller supplies
# $DPREFIX.
# shellcheck disable=SC2034
# What an app adds to its image list to get Apple's SkyLight. SkyLight itself opens login by the short name, and the cache probe
# matches exact paths: with only the Versions/A name of the other lists, it gets Darling's stub, which has no LFVolume class, and
# then so does SystemAdministration, which TimeMachine.menu needs.
apple_skylight=/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight
apple_skylight+=:/System/Library/PrivateFrameworks/WatchdogClient.framework/Versions/A/WatchdogClient:/System/Library/PrivateFrameworks/login.framework/login
# Choose the apps' keyboard layout, an XKB name, in the prefix's HIToolbox preferences. Refuses a folder that is not inside
# $DPREFIX once links are followed. Call it while Darling is down.
apple_skylight_keyboard_layout() { # LAYOUT
    local prefix preferences parent
    [[ -n ${DPREFIX:-} ]] || { echo 'ERROR: DPREFIX is not set: not writing any keyboard layout' >&2; return 1; }
    prefix=$(cd -P -- "$DPREFIX" && pwd -P) || return 1
    preferences=$prefix/Users/$(id -un)/Library/Preferences
    # What is there of the path decides where mkdir would make the rest.
    parent=$preferences
    while [[ ! -e $parent && ! -L $parent ]]; do parent=${parent%/*}; done
    parent=$(cd -P -- "$parent" && pwd -P) || return 1
    if [[ $parent != "$prefix" && $parent != "$prefix"/?* ]]; then
        echo "ERROR: $parent is not inside $prefix: not writing any keyboard layout" >&2
        return 1
    fi
    mkdir -p -- "$preferences" || return 1
    python3 -I "${BASH_SOURCE[0]%/*}/keyboard-layout.py" "$1" "$preferences"
}
