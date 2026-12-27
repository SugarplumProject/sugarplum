#!/usr/bin/env bash
# check-pins.sh: fail unless the commits of rust, compat, skylight-protocol and macos-internals that this repository pins are on
# the `main` of their repositories. The submodules need not be checked out: it fetches the history of each `main` without files.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
bad=0
for name in rust compat skylight-protocol macos-internals; do
    pin=$(bash "$here/submodule-pin.sh" "$name")
    url=$(bash "$here/submodule-pin.sh" "$name" url)
    git init -q --bare "$dir/$name"
    git -C "$dir/$name" fetch -q --filter=tree:0 "$url" main
    git -C "$dir/$name" rev-list FETCH_HEAD > "$dir/commits"
    if grep -qxF "$pin" "$dir/commits"; then
        echo "$name: $pin is on main"
    else
        echo "$name: $pin is not on main of $url; merge it there first, or pin another commit" >&2
        bad=1
    fi
done
exit "$bad"
