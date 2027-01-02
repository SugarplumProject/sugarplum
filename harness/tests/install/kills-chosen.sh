# shellcheck shell=bash
# The end of a temporary version by another command than `back` (kills-back.sh), killed or stopped at each step (12 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_named
install_five() { named n-five; }
switch_one() { switch n-one; }
at_once start-chosen 'an install that is not temporary' install_five five 1 '' 'four,two,three>two,three,' 'three,two,>two,three,' 'five,three,>three,five,'
at_once start-chosen 'a rollback from a temporary version' rollback four 1 three,two, 'four,two,three>two,three,' 'three,two,>two,three,' 'two,three,>three,two,'
at_once start-chosen 'a switch from a temporary version' switch_one four 0 '' 'four,two,three>two,three,' 'three,two,>two,three,' 'two-b,three,>three,two-b,'
all_passed
