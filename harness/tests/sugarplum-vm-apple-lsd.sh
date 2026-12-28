#!/usr/bin/env bash
# Configure Apple's process manager and file coordination daemon for native events, SDDM, Finder and Dock.
# runtime/daemons.sh installs them. just vm-test and just vm-stage stage the daemons, RunningBoard and the shims.
# The session case prepares its prefix without starting a second compositor.
set -Eeuo pipefail
umask 022
work=$HOME/sugarplum-work
stage=$work/stage
# shellcheck source=harness/tests/sugarplum-vm-runtime.sh
source "$stage/sugarplum-vm-runtime.sh"
# Each mode assembles its own prefix from scratch with the layer it needs (runtime/prefix.sh).
prefix=$work/prefix-apple-session
layer=base
# 1 for a mode that also runs Big Sur's lsd, which keeps the LaunchServices database. The others have none.
database=0
case ${1:-native-events} in
    native-events|paired|calculator|layout-de|textedit-windows|scroll)
        # The daemon, its job and the shims are installed below, as for every other mode: an app in a prefix without them
        # would wait for launchservicesd forever.
        runner=native-events
        layer=finder
        prefix=$work/prefix-apple-skylight
        if [[ ${1:-native-events} != native-events ]]; then export SUGARPLUM_HARNESS_MODE=$1; fi
        # The open panel asks for the file extensions of TextEdit's types, which are in the database.
        if [[ ${SUGARPLUM_HARNESS_MODE:-} == textedit-windows ]]; then database=1; fi ;;
    session) runner=session ;;
    db|icons|dock-launch|desktop)
        layer=finder
        prefix=$work/prefix-apple-$1
        if [[ $1 == desktop ]]; then set -- dock-launch; fi
        runner=dock
        database=1 ;;
    finder|finder-folder|finder-browse|menus|menu-perf|dock|lifecycle|bundles)
        layer=finder
        prefix=$work/prefix-apple-lsd-finder
        runner=finder
        if [[ $1 == dock || $1 == lifecycle || $1 == bundles ]]; then runner=dock; fi ;;
    *) exit 2 ;;
esac
# The daemons, their jobs and the shims are in the image, so there is nothing to install.
if [[ -n ${SUGARPLUM_HARNESS_IMAGE:-} ]]; then
    [[ $database == 0 && $runner != session ]] || { echo "$1 does not run from an image yet" >&2; exit 2; }
    export DPREFIX=$work/prefix-image
    if [[ $runner == native-events ]]; then exec bash "$stage/sugarplum-vm-native-events.sh"; fi
    exec bash "$stage/sugarplum-vm-$runner.sh" --apple-lsd "$1"
fi
# shellcheck source=runtime/daemons.sh
source "$payload/runtime/daemons.sh"
launchservicesd_extra_images=${SUGARPLUM_HARNESS_LSD_EXTRA_IMAGES:-}
daemons_check "$database"
[[ ! -L $prefix ]]
# shellcheck source=runtime/prefix.sh
source "$payload/runtime/prefix.sh"
# shellcheck source=harness/tests/sugarplum-vm-relay.sh
source "$stage/sugarplum-vm-relay.sh"
aqua_prefix_ensure "$layer" "$prefix"
export DPREFIX=$prefix
timeout -k 2 10 darling shutdown </dev/null >/dev/null 2>&1 || true
# A run that was killed leaves the Mach relay's job behind. The runners that use the relay install it again.
relay_uninstall "$prefix"
daemons_install "$prefix" "$database"
if [[ $runner == session ]]; then exit 0; fi
if [[ $runner != native-events ]]; then
    case $1 in
        # What the check of the icons mode reads are debug-level messages of both services (sugarplum-vm-check-icons.sh). In the
        # other prefixes they stay quiet unless SUGARPLUM_HARNESS_OS_LOG_DEBUG asks for them.
        icons) SUGARPLUM_RUNTIME_OS_LOG_DEBUG=1 daemons_install_icons "$prefix"
            daemons_install_apps "$prefix" ;;
        dock-launch) daemons_install_desktop "$prefix" ;;
        bundles|db) daemons_install_apps "$prefix" ;;
    esac
    if [[ $prefix == "$work/prefix-apple-desktop" ]]; then exit 0; fi
    exec bash "$stage/sugarplum-vm-$runner.sh" --apple-lsd "$1"
fi
marker=$(mktemp)
status=0
SUGARPLUM_HARNESS_MODE=${SUGARPLUM_HARNESS_MODE:-calculator} \
    bash "$stage/sugarplum-vm-native-events.sh" || status=$?
logs=$(find "$work/logs" -maxdepth 1 -type d -name 'native-events-*' -newer "$marker" | sort | tail -1)
rm -f "$marker"
if [[ -n $logs && -f $prefix$daemons_errlog ]]; then cp "$prefix$daemons_errlog" "$logs/apple-lsd.stderr"; fi
echo "APPLE_LSD status=$status logs=$logs"
exit "$status"
