#!/usr/bin/env bash
# icons.sh PREFIX WRAPPER: installs Big Sur's two IconServices jobs in a prefix that has its LaunchServices database. WRAPPER is
# the script in it that starts launchservicesd (daemons.sh), whose cache selection they use. The agent runs as the user who runs
# this, which has to be the one who made the prefix: its passwd has no other, and launchd starts no job of a user it lacks.
set -euo pipefail
prefix=$1 process_manager=$2
[[ -d $prefix && ! -L $prefix ]]
# shellcheck source=runtime/paths.sh
source "${BASH_SOURCE[0]%/*}/paths.sh"
# shellcheck source=runtime/os-log.sh
source "${BASH_SOURCE[0]%/*}/os-log.sh"
daemons=$SUGARPLUM_RUNTIME_APPLE/daemons
install -m 0755 "$SUGARPLUM_RUNTIME_PAYLOAD"/shims/libapple-icons-{shim,cache}.dylib "$prefix/usr/local/libexec/"
mkdir -p "$prefix/var/db/aqua-icon-cache"
profiles=$prefix/System/Library/Sandbox/Profiles
mkdir -p "$profiles"
install -m 0644 "$daemons"/{system,com.apple.iconservicesagent,com.apple.iconservicesd}.sb "$profiles/"
for name in iconservicesagent iconservicesd; do
    exe=/System/Library/CoreServices/$name
    wrapper=/usr/local/libexec/$name.sh
    job=com.apple.iconservices.$name.plist
    install -m 0755 "$daemons/$name" "$prefix$exe"
    # Reuse the process manager's cache selection, without its XPC interposer and what follows it (its os_log switch).
    sed '/^export DYLD_INSERT_LIBRARIES=/,$d' "$process_manager" > "$prefix$wrapper"
    printf '%s\n' "${os_log_env[@]/#/export }" >> "$prefix$wrapper"
    cat >> "$prefix$wrapper" <<'EOF'
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-icons-shim.dylib
if [[ $1 == /System/Library/CoreServices/iconservicesagent ]]; then
    export DYLD_INSERT_LIBRARIES=$DYLD_INSERT_LIBRARIES:/usr/local/libexec/libapple-icons-cache.dylib
    # Apple's libquarantine needs a Darwin kernel policy (ENOPOLICY on Darling).
    export DARLING_DYLD_CACHE_PROBE_IMAGE=${DARLING_DYLD_CACHE_PROBE_IMAGE//:\/usr\/lib\/system\/libquarantine.dylib/}
    # CoreImage's compiler. Without it the agent crashes when it scales the picture on a document's icon.
    export DARLING_DYLD_CACHE_PROBE_IMAGE=$DARLING_DYLD_CACHE_PROBE_IMAGE:/usr/lib/libFosl_dynamic.dylib
    # It draws on the CPU through OpenCL, like the apps (prefix.sh installs this library).
    export DYLD_INSERT_LIBRARIES=$DYLD_INSERT_LIBRARIES:/usr/lib/libsugarplum-software-opencl.dylib
fi
echo "Starting $* pid=$$" >&2
exec "$@"
EOF
    rm -f "$prefix/var/log/$name.stderr"
    python3 -I - "$daemons/$job" "$prefix/System/Library/LaunchDaemons/$job" "$wrapper" "$exe" "$(id -un)" <<'PY'
import plistlib, sys
from pathlib import Path
source, target, wrapper, exe, user = sys.argv[1:]
name = Path(exe).name
job = plistlib.loads(Path(source).read_bytes())
assert job["Label"] == "com.apple.iconservices." + name
assert job["ProgramArguments"][0] == exe and "Program" not in job
# The original store job did not reach the wrapper with _iconservices.
# Use the same Darling identity as lsd in this isolated experiment.
if name == "iconservicesd":
    assert job.pop("UserName") == "_iconservices"
else:
    # Register the user agent in Darling's system bootstrap under the user.
    assert job["ProgramArguments"] == [exe]
    job["UserName"] = user
job["ProgramArguments"][:0] = ["/bin/bash", wrapper]
job["StandardOutPath"] = job["StandardErrorPath"] = "/var/log/" + name + ".stderr"
Path(target).write_bytes(plistlib.dumps(job))
PY
done
