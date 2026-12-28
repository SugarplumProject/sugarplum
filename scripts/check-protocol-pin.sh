#!/usr/bin/env bash
# check-protocol-pin.sh [--staged]: fail unless the flake.lock of rust names the commit of skylight-protocol that is used here.
# A build generates the message types from the definitions of the commit in the lock, and the tests compare with them, so with
# another one the code is of definitions that this repository does not have. It reads local commits only.
#   (none)    compares the files: rust/flake.lock with the commit that is checked out in skylight-protocol/. One that no remote
#             branch known here has can't be in the lock, so until its pin is staged the pin is compared instead, and work on the
#             definitions does not stop the other checks. Pins in the index that don't go together only get a note.
#   --staged  compares the pins in the index, the flake.lock being that of the pinned commit of rust, if the commit that is
#             being made changes one of the two. The pre-commit hook runs it.
set -euo pipefail
mode=${1:-}
[[ $# -eq 0 || ($# -eq 1 && $mode == --staged) ]] || { echo "Usage: $0 [--staged]" >&2; exit 2; }
die() { echo "check-protocol-pin: $*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
name=skylight-protocol

# Git sets variables for a hook that name this repository and its index, which a submodule has nothing to do with.
# shellcheck disable=SC2046 # a list of names
in_submodule() (unset $(git rev-parse --local-env-vars) && git -C "$root/$1" "${@:2}") # NAME COMMAND...
locked_in() { # the commit of the input in the flake.lock on the standard input
    python3 -c '
import json, sys
lock = json.load(sys.stdin)
nodes = lock["nodes"]
print(nodes[nodes[lock["root"]]["inputs"][sys.argv[1]]]["locked"]["rev"])
' "$name" 2> /dev/null
}
# What is wrong with the pins in the index, or nothing.
wrong_pins() {
    local rust pin lock locked
    rust=$("$root/scripts/submodule-pin.sh" rust)
    pin=$("$root/scripts/submodule-pin.sh" "$name")
    if ! lock=$(in_submodule rust show "$rust:flake.lock" 2> /dev/null); then
        echo "the pinned commit $rust of rust is not in rust/, or has no flake.lock"
    elif ! locked=$(locked_in <<< "$lock"); then
        echo "the flake.lock of the pinned commit $rust of rust has no commit of the input $name"
    elif [[ $locked != "$pin" ]]; then
        echo "the pinned commit $rust of rust has $name at $locked in its flake.lock, but the pin of $name is $pin"
    fi
}

if [[ $mode == --staged ]] && git -C "$root" diff --cached --quiet --ignore-submodules=none -- rust "$name"; then exit 0; fi
for submodule in rust "$name"; do
    [[ -e $root/$submodule/.git ]] || die "$submodule is not checked out; run git submodule update --init"
done
wrong=$(wrong_pins)
if [[ $mode == --staged ]]; then
    [[ -z $wrong ]] || die "$wrong.
Stage both pins together: git add rust $name"
    exit 0
fi

locked=$(locked_in < "$root/rust/flake.lock") || die "rust/flake.lock has no commit of the input $name"
wanted=$(in_submodule "$name" rev-parse HEAD)
pin=$("$root/scripts/submodule-pin.sh" "$name")
from="is checked out in $name/"
if [[ $wanted != "$pin" && -z $(in_submodule "$name" branch -r --contains "$wanted") ]]; then
    echo "check-protocol-pin: note: no remote branch known here has $wanted, which is checked out in $name/, so the Rust code is not built from its definitions yet"
    wanted=$pin
    from="is this repository's pin of $name"
fi
if [[ $locked != "$wanted" ]]; then
    die "rust/flake.lock has $name at $locked, but $wanted $from.
The Rust code would be generated from other definitions than the ones here. If the lock is the older one:
  cd rust && nix flake lock --override-input $name github:SugarplumProject/$name/$wanted
Otherwise move $name/ to the commit in the lock. Commit the lock in rust and both pins here together."
fi
[[ -z $wrong ]] || echo "check-protocol-pin: note: $wrong. A commit of only one of the two pins is refused"
