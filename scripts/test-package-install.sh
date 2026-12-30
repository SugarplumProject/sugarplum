#!/usr/bin/env bash
# test-package-install.sh [DEB]: installs a package of build-package.sh (the newest in dist/packages) in a new Debian 13 container for
# x86_64, without what it only recommends, and tries what apt can do with it: scripts/container/test-package-inner.sh has the steps. The
# container is removed afterwards. No VM is needed, and nothing of Apple's: a system that is set up is only made to look like one.
# It takes some minutes and downloads the packages that ours depends on. Needs Docker and what check-package.sh needs.
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
[[ $# -le 1 ]] || { echo "Usage: $0 [DEB]" >&2; exit 2; }
deb=${1:-}
if [[ -z $deb ]]; then
    for file in "$root"/dist/packages/*.deb; do
        if [[ -z $deb || $file -nt $deb ]]; then deb=$file; fi
    done
fi
[[ -s $deb ]] || { echo 'there is no package in dist/packages (just build-package)' >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-package.XXXXXX")
trap 'rm -rf "$work"' EXIT
"$root/scripts/check-package.sh" "$deb" --libraries "$work/libraries"
sed 's/ *#.*//; /^$/d; s/ .*//' "$root/packaging/debian/depends" > "$work/depends"
cp "$root/scripts/container/test-package-inner.sh" "$work/test.sh"
docker run --rm --init --platform linux/amd64 -v "$(realpath "$deb"):/package.deb:ro" -v "$work:/test:ro" debian:13 bash /test/test.sh < /dev/null
echo "test-package-install: ok ($(basename "$deb"))"
