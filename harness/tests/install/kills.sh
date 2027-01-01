# shellcheck shell=bash
# A switch to another image that is killed or stopped at each step (9 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_starts
at_once start-two 'an update' install_all three 1 '' 'two,one,>one,two,' 'three,two,>two,three,'
at_once start-two 'an update to a development version' develop_copy three 1 '' 'two,one,>one,two,' 'three,two,>two,three,'
all_passed
