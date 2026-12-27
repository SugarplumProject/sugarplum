#!/usr/bin/env bash
# Offline test of check-pins.sh with small repositories that stand for the submodules' origins.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck disable=SC2046 # a list of names
unset $(git rev-parse --local-env-vars)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; cat "$T/out" >&2; exit 1; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
commit() { git -C "$T/$1" -c commit.gpgsign=false commit -q --allow-empty -m "$2"; git -C "$T/$1" rev-parse HEAD; } # NAME MESSAGE
pin() { git -C "$T/repo" update-index --add --cacheinfo "160000,$2,$1"; } # NAME COMMIT
check() { # EXIT-CODE
    local got=0
    bash "$T/repo/scripts/check-pins.sh" > "$T/out" 2>&1 || got=$?
    [[ $got -eq $1 ]] || fail "it exited $got, not $1"
}
refused() { grep -q "^$1: .* is not on main" "$T/out"; }

git init -q "$T/repo"
mkdir "$T/repo/scripts"
cp "$here/check-pins.sh" "$here/submodule-pin.sh" "$T/repo/scripts/"
for name in rust compat skylight-protocol macos-internals; do
    git init -q -b main "$T/$name"
    older=$(commit "$name" one)
    commit "$name" two > /dev/null
    git config -f "$T/repo/.gitmodules" "submodule.$name.url" "$T/$name"
    pin "$name" "$older"
done
check 0
pin compat "$(git -C "$T/compat" rev-parse main)"
check 0

# A commit on another branch, and one that its repository does not have.
git -C "$T/rust" checkout -q -b topic
pin rust "$(commit rust three)"
check 1
refused rust || fail 'it did not name rust'
pin macos-internals 1111111111111111111111111111111111111111
check 1
if ! refused rust || ! refused macos-internals; then fail 'it did not name both'; fi
if refused compat || refused skylight-protocol; then fail 'it named a good pin'; fi
echo 'check-pins: ok'
