#!/usr/bin/env bash
# Sourced by the runners, first: gives the scripts of runtime/ the harness's places instead of the installed ones, all in
# ~/sugarplum-work, and what only the harness has: the tracer and the system images. $payload is where those scripts are.
#   payload  stage/payload, which just vm-test and just vm-stage fill (vm_file_table in harness/vm/vm-current.sh)
#   apple    media/. Its links lead to the trees that harness/vm/vm-bootstrap.sh staged
#   key      secrets/dsmos-key
#   prefix   prefix-apple-desktop, for the session. The runners name theirs themselves
#   state    ~/sugarplum-work itself: logs/ and session/
# Run directly, `sugarplum-vm-runtime.sh SCRIPT ARGUMENT...` runs a script of runtime/ with these places.
# shellcheck disable=SC2034
work=${work:-$HOME/sugarplum-work}
stage=${stage:-$work/stage}
payload=$stage/payload
export SUGARPLUM_RUNTIME_PAYLOAD=$payload SUGARPLUM_RUNTIME_APPLE=$work/media SUGARPLUM_RUNTIME_KEY=$work/secrets/dsmos-key
export SUGARPLUM_RUNTIME_PREFIX=$work/prefix-apple-desktop SUGARPLUM_RUNTIME_STATE=$work
export SUGARPLUM_RUNTIME_OS_LOG_DEBUG=${SUGARPLUM_HARNESS_OS_LOG_DEBUG:-0}
if [[ -n ${SUGARPLUM_HARNESS_APP_LOG:-} ]]; then export SUGARPLUM_RUNTIME_APP_LOG=$SUGARPLUM_HARNESS_APP_LOG; fi

runtime_apple_link() { # NAME TARGET: a link in media/, or nothing if it is there
    local link=$SUGARPLUM_RUNTIME_APPLE/$1
    [[ $(readlink "$link" 2>/dev/null) == "$2" ]] || ln -sfn "$2" "$link"
}
mkdir -p "$SUGARPLUM_RUNTIME_APPLE/apps"
for tree in ui opencl core finder-icons; do
    runtime_apple_link "$tree" "../stage/bootstrap/$tree"
    runtime_apple_link "$tree.sig" "../stage/bootstrap/$tree.sig"
done
unset tree
runtime_apple_link apps/Calculator.app ../../stage/media/20G1443/root/System/Applications/Calculator.app
runtime_apple_link apps/TextEdit.app ../../stage/textedit/TextEdit.app

# shellcheck source=harness/tests/sugarplum-vm-trace.sh
source "$stage/sugarplum-vm-trace.sh"
# With SUGARPLUM_HARNESS_IMAGE the system is in the image, and the prefix starts empty.
# shellcheck source=harness/tests/sugarplum-vm-image.sh
source "$stage/sugarplum-vm-image.sh"
aqua_prefix_ensure_hook=
if [[ -n ${SUGARPLUM_HARNESS_IMAGE:-} ]]; then aqua_prefix_ensure_hook=image_prefix_ensure; fi

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then exec bash "$payload/runtime/$1" "${@:2}"; fi
