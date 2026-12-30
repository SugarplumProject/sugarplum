#!/usr/bin/env bash
# build-package.sh: builds what is out of date and makes the Debian package dist/packages/sugarplum-desktop_VERSION_amd64.deb of it, which
# scripts/check-package.sh then checks. docs/PACKAGE.md says what is in it. The same files and commit give the same bytes. Needs the
# development shell, Docker for the Linux programs, and Darling from `just build-darling`.
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf '[%s] ERROR: %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }
[[ $# == 0 ]] || { echo "Usage: $0" >&2; exit 2; }
[[ -z ${SUGARPLUM_HARNESS_WINDOWSERVER_BIN:-} ]] || die 'a package has the compositor of this tree: unset SUGARPLUM_HARNESS_WINDOWSERVER_BIN'
build_unneeded=probes
# shellcheck source=lib/builds.sh
. scripts/lib/builds.sh
# shellcheck source=lib/package.sh
. scripts/lib/package.sh

build_all
other=$(not_current)
[[ -z $other ]] || die "a package has only files of this tree. $other"

tree=$(mktemp -d "${TMPDIR:-/tmp}/sugarplum-package.XXXXXX")
trap 'rm -rf "$tree"' EXIT
version=$(package_version)
SOURCE_DATE_EPOCH=$(package_time)
export SOURCE_DATE_EPOCH
fill_in() { # FILE
    sed -i.old -e "s|@VERSION@|$version|" -e "s|@DEPENDS@|$(package_depends)|" -e "s|@INSTALLED_SIZE@|${size:-}|" \
        -e "s|@DARLING_PIN@|the commit $darling_pin|" -e "s|@DYLD_PIN@|the commit $dyld_pin|" "$1"
    rm -f "$1.old"
    if grep -n '@[A-Z_]*@' "$1" >&2; then die "${1##*/} has a place that nothing fills in"; fi
}
log "putting $version together"
(package_table) > "$tree/table" || exit 1
while IFS='|' read -r file place mode; do
    [[ -s $file ]] || die "$file is missing or empty"
    mkdir -p "$tree/root/${place%/*}"
    # Without what macOS keeps beside a file, and without its flags.
    cat < "$file" > "$tree/root/$place"
    chmod "$mode" "$tree/root/$place"
done < "$tree/table"
fill_in "$tree/root/usr/share/doc/sugarplum-desktop/copyright"
size=$(find "$tree/root" -type f -exec stat -c %s {} + | awk '{ kib += int(($1 + 1023) / 1024) } END { print kib }')
mkdir "$tree/root/DEBIAN"
cp packaging/debian/{control,postinst,prerm,postrm} "$tree/root/DEBIAN/"
fill_in "$tree/root/DEBIAN/control"
find "$tree/root" -type d -exec chmod 755 {} +
chmod 755 "$tree/root/DEBIAN"/{postinst,prerm,postrm}
chmod 644 "$tree/root/DEBIAN/control"
find "$tree/root" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

mkdir -p dist/packages
name=sugarplum-desktop_${version}_amd64.deb
# One thread, because the number of them changes the bytes.
dpkg-deb --root-owner-group --threads-max=1 -Zzstd -z3 --build "$tree/root" "$tree/$name" > /dev/null
scripts/check-package.sh "$tree/$name"
mv -f "$tree/$name" "dist/packages/$name"
log "dist/packages/$name: $(stat -c %s "dist/packages/$name") bytes, sha256 $(shasum -a 256 "dist/packages/$name" | cut -d' ' -f1)"
