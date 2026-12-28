#!/usr/bin/env bash
# Sourced: the image lists of TextEdit and Calculator, and how the apps and the session's own clients are started. Every app is
# on Apple's SkyLight. The caller supplies sock and DPREFIX, and for launch() attempt_dir and the app_pids array.
# SUGARPLUM_RUNTIME_APP_LOG adds SUGARPLUM_LOG filters for the apps.
# A caller that traces the apps defines trace_setup DIR, which sets trace_inserts (a suffix for DYLD_INSERT_LIBRARIES) and
# trace_env (arguments for `env`). Nothing is traced without it.
# shellcheck disable=SC2154,SC2034
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
# shellcheck source=runtime/os-log.sh
source "${BASH_SOURCE[0]%/*}/os-log.sh"
if ! declare -F trace_setup > /dev/null; then
    trace_setup() { trace_inserts='' trace_env=(); }
fi
core=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit:/System/Library/PrivateFrameworks/RemoteViewServices.framework/Versions/A/RemoteViewServices
selection=$core:/usr/lib/libFosl_dynamic.dylib:$(paste -sd: "$SUGARPLUM_RUNTIME_PAYLOAD/images/calculator-boundary-selection.txt")
calc=/System/Library/PrivateFrameworks/Calculate.framework/Versions/A/Calculate:/System/Library/PrivateFrameworks/OAuth.framework/Versions/A/OAuth:$selection
# readback_setup DIR: what an app needs beside $apple_skylight in its images. It sets
#   readback_inserts  the pixel readback library, which must come after the crash tracer, the library that lets HIToolbox read
#                     the keyboard layout, the one that adds the volumes outside the prefix to the mounted
#                     ones, the one that has OpenCL compile inside the app, for CoreImage, and the one that answers for what
#                     Darling lacks when an app saves over a file
#   readback_env      the readback library's socket, and its log in DIR
readback_setup() {
    readback_inserts=:/usr/lib/libsugarplum-layer-readback.dylib:/usr/lib/libsugarplum-preference-access.dylib:/usr/lib/libsugarplum-mounted-volumes.dylib:/usr/lib/libsugarplum-software-opencl.dylib:/usr/lib/libsugarplum-system-gaps.dylib
    readback_env=("SUGARPLUM_LAYER_READBACK_SOCKET=/Volumes/SystemRoot$sock" "SUGARPLUM_LAYER_READBACK_LOG_FILE=/Volumes/SystemRoot$1/layer-readback.log")
}
# database_setup: sets db_inserts, the library that lets an app read what the LaunchServices database knows of the system's
# bundles. It is empty if the prefix has no job for lsd: daemons.sh, which installs the job and the library, removes the job
# where there is to be no database.
database_setup() {
    db_inserts=
    # Without a prefix the path would be the host's, and macOS has that file.
    if [[ -n ${DPREFIX:-} && -s $DPREFIX/System/Library/LaunchDaemons/com.apple.lsd.plist ]]; then
        db_inserts=:/usr/local/libexec/libapple-db-shim.dylib
    fi
}
launch() {
    local name=$1 executable=$2 images=$3
    if [[ $executable != /System/Applications/* && $executable != /Volumes/SystemRoot/* ]]; then executable=/Volumes/SystemRoot$executable; fi
    shift 3
    local inserts=/usr/lib/libdarling_crash_trace.dylib:/usr/lib/libaqua-app-metadata-test.dylib
    trace_setup "$attempt_dir/trace" || return 1
    readback_setup "$attempt_dir"
    database_setup
    inserts+=$db_inserts$trace_inserts$readback_inserts
    echo "START $name"
    timeout -k 3 300 darling shell /usr/bin/env \
        STUB_VERBOSE=1 "SUGARPLUM_LOG=info${SUGARPLUM_RUNTIME_APP_LOG:+,$SUGARPLUM_RUNTIME_APP_LOG}" \
        DYLD_PRINT_LIBRARIES=1 "${os_log_env[@]}" \
        DYLD_SHARED_REGION=private "DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
        "DARLING_DYLD_CACHE_PROBE_IMAGE=$images" OBJC_DISABLE_PREOPTIMIZATION=YES \
        "DYLD_INSERT_LIBRARIES=$inserts" ${trace_env[@]+"${trace_env[@]}"} "${readback_env[@]}" \
        "$executable" -NSWindowHostsLayersInWindowServer NO -NSUseRemoteSavePanel NO "$@" </dev/null > "$attempt_dir/app.log" 2>&1 &
    app_pids+=("$!")
}

# CoreServices clients in the SDDM session. The caller also supplies logs and dsmos_key.
start_desktop_client() {
    local name=$1 images=$2 extra=$3
    shift 3
    # apple_skylight_image_line reads the loaded libraries.
    local diagnostics=(DYLD_PRINT_LIBRARIES=1) app_log=sugarplum_layer_readback=debug
    readback_setup "$logs/$name"
    # Not debug for the bitmap module: it would write every frame of Dock's screen-sized window to a file.
    if [[ $name == Dock ]]; then app_log+=,sugarplum_layer_readback::bitmap=info; fi
    diagnostics+=("SUGARPLUM_LOG=info,${SUGARPLUM_RUNTIME_APP_LOG:-$app_log}")
    if [[ $name == ControlCenter ]]; then
        diagnostics+=(STUB_VERBOSE=1)
        local zone
        zone=$(realpath /etc/localtime 2>/dev/null || true)
        if [[ $zone == /usr/share/zoneinfo/* ]]; then
            diagnostics+=("TZ=${zone#/usr/share/zoneinfo/}")
        fi
    fi
    mkdir "$logs/$name"
    trace_setup "$logs/$name/trace" || return 1
    database_setup
    darling shell /usr/bin/env "${diagnostics[@]}" "${os_log_env[@]}" "${readback_env[@]}" \
        DYLD_SHARED_REGION=private "DYLD_SHARED_CACHE_DIR=/Volumes/SystemRoot$SUGARPLUM_RUNTIME_APPLE/dyld" \
        "DARLING_DYLD_CACHE_PROBE_IMAGE=$images" OBJC_DISABLE_PREOPTIMIZATION=YES \
        "DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/lib/libaqua-app-metadata-test.dylib$db_inserts$extra$trace_inserts$readback_inserts" \
        ${trace_env[@]+"${trace_env[@]}"} \
        "DARLING_DSMOS_KEY=$dsmos_key" "/System/Library/CoreServices/$name.app/Contents/MacOS/$name" \
        -NSWindowHostsLayersInWindowServer NO -NSUseRemoteSavePanel NO -ApplePersistenceIgnoreState YES "$@" \
        </dev/null > "$logs/$name/app.log" 2>&1 &
    echo "$!" > "$logs/$name/host.pid"
}
