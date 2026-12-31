# launchd runs this with the program of one of the font daemons, fontd or fontworker.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-fonts-shim.dylib
exec "$@"
