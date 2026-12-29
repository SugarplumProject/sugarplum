#!/usr/bin/env bash
# Sourced by the runners, first: gives them what is installed on the VM, in the places of runtime/paths.sh, so that a run tests what a
# user would have. `just vm-test` installs what is staged before each mode (sugarplum-vm-install.sh).
#   payload                               /opt/sugarplum/payload
#   SUGARPLUM_HARNESS_WINDOWSERVER_BIN    the compositor in there, which the helpers start and ask for pictures and window lists
# Only what a run leaves is in the harness's own folder, ~/sugarplum-work: logs/, session/ and the prefixes. A script that works on
# the user's session sets runtime_session=1 first, and gets the places of that for them.
#   harness_prefix NAME            gets the prefix ~/sugarplum-work/prefix-NAME ready and exports it as DPREFIX
#   harness_finder_test PREFIX     makes the folder that the tests of Finder open
#   harness_image                  prints which system image and which `darling` a run uses, for its log
# shellcheck disable=SC2034
work=${work:-${SUGARPLUM_HARNESS_WORK:-$HOME/sugarplum-work}}
stage=${stage:-$work/stage}
payload=/opt/sugarplum/payload
SUGARPLUM_HARNESS_WINDOWSERVER_BIN=$payload/bin/sugarplum-windowserver
unset "${!SUGARPLUM_RUNTIME_@}"
if [[ ${runtime_session:-0} != 1 ]]; then export SUGARPLUM_RUNTIME_STATE=$work; fi
if [[ ! -s $payload/runtime/paths.sh ]]; then echo "Sugarplum is not installed on this VM: just vm-test and just deploy do that" >&2; exit 1; fi
# shellcheck source=runtime/paths.sh
source "$payload/runtime/paths.sh"
export SUGARPLUM_RUNTIME_OS_LOG_DEBUG=${SUGARPLUM_HARNESS_OS_LOG_DEBUG:-0}
if [[ -n ${SUGARPLUM_HARNESS_APP_LOG:-} ]]; then export SUGARPLUM_RUNTIME_APP_LOG=$SUGARPLUM_HARNESS_APP_LOG; fi
# shellcheck source=runtime/prefix.sh
source "$payload/runtime/prefix.sh"
# shellcheck source=runtime/daemons.sh
source "$payload/runtime/daemons.sh"
# shellcheck source=runtime/relay.sh
source "$payload/runtime/relay.sh"
# shellcheck source=runtime/render-server.sh
source "$payload/runtime/render-server.sh"
launchservicesd_extra_images=${SUGARPLUM_HARNESS_LSD_EXTRA_IMAGES:-}
# shellcheck source=harness/tests/sugarplum-vm-trace.sh
source "$stage/sugarplum-vm-trace.sh"

harness_image() {
    local id darling
    id=$(basename "$(readlink -f "$SUGARPLUM_RUNTIME_CURRENT")")
    darling=$(command -v darling) || darling=none
    echo "IMAGE id=$id darling=$darling ($(readlink -f "$darling"))"
}

# What prepare.sh does for a login. Its Darling is down afterwards. Call it once the log of the run is open: it says what it had
# to move out of the way of the image.
harness_prefix() { # NAME
    local mask
    export DPREFIX=$work/prefix-$1
    harness_image
    # The runners' own, 077, is for their logs.
    mask=$(umask)
    umask 022
    prefix_ensure "$DPREFIX" || return 1
    # A run that was killed leaves its Darling, and the jobs of its Mach relay and its render server.
    prefix_shutdown "$DPREFIX" > /dev/null 2>&1 || true
    relay_remove "$DPREFIX"
    render_server_remove "$DPREFIX"
    prefix_prepare "$DPREFIX" || return 1
    umask "$mask"
    echo "PREFIX $DPREFIX is ready"
}

harness_finder_test() { # PREFIX
    local folder name
    folder=$1/Users/$(id -un)/FinderTest
    mkdir -p "$folder/Subfolder"
    for name in Alpha Bravo; do [[ -e $folder/$name.txt ]] || : > "$folder/$name.txt"; done
}
