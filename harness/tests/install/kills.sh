# shellcheck shell=bash
# A switch to another image that is killed or stopped at each step (9 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_starts
at_once start-two 'an update' install_all two one three 0 1
at_once start-two 'an install of the version before' install_all two one one 0 1
at_once start-two 'a rollback' rollback two one one 0 1
at_once start-two 'an update to a development version' develop_copy two one three 0 1
all_passed
