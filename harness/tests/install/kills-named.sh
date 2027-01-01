# shellcheck shell=bash
# A switch between named versions and to a temporary one, killed or stopped at each step (12 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_named
switch_one() { switch n-one; }
switch_two() { switch n-two; }
try_five() { try n-five; }
at_once start-named 'a switch' switch_one three 1 '' 'three,two,>two,three,' 'two-b,three,>three,two-b,'
at_once start-named 'a switch to the version before' switch_two three 1 '' 'three,two,>two,three,' 'two,three,>three,two,'
at_once start-named 'a temporary install' try_five five 1 '' 'three,two,>two,three,' 'five,two,three>two,three,'
all_passed
