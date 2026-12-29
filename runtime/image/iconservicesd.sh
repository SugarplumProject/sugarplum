# launchd runs this with the program and arguments of iconservicesd, which keeps the icons.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-icons-shim.dylib
if [[ $icon_services_debug == 1 ]]; then export OS_ACTIVITY_MODE=debug; fi
echo "Starting $* pid=$$" >&2
exec "$@"
