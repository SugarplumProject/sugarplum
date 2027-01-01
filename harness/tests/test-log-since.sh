#!/usr/bin/env bash
# Offline test (no VM) of sugarplum-vm-log-since.sh: all that a log got since the start of a run is read, once and in order, however often
# Darling gave it another name meanwhile, and nothing of an earlier run.
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
# shellcheck source=harness/tests/sugarplum-vm-log-since.sh
source "$here/sugarplum-vm-log-since.sh"
round=0
new_log() { round=$((round + 1)); mkdir "$tmp/$round"; log=$tmp/$round/libtrace_messages.log; }
write() { printf '%s\n' "$@" >> "$log"; }
rotate() { # [plain]: as Darling does it. With plain, it has not compressed the file yet
    local n
    for ((n = 12; n >= 0; n--)); do
        if [[ -f $log.$n.gz ]]; then mv "$log.$n.gz" "$log.$((n + 1)).gz"; fi
        if [[ -f $log.$n ]]; then gzip -c "$log.$n" > "$log.$((n + 1)).gz"; rm "$log.$n"; fi
    done
    mv "$log" "$log.0"
    if [[ ${1:-} != plain ]]; then gzip "$log.0"; fi
    : > "$log"
}
is() { # WHAT LINE...: that is what was written since $mark
    local got
    got=$(log_since "$log" "$mark" | xargs)
    [[ $got == "${*:2}" ]] || fail "$1: '$got' instead of '${*:2}'"
}

new_log
mark=$(log_mark "$log")
is 'no log at all'
write a b
is 'a log that was not there' a b
rotate; write c
is 'a log that was not there, after a rotation' a b c

for earlier in none one two; do
    new_log
    case $earlier in
        one) write old1; rotate ;;
        two) write old1; rotate; write old2; rotate ;;
    esac
    write old3 old4
    mark=$(log_mark "$log")
    is "nothing yet, earlier files: $earlier"
    write a
    is "no rotation, earlier files: $earlier" a
    rotate; write b c
    is "one rotation, earlier files: $earlier" a b c
    rotate plain
    is "a second one, not compressed yet, earlier files: $earlier" a b c
    write d
    is "after the second one, earlier files: $earlier" a b c d
    # It is being compressed.
    printf 'half' > "$log.0.gz"
    is "as it is compressed, earlier files: $earlier" a b c d
    rm "$log.0.gz"
    for each in e f g h i j k l m; do rotate; write "$each"; done
    is "more than ten, earlier files: $earlier" a b c d e f g h i j k l m
    # Darling removes the oldest ones.
    rm -f "$log".1[0-9].gz
    is "the marked file is gone, earlier files: $earlier" b c d e f g h i j k l m
done

# The run started right after a rotation: the log is empty, and what is in the file before is not of this run.
new_log
write old1; rotate; write old2; rotate
mark=$(log_mark "$log")
is 'an empty log'
write a; rotate; write b
is 'a log that was empty' a b
# For some minutes after a rotation it has the time in its name.
new_log
write old1; rotate; write old2
mark=$(log_mark "$log")
write a; mv "$log" "$log.T1798808532"; write b
is 'a log with the time in its name' a b
mv "$log.T1798808532" "$log.0"
is 'the same with its later name' a b
# One that begins like the marked one, but is another.
new_log
write same
mark=$(log_mark "$log")
write a; rotate; write other b
is 'a log with the same size' a other b
# Darling's log is binary in places, and can be large.
new_log
head -c 3000000 /dev/urandom > "$log"
mark=$(log_mark "$log")
head -c 2000000 /dev/urandom > "$tmp/more"
cat "$tmp/more" >> "$log"
rotate
log_since "$log" "$mark" 2> "$tmp/errors" | cmp - "$tmp/more" || fail 'a large log'
[[ ! -s $tmp/errors ]] || fail "it complains: $(cat "$tmp/errors")"

# The runners read these logs in no other way.
for script in dock finder; do
    grep -q 'source "\$stage/sugarplum-vm-log-since.sh"' "$here/sugarplum-vm-$script.sh" || fail "the $script runner does not use it"
    if grep -nE 'tail -c.*(trace|system_log|cas_log)' "$here/sugarplum-vm-$script.sh"; then fail "the $script runner reads a log from an offset"; fi
done
echo 'log since: ok'
