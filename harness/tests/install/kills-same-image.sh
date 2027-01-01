# shellcheck shell=bash
# The same between two versions with the same image (9 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_starts
at_once start-two 'an update of our files' install_all two-b 1 '' 'two,one,>one,two,' 'two-b,two,>two,two-b,'
at_once start-two-b 'a second update of our files' install_all two-c 0 '' 'two-b,two,>two,two-b,' 'two-c,two-b,>two-b,two-c,'
at_once start-two-b 'an update after one of our files' install_all three 0 '' 'two-b,two,>two,two-b,' 'three,two-b,>two-b,three,'
at_once start-two-b 'a rollback of our files' rollback two 1 two-b,two, 'two-b,two,>two,two-b,' 'two,two-b,>two-b,two,'
all_passed
