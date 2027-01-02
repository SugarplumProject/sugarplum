# shellcheck shell=bash
# A way back to the version before, which has another image, and the one from a temporary version, killed or stopped at each step (9 and 12
# in test-install.sh).
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_starts
make_named
# A Darling that starts just after the switch. Then `current` has to wait, and `chosen` says that the way back is not over.
copy_root "$tmp/start-chosen" "$tmp/other"
temporary=$(active)
printf 'if [[ "$*" == *%q ]]; then %q "$@"; mkdir -p %q; ln -sfn %q %q; exit; fi\n' "$opt/payload" "$(type -P mv)" "$root/proc/4711" "/opt/sugarplum/$temporary/bin/darling" "$root/proc/4711/exe" > "$tmp/at-mv"
back
rm "$tmp/at-mv"
fails 4 'Darling is running (pid 4711)' 'a way back with a Darling that starts after the switch'
[[ $(content payload) == three && $(active) == "$temporary" && $(content chosen) == three ]] || fail "a way back that a Darling ended: $(found_state), $(active)"
aside "$root/proc/4711"
back
((status == 0)) || fail "the way back after that Darling: status $status"
is_state 'the way back after that Darling' three,two,
at_once start-two 'an install of the version before' install_all one 1 '' 'two,one,>one,two,' 'one,two,>two,one,'
at_once start-two 'a rollback' rollback one 1 two,one, 'two,one,>one,two,' 'one,two,>two,one,'
at_once start-chosen 'back' back four 1 '' 'four,two,three>two,three,' 'three,two,>two,three,'
all_passed
