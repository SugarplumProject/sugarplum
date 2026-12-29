# launchd runs this instead of launchservicesd.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-lsd-shim.dylib
exec /System/Library/CoreServices/launchservicesd
