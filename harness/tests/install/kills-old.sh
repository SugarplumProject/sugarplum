# shellcheck shell=bash
# The first run in an installation from before there were versions, killed at each step (13 in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_versions
make_named
# shellcheck source=harness/tests/install/older.sh
source "$here/install/older.sh"
copy_root "$tmp/versions" "$tmp/start-older"
as_older
for steps in 2 3; do
    cut_older "$steps"
    chmod 700 "$opt"/images/*
    copy_root "$root" "$tmp/start-cut-$steps"
done
at_once start-older 'a conversion' tidy three 0 '' 'three,two-b,>two-b,three,'
at_once start-older 'an install that converts' install_all four 0 '' 'three,two-b,>two-b,three,' 'four,three,>three,four,'
# The launcher is still that of the other version, and `back` puts it right too.
at_once start-cut-2 'a conversion of an older install that was cut short before its switch' back three 0 '' 'two,four,>four,two,'
at_once start-cut-3 'a conversion of an older install that was cut short after its switch' back three 0 '' 'three,two,>two,three,'
all_passed
