# shellcheck shell=bash
# A way back to the version before, which has another image, killed or stopped at each step (9 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_starts
at_once start-two 'an install of the version before' install_all one 1 '' 'two,one,>one,two,' 'one,two,>two,one,'
at_once start-two 'a rollback' rollback one 1 two,one, 'two,one,>one,two,' 'one,two,>two,one,'
all_passed
