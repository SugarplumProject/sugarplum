# launchd runs this with the program and arguments of iconservicesagent, which draws the icons.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
# It draws on the CPU through OpenCL, like the apps, for which it has the last of these libraries.
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-icons-shim.dylib:/usr/local/libexec/libapple-icons-cache.dylib:/usr/lib/libsugarplum-software-opencl.dylib
# Apple's libquarantine needs a Darwin kernel policy (ENOPOLICY on Darling).
export DARLING_DYLD_CACHE_PROBE_IMAGE=${DARLING_DYLD_CACHE_PROBE_IMAGE//:\/usr\/lib\/system\/libquarantine.dylib/}
# CoreImage's compiler. Without it the agent crashes when it scales the picture on a document's icon.
export DARLING_DYLD_CACHE_PROBE_IMAGE=$DARLING_DYLD_CACHE_PROBE_IMAGE:/usr/lib/libFosl_dynamic.dylib
if [[ $icon_services_debug == 1 ]]; then export OS_ACTIVITY_MODE=debug; fi
echo "Starting $* pid=$$" >&2
exec "$@"
