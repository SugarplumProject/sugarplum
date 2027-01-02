#!/usr/bin/env bash
# Offline tests (no VM, no root) of runtime/install.sh with --root, made-up files of ours and of Apple's (image-inputs.sh), and a
# nearly empty file that has the size and the UUID of the shared cache:
#  1. a first install: every file is in its place, for anybody to read and only its owner to write;
#  2. the same again changes nothing, and a changed file replaces only its own tree, without copying the cache again;
#  3. what it must not install is refused, and the installed files stay as they were;
#  4. it refuses while anybody has a session, and nobody gets one while it runs. It says who has the lock;
#  5. files that belong to a user are read with that user's rights alone;
#  6. uninstall removes what install and a setup made, also damaged images and what a run that was cut short left, and nothing else. If
#     something of that stays, it fails. One that is killed leaves no version that seems complete and is not;
#  7. the key is never in the output or in the arguments of a program;
#  8. a changed library gives a new image and changes nothing in the old one, which stays as `previous`. Older ones go, but no folder that
#     is not an image of ours. Nothing is switched while a Darling runs, and a run that was cut short leaves a system that is all old or
#     that the next run completes;
#  9. rollback goes to the version before and back again, also if both have the same image. Only the image in use can be entered by others.
#     A run that is killed or stopped at any step of a switch leaves one of the two versions, or what the next run completes: this looks
#     at what is there before each change that it makes. Each reason to refuse that a user can do something about has its own exit code, and is the last line.
#     What a run that was cut short left takes no space from the next one;
# 10. --repair makes a damaged image that is in use again, with the same ID, from what is installed. Nothing damaged is taken over, and the
#     version before stays as it is. A run that is killed or stopped leaves the damaged one or the whole one;
# 11. with --development the installed payload says from which folder it is. That goes with it in a rollback, and is no other version.
# 12. a version with a name stays beside others, up to the limit, and a switch to it copies and makes nothing. A file that is the same in two
#     versions is one file, but a damaged one never gets into another. A temporary version is never the one before, and every command but
#     another temporary install ends its use. A run that is killed at any step leaves all that to the next one;
# 13. an installation from before there were versions becomes one with them without a copy, also one that was cut short, and after an
#     install.sh of an older working tree;
# 14. the installed shared cache is adjusted once, also one from before that was done, and the given one stays as it is. Without space for a
#     copy the old one stays. A run that is killed leaves the old one or the new one.
# The tests are in install/, in parts that are independent, each with an installation of its own. Without an argument this runs all of
# them, some at the same time. `test-install.sh PART` runs only that one.
# Needs Bash 5. If it is run as root, on Linux, 5 is done with a real other user too. After a change to how install.sh reads files,
# run it so in a container with python3 and zstd:
#   docker run --rm --init -v "$PWD:/repo:ro" IMAGE bash /repo/harness/tests/test-install.sh
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
parts=(cache kills-chosen kills-uninstall kills-before kills-old old kills-named kills kills-back files named repair kills-same-image images versions development uninstall)
if (($# == 0)); then
    exec "$here/../../scripts/run-parallel.sh" "${parts[@]/#/$(printf '%q' "$BASH") $(printf '%q' "$here")/test-install.sh }"
fi
[[ $# == 1 && " ${parts[*]} " == *" $1 "* ]] || { echo "Usage: ${0##*/} [${parts[*]}], one of them or none" >&2; exit 2; }
# shellcheck source=harness/tests/install/setup.sh
source "$here/install/setup.sh"
# shellcheck source=/dev/null
source "$here/install/$1.sh"
no_key
echo "install $1: ok"
