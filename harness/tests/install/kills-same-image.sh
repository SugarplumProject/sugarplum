# shellcheck shell=bash
# The same between two versions with the same image (9 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_starts
at_once start-two 'an update of our files' install_all two one two-b 2 1
at_once start-two-b 'a second update of our files' install_all two-b two two-c 3 0
at_once start-two-b 'an update after one of our files' install_all two-b two three 1 0
at_once start-two-b 'a rollback of our files' rollback two-b two two 0 1
all_passed
