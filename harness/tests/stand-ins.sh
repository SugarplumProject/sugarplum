#!/usr/bin/env bash
# Sourced by the offline tests: puts stand-ins for two of Linux's programs in the folder DIR, for a machine that lacks them.
#   stand_in_flock DIR     flock [-s] [-n] DESCRIPTOR, which takes a real lock
#   stand_in_setpriv DIR   setpriv --pdeathsig KILL COMMAND...: a second process looks whether the parent is still there
stand_in_flock() {
    if command -v flock > /dev/null; then return 0; fi
    cat > "$1/flock" <<'STUB'
#!/usr/bin/env python3
import fcntl, sys
*options, descriptor = sys.argv[1:]
how = fcntl.LOCK_SH if "-s" in options else fcntl.LOCK_EX
try:
    fcntl.flock(int(descriptor), how | (fcntl.LOCK_NB if "-n" in options else 0))
except BlockingIOError:
    sys.exit(1)
STUB
    chmod +x "$1/flock"
}
stand_in_setpriv() {
    if command -v setpriv > /dev/null; then return 0; fi
    cat > "$1/setpriv" <<'STUB'
#!/usr/bin/env bash
[[ $1 == --pdeathsig && $2 == KILL ]] || { echo "setpriv: $*" >&2; exit 2; }
shift 2
parent=$PPID me=$$
(while kill -0 "$parent" 2>/dev/null; do sleep .02; done; kill -KILL "$me") > /dev/null 2>&1 8<&- 9>&- &
exec "$@"
STUB
    chmod +x "$1/setpriv"
}
