# shellcheck shell=bash
# A temporary use of the version before and its end, and one temporary version after another, killed or stopped at each step (12 in
# test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_named
switch_two() { switch n-two; }
try_two() { try n-two; }
try_again() { try n-again; }
# n-two is the one before, and the temporary one that is in use.
copy_root "$tmp/start-named" "$tmp/start-before"
give two
try n-two
is_state 'the version before is in use for now' two,two,three
at_once start-named 'a temporary use of the version before' try_two two 1 '' 'three,two,>two,three,' 'two,two,three>two,three,'
at_once start-before 'a switch to the version before, which is in use for now' switch_two two 1 '' 'two,two,three>two,three,' 'three,two,>two,three,' 'two,three,>three,two,'
at_once start-before 'back from the version before' back two 0 '' 'two,two,three>two,three,' 'three,two,>two,three,'
at_once start-chosen 'another temporary install' try_again four-b 0 '' 'four,two,three>two,three,' 'four-b,two,three>two,three,'
all_passed
