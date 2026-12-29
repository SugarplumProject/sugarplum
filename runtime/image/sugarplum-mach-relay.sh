# launchd runs this instead of the Mach relay, which loads LaunchServices to report the front app. That must be the one that talks to
# Apple's launchservicesd, so the relay gets it from Big Sur's cache, as the apps do. Without that it would load Darling's own.
# It needs neither the libraries that a daemon starts with nor the switches of this run.
# shellcheck shell=bash
export DYLD_SHARED_REGION=private
export DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot/opt/sugarplum/apple/20G1443/dyld
export OBJC_DISABLE_PREOPTIMIZATION=YES
images=
while IFS= read -r image || [[ -n $image ]]; do
    images=${images:+$images:}$image
done < /usr/share/sugarplum/images/calculator-boundary-selection.txt
export DARLING_DYLD_CACHE_PROBE_IMAGE=$images
exec /usr/local/libexec/sugarplum-mach-relay
