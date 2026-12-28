#!/usr/bin/env bash
# Offline check (no VM) of the debug os_log switch SUGARPLUM_RUNTIME_OS_LOG_DEBUG: runtime/os-log.sh gives
# OS_ACTIVITY_MODE=debug only for 1, the launchservicesd wrapper line and the RunningBoard env file line follow it, and
# every runner that starts a Mac app or daemon uses it (a launch line that forgot it would silently stay quiet).
# shellcheck disable=SC2016 # the greps look for literal text of the scripts
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
runtime=$(cd "$here/../../runtime" && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }
helper=$runtime/os-log.sh

for value in unset 0 '' yes 2; do
    if [[ $value == unset ]]; then unset SUGARPLUM_RUNTIME_OS_LOG_DEBUG; else export SUGARPLUM_RUNTIME_OS_LOG_DEBUG=$value; fi
    # shellcheck source=runtime/os-log.sh
    source "$helper"
    ((${#os_log_env[@]} == 0)) || fail "'$value' turned the switch on: ${os_log_env[*]}"
    ((${#os_log_env[@]} == 0)) && [[ -z "${os_log_env[*]/#/export }" ]] || fail "'$value' left a wrapper line"
done
export SUGARPLUM_RUNTIME_OS_LOG_DEBUG=1
# shellcheck source=runtime/os-log.sh
source "$helper"
[[ ${os_log_env[*]} == OS_ACTIVITY_MODE=debug ]] || fail "1 gave: ${os_log_env[*]}"
# The same expression the launchservicesd wrapper uses (runtime/daemons.sh).
wrapper=$(printf '%s\n' 'export A=1' "${os_log_env[@]/#/export }" 'exec daemon')
[[ $wrapper == $'export A=1\nexport OS_ACTIVITY_MODE=debug\nexec daemon' ]] || fail "wrapper: $wrapper"
# And as an argument of `env`, as the app launch lines have it: the process sees it.
[[ $(env -i PATH="$PATH" "${os_log_env[@]}" printenv OS_ACTIVITY_MODE) == debug ]] || fail 'env did not pass it on'
export SUGARPLUM_RUNTIME_OS_LOG_DEBUG=0
# shellcheck source=runtime/os-log.sh
source "$helper"
[[ -z $(env -i PATH="$PATH" "${os_log_env[@]}" printenv OS_ACTIVITY_MODE || true) ]] || fail 'off still set it'
[[ $(printf '%s\n' "${os_log_env[@]/#/export }" | grep -c export || true) == 0 ]] || fail 'off still wrote a wrapper line'

# Every script that launches a Mac app through `darling shell /usr/bin/env` or writes a daemon's wrapper or the
# RunningBoard environment uses os_log_env, and has the helper, itself or from apps.sh.
helper_of() { # SCRIPT WANTED
    grep -q "^ *source .*/runtime/$2\"\$\|^ *source \"\${BASH_SOURCE\[0\]%/\*}/$2\"\$" "$1" || fail "${1##*/} does not source $2"
}
for script in "$runtime"/{apps,dock-setup,daemons,icons}.sh "$here"/sugarplum-vm-{finder,dock,dock-launch}.sh; do
    grep -q 'os_log_env' "$script" || fail "${script##*/} does not use os_log_env"
done
for script in "$runtime"/{apps,daemons,icons}.sh; do helper_of "$script" os-log.sh; done
# session-app starts its app with launch().
for script in "$runtime/dock-setup.sh" "$here"/sugarplum-vm-{finder,dock,dock-launch,session-app}.sh; do helper_of "$script" apps.sh; done
echo 'os-log: ok'
