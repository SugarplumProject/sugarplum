#!/usr/bin/env bash
# Offline test of check-protocol-pin.sh and of the pre-commit hook that runs it, with small repositories that stand for this
# one, rust and skylight-protocol.
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
rust_hook=$here/../rust/scripts/git-hooks/pre-commit
[[ -f $rust_hook ]] || { echo "rust is not checked out; run git submodule update --init" >&2; exit 1; }
T=$(mktemp -d)
T=$(cd "$T" && pwd -P)
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; echo '--- last output:' >&2; cat "$T/out" >&2; exit 1; }
# shellcheck disable=SC2046 # a list of names
unset $(git rev-parse --local-env-vars)
export HOME=$T/home GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=$T/home/.gitconfig
mkdir -p "$HOME"
: > "$T/out"
git config --global user.name t
git config --global user.email t@example.invalid
git config --global init.defaultBranch main
git config --global protocol.file.allow always

root=$T/root rust=$T/root/rust protocol=$T/root/skylight-protocol
commit() { git -C "$1" commit -q --no-verify --allow-empty -m "$2"; git -C "$1" rev-parse HEAD; } # REPO MESSAGE
lock() { # REV: an input of an input has the same name, and must not be taken
    printf '{"nodes": {"root": {"inputs": {"skylight-protocol": "skylight-protocol_2"}},
        "skylight-protocol": {"locked": {"rev": "of-another-input"}},
        "skylight-protocol_2": {"locked": {"rev": "%s"}}}, "root": "root"}\n' "$1" > "$rust/flake.lock"
}
commit_rust() { git -C "$rust" add -A; commit "$rust" "$1"; } # MESSAGE
check() { "$root/scripts/check-protocol-pin.sh" "$@" > "$T/out" 2>&1; }
passes() { check || fail "$1: it should pass"; }
fails() { if check; then fail "$1: it should fail"; fi; }
# A commit in REPO, with the hooks as `just install-git-hooks` sets them.
commits() { git -C "$1" commit -q --allow-empty -m x "${@:3}" > "$T/out" 2>&1 || fail "$2: the commit should be made"; }
refused() {
    if git -C "$1" commit -q --allow-empty -m x "${@:3}" > "$T/out" 2>&1; then fail "$2: the commit should be refused"; fi
}
said() { grep -qF -- "$1" "$T/out" || fail "it did not say: $1"; }
silent() { [[ ! -s $T/out ]] || fail "$1: it should say nothing"; }

git init -q --bare "$T/protocol.git"
git init -q "$T/protocol"
one=$(commit "$T/protocol" one)
two=$(commit "$T/protocol" two)
git -C "$T/protocol" push -q "$T/protocol.git" main
git init -q "$T/rust.git"
mkdir -p "$T/rust.git/scripts/git-hooks"
cp "$rust_hook" "$T/rust.git/scripts/git-hooks/"
: > "$T/rust.git/scripts/check-mig-docs.py"
echo '{"nodes": {"root": {"inputs": {}}}, "root": "root"}' > "$T/rust.git/flake.lock"
git -C "$T/rust.git" add -A
no_input=$(commit "$T/rust.git" 'without the input')
git init -q "$root"
mkdir "$root/scripts"
cp -R "$here/agent-lock.sh" "$here/check-protocol-pin.sh" "$here/submodule-pin.sh" "$here/git-hooks" "$root/scripts/"
git -C "$root" submodule --quiet add "$T/rust.git" rust
git -C "$root" submodule --quiet add "$T/protocol.git" skylight-protocol
git -C "$root" add -A
commit "$root" one > /dev/null
git -C "$root" config core.hooksPath scripts/git-hooks
git -C "$rust" config core.hooksPath scripts/git-hooks
git -C "$protocol" config core.hooksPath ../scripts/git-hooks

# --- a commit of rust from before the input ----------------------------------------------------------------------------
commits "$root" "neither pin is touched"
echo x > "$root/file"
git -C "$root" add file
commits "$root" "another file"
fails "the lock does not have the input"
said "rust/flake.lock has no commit of the input skylight-protocol"
git -C "$protocol" checkout -q "$one"
git -C "$root" add skylight-protocol
refused "$root" "the pin of skylight-protocol moves and the lock does not have the input"
said "the flake.lock of the pinned commit $no_input of rust has no commit of the input"
git -C "$protocol" checkout -q main
git -C "$root" reset -q

# --- both pins move ----------------------------------------------------------------------------------------------------
lock "$two"
passes "the lock has the commit that is checked out, and is not committed in rust"
said "note: the flake.lock of the pinned commit $no_input"
rust_two=$(commit_rust two)
git -C "$root" add rust
passes "everything has the same commit"
silent "a match"
commits "$root" "the pin of rust moves to the pin of skylight-protocol"
passes "a clean tree"
silent "a match"

# --- the files ---------------------------------------------------------------------------------------------------------
lock "$one"
fails "the lock has an older commit"
said "rust/flake.lock has skylight-protocol at $one, but $two is checked out"
said "--override-input skylight-protocol github:SugarplumProject/skylight-protocol/$two"
git -C "$protocol" checkout -q "$one"
passes "an older commit is checked out and locked, and the pins are not staged yet"
silent "the pins in the index go together"
lock "$two"
fails "an older commit is checked out, and the lock has the pin"

git -C "$protocol" checkout -q main
three=$(commit "$protocol" three)
passes "a commit that is not pushed, and the lock has the pin"
said "note: no remote branch known here has $three"
lock "$one"
fails "a commit that is not pushed, and the lock has another commit than the pin"
said "but $two is this repository's pin of skylight-protocol"
lock "$two"
git -C "$root" add skylight-protocol
fails "the pin of a commit that is not pushed is staged"
refused "$root" "the pin of skylight-protocol alone"
said "the pinned commit $rust_two of rust has skylight-protocol at $two in its flake.lock, but the pin of skylight-protocol is $three"
git -C "$root" reset -q
git -C "$protocol" push -q origin main
fails "the commit is pushed, and the lock is still the old one"

# --- one pin of the two ------------------------------------------------------------------------------------------------
lock "$three"
rust_three=$(commit_rust three)
passes "a pushed commit is checked out and locked, and no pin is staged"
silent "the old pins go together"
git -C "$root" add rust
passes "only the pin of rust is staged"
said "note: the pinned commit $rust_three of rust has skylight-protocol at $three in its flake.lock, but the pin of skylight-protocol is $two"
refused "$root" "the pin of rust alone"
said "Stage both pins together"
git -C "$root" reset -q
refused "$root" "the pin of rust alone, named in the commit" -- rust
refused "$root" "all changed files but skylight-protocol" -- rust file
commits "$root" "a commit that touches neither, with both changed in the working tree" -- file
commits "$root" "both pins, with commit -a" -a
passes "both pins are committed"
silent "a match"
[[ $(git -C "$root" ls-tree HEAD rust) == *"$rust_three"* ]] || fail "the pin of rust is not in the commit"

# --- commits in the submodules -----------------------------------------------------------------------------------------
lock "$one"
commit_rust 'an old lock' > /dev/null
git -C "$root" add rust
refused "$root" "the pins don't go together"
commits "$rust" "a commit in rust, whose hook runs this one"
commits "$protocol" "a commit in skylight-protocol, which uses this folder"
git -C "$root" update-index --cacheinfo "160000,$(printf '%040d' 1),rust"
refused "$root" "a commit of rust that is not there"
said "is not in rust/"

# --- broken checkouts --------------------------------------------------------------------------------------------------
rm "$protocol/.git"
fails "the submodule is not checked out"
said "skylight-protocol is not checked out"
if check --other; then fail "a wrong argument"; fi

echo "check-protocol-pin: ok"
