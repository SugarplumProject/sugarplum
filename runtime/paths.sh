#!/usr/bin/env bash
# Sourced by the scripts here: where everything is that they read and write. A caller that has it elsewhere sets the variable
# first. All are absolute paths, and exported for the scripts that one of these starts.
#   SUGARPLUM_RUNTIME_PAYLOAD  our files, which nobody who is logged in can change:
#       runtime/         these scripts
#       bin/             sugarplum-windowserver, sugarplum-mach-relay
#       images/          the lists of the libraries that the apps take from Big Sur's cache
#       overlays/, finder-overlay/, shims/   our libraries for the prefix
#       darling/         dyld-cache-probe, its libdyld and iokitd-patched, which replace Darling's in the prefix
#       darling-archive.sha256   the hash of the Darling archive that is installed
#   SUGARPLUM_RUNTIME_APPLE    Apple's files, from Big Sur 20G1443:
#       dyld/            the shared cache
#       daemons/         launchservicesd, lsd, filecoordinationd and the icon services, with their jobs and profiles
#       ui/, opencl/, core/, finder-icons/   what a prefix gets, each with its signature in a .sig file next to it
#       apps/            Calculator.app, TextEdit.app
#   SUGARPLUM_RUNTIME_KEY      the DSMOS key
#   SUGARPLUM_RUNTIME_PREFIX   the Darling prefix of the user's session
#   SUGARPLUM_RUNTIME_STATE    what a session leaves: logs/session-<stamp>.XXXXXX/, and in session/ the link `current` to the
#                              latest of them, windowserver.sock and windowserver.pid
#   SUGARPLUM_RUNTIME_DARLING_ROOT   the installed Darling's system directory
export SUGARPLUM_RUNTIME_PAYLOAD="${SUGARPLUM_RUNTIME_PAYLOAD:-/opt/sugarplum/payload}"
export SUGARPLUM_RUNTIME_APPLE="${SUGARPLUM_RUNTIME_APPLE:-/opt/sugarplum/apple/20G1443}"
export SUGARPLUM_RUNTIME_KEY="${SUGARPLUM_RUNTIME_KEY:-/etc/sugarplum/dsmos-key}"
export SUGARPLUM_RUNTIME_PREFIX="${SUGARPLUM_RUNTIME_PREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/sugarplum/prefix}"
export SUGARPLUM_RUNTIME_STATE="${SUGARPLUM_RUNTIME_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/sugarplum}"
export SUGARPLUM_RUNTIME_DARLING_ROOT="${SUGARPLUM_RUNTIME_DARLING_ROOT:-/usr/local/libexec/darling}"
