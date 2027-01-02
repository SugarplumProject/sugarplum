#!/usr/bin/env bash
# Sourced by the scripts here: where everything is that they read and write. A caller that has it elsewhere sets the variable
# first. All are absolute paths, and exported for the scripts that one of these starts.
#   SUGARPLUM_RUNTIME_PAYLOAD  our files, which nobody who is logged in can change:
#       runtime/         these scripts, and what the system image is made with: image.py, image.manifest and image/
#       bin/             sugarplum-windowserver, sugarplum-mach-relay, sugarplum-render-server
#       images/          the lists of the libraries that the apps take from Big Sur's cache
#       overlays/, finder-overlay/, shims/   our libraries for the image
#       darling/         darling.tar.zst, which is Darling built for /opt/sugarplum/current, and dyld-cache-probe with its libdyld,
#                        which replace Darling's in the image
#     Installed, this is a link to versions/<ID> beside it, which has all of that and what install.sh adds:
#       image-id         the ID of the image that it made from all of this
#       development      only if it was installed with --development, as `sugarplum update --from FOLDER` does: a line with the folder that
#                        it came from
#       name             only if it was installed with --name: a line with the name
#     Beside the link are others, which only install.sh changes: payload.previous to the version before, chosen to the one to go back to
#     while a temporary version is in use, and payload.before for a moment during a switch
#   SUGARPLUM_RUNTIME_APPLE    Apple's files, from Big Sur 20G1443:
#       dyld/            the shared cache
#       daemons/         launchservicesd, lsd, filecoordinationd, appleeventsd, the icon services, CVMServer and CVMCompiler as Apple ships
#                        them, with their jobs and profiles, and the jobs of the font daemons
#       ui/, opencl/, core/, finder-icons/   what an image gets, each with its signature in a .sig file next to it
#       apps/            Calculator.app, TextEdit.app
#   SUGARPLUM_RUNTIME_KEY      the DSMOS key
#   SUGARPLUM_RUNTIME_PREFIX   the Darling prefix of the user's session
#   SUGARPLUM_RUNTIME_STATE    what a session leaves: logs/session-<stamp>.XXXXXX/, and in session/ the link `current` to the
#                              latest of them, windowserver.sock and windowserver.pid
#   SUGARPLUM_RUNTIME_CURRENT  the link to the system image that is in use (image.py). Darling finds its own files through
#                              /opt/sugarplum/current alone, so another place is only for tests
#   SUGARPLUM_RUNTIME_DARLING_ROOT   the system directory in there, which the prefixes are on
# It also puts the image's programs first in PATH, so that `darling` is the one of the image.
export SUGARPLUM_RUNTIME_PAYLOAD="${SUGARPLUM_RUNTIME_PAYLOAD:-/opt/sugarplum/payload}"
export SUGARPLUM_RUNTIME_APPLE="${SUGARPLUM_RUNTIME_APPLE:-/opt/sugarplum/apple/20G1443}"
export SUGARPLUM_RUNTIME_KEY="${SUGARPLUM_RUNTIME_KEY:-/etc/sugarplum/dsmos-key}"
export SUGARPLUM_RUNTIME_PREFIX="${SUGARPLUM_RUNTIME_PREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/sugarplum/prefix}"
export SUGARPLUM_RUNTIME_STATE="${SUGARPLUM_RUNTIME_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/sugarplum}"
export SUGARPLUM_RUNTIME_CURRENT="${SUGARPLUM_RUNTIME_CURRENT:-/opt/sugarplum/current}"
export SUGARPLUM_RUNTIME_DARLING_ROOT="${SUGARPLUM_RUNTIME_DARLING_ROOT:-$SUGARPLUM_RUNTIME_CURRENT/libexec/darling}"
# Scripts that source this start others that do so too.
if [[ $PATH != "$SUGARPLUM_RUNTIME_CURRENT/bin:"* ]]; then export PATH=$SUGARPLUM_RUNTIME_CURRENT/bin:$PATH; fi
