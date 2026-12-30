# launchd runs this instead of the render server, which hosts the one in Big Sur's QuartzCore. So it gets its libraries from Big Sur's
# cache, as a daemon does.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib
# CoreImage's compiler, and Apple's SkyLight with what it needs, as in the images of an app (apps.sh and skylight.sh).
export DARLING_DYLD_CACHE_PROBE_IMAGE=$DARLING_DYLD_CACHE_PROBE_IMAGE:/usr/lib/libFosl_dynamic.dylib:/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:/System/Library/PrivateFrameworks/WatchdogClient.framework/Versions/A/WatchdogClient:/System/Library/PrivateFrameworks/login.framework/login
# QuartzCore's own messages go where the job's do.
export QUARTZCORE_LOG_FILE=stderr
exec /usr/local/libexec/sugarplum-render-server
