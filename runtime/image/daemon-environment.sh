# Sourced by the wrappers of Apple's daemons, inside Darling, which has Bash 3.2: the environment in which a daemon gets its
# libraries from Big Sur's cache. No program may be started here or in a wrapper before the daemon, as it would get them too.
# shellcheck shell=bash
# shellcheck disable=SC1091,SC2034 # only a prefix has daemons.env, and the wrappers use icon_services_debug
export DYLD_SHARED_REGION=private
export DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot/opt/sugarplum/apple/20G1443/dyld
export OBJC_DISABLE_PREOPTIMIZATION=YES
# The switches of this run, which daemons.sh writes: OS_ACTIVITY_MODE, more images in extra_images, and icon_services_debug, which the
# wrappers of the icon services look at.
extra_images='' icon_services_debug=''
if [[ -e /private/var/db/sugarplum/daemons.env ]]; then source /private/var/db/sugarplum/daemons.env; fi
images=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit:/System/Library/PrivateFrameworks/RemoteViewServices.framework/Versions/A/RemoteViewServices
while IFS= read -r image || [[ -n $image ]]; do
    images=$images:$image
done < /usr/share/sugarplum/images/calculator-boundary-selection.txt
export DARLING_DYLD_CACHE_PROBE_IMAGE=$images${extra_images:+:$extra_images}
