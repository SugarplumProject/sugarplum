# launchd runs this instead of appleeventsd.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-appleevents-shim.dylib
# It would put itself into a sandbox, which Darling has not.
exec /System/Library/CoreServices/appleeventsd --server --nosandbox
