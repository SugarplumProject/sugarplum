# launchd runs this with the program and arguments of one of OpenCL's compiler daemons, CVMServer or CVMCompiler.
# shellcheck shell=bash source=runtime/image/daemon-environment.sh
source /usr/local/libexec/sugarplum-daemon-environment.sh || exit 1
export DYLD_INSERT_LIBRARIES=/usr/lib/libdarling_crash_trace.dylib:/usr/local/libexec/libapple-cvms-shim.dylib
exec "$@"
