#!/usr/bin/env bash
# check-package.sh DEB [--libraries OUT]: checks that a package of build-package.sh has only what it may have, before anybody gets it:
#   1. exactly the files of package_table, which belong to root and have the modes from there
#   2. no file of Apple's, in the package or in the Darling archive in it (scripts/lib/scan-package.py says how it knows one)
#   3. no DSMOS key, no path of this Mac, no name of its user, and nothing that macOS adds to files
# It needs media/20G1443 (just extract-media) and the key in .env to compare with, and fails without them. With --libraries it writes the
# names of the Linux libraries that the programs in it link or open, for test-package-install.sh.
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
die() { printf 'check-package: %s\n' "$*" >&2; exit 1; }
log() { printf 'check-package: %s\n' "$*"; }
usage() { echo "Usage: $0 DEB [--libraries OUT]" >&2; exit 2; }
[[ $# == 1 || ( $# == 3 && $2 == --libraries ) ]] || usage
deb=$(realpath "$1")
libraries=()
if [[ $# == 3 ]]; then libraries=(--libraries "$(realpath -m "$3")"); fi
cd "$root"
# With a part of Apple's files missing it would not find those in the package.
media=$(harness/tools/media.sh check) || die "there is not all to compare with: $media"
# shellcheck source=lib/builds.sh
. scripts/lib/builds.sh
# shellcheck source=lib/package.sh
. scripts/lib/package.sh

# Files that look like Apple's and may be in the package all the same, each by its hash and with the reason. Only what is clearly free to
# pass on belongs here, after somebody has looked at it. One that is not there any more is an error.
allowed=(
    # The Swift runtime of swift.org, which is open source (Apache 2.0) and signed by the Swift project with a certificate that Apple gave it.
    # Darling ships it as it is: these are the hashes in darlinghq/darling-swift at 74fe33055867957fad455cb5f28e860345aac94d, the commit that
    # our Darling pins. They change when Darling takes a newer Swift. Compare them again then.
    '30b5c17c4605133b01d265bdd5801b9eec43a3a751f0951a49c3dda23c34348a libswiftCore.dylib of swift.org'
    '72ada1481c60fdbca91da8018e60ca3de2632b2ac07ff5a55587baf1dbc2bd2e libswiftRuntime.dylib of swift.org'
    'c1156cf07fe461366e63b9de62c302c7c1b2347e96be4c81876e8936937e0c31 libswift_Concurrency.dylib of swift.org'
    '3b1706372d2828281563ae11b59cabaaecb00b83afc6b2cdcb70930a0faeede2 libswift_Differentiation.dylib of swift.org'
    '2141e2837fe7467d3f7991cd2334a20fb8a381f11a79b445a192f40a3d4f1231 libswift_RegexParser.dylib of swift.org'
    'dae6ccd4315c4b24d8847dd63325cf8e8095021e483074c177c33cc69fb4a90b libswift_StringProcessing.dylib of swift.org'
    'cb9f98548c143ca765f65e555762c2810f79360c5925c9ea43802bd20d9de279 libswift_Volatile.dylib of swift.org'
    '502523fa40e5ffbb0e6cac4cc33c0d60051d6e62f99927a3ff18da6a3cc26a89 libswiftDistributed.dylib of swift.org'
    '8a0b279a046cb0f4326bf9df81ef7d40043186423b9444031be92350e3a040dd libswiftObservation.dylib of swift.org'
    '6e4632780668319e39559b394ddb1d9f4caa5de14aff9a0350f388ac7cb9823f libswiftRegexBuilder.dylib of swift.org'
    '6a6cb045029dddeaee97c638d9dcfdab537f7d088d4c8c644454c198a9013e62 libswiftRemoteMirror.dylib of swift.org'
    'b06f89f5b6a5c184bc6ab92cfa59084abc5fd840d52839c7f7ada5326558852f libswiftSwiftOnoneSupport.dylib of swift.org'
    '339e8fd00a26972ff9c77d06113961a5e5e2a063ec56906ce9e56220724ac0a8 libswiftSynchronization.dylib of swift.org'
    # Eight bytes that say that a folder is an app. Every app has them, and they are the same in most.
    '82502191c9484b04d685374f9879a0066069c49b8acae7a04b01d38d07e8eca0 PkgInfo with the text APPL????'
    '9aaa04d02eb839a9f3e746476f28b16fac21ca524cc142ddd4fd7a8d063cdf4e PkgInfo with the text APPLttxt, of TextEdit'
    # Darling builds its TextEdit from Apple's sample code of that name, whose licence lets everybody pass it on.
    '8eeaae0c0f7306830c08f818ce0b0cd2f02b098dcd8a1e2032022c082ad8b9b2 TextEdit.scriptSuite of the sample code'
    'd606254c28cd70668bdb0b90bff3548020201423e739c03365485c17ca36c0f0 TextEdit.scriptTerminology of the sample code'
)

key=${DARLING_DSMOS_KEY:-$(sed -nE 's/^(export[[:space:]]+)?DARLING_DSMOS_KEY=(.*)$/\2/p' .env 2>/dev/null | tail -n 1)}
key=${key#[\"\']} key=${key%[\"\']}
[[ ${#key} == 64 ]] || die 'there is no DARLING_DSMOS_KEY in .env to look for'
me=$(id -un)
work=$(mktemp -d "${TMPDIR:-/tmp}/check-package.XXXXXX")
trap 'rm -rf "$work"' EXIT
(package_table) | awk -F'|' '{ print $3, $2 }' > "$work/files" || exit 1
printf '%s\n' "${allowed[@]}" > "$work/allowed"
sed -n 's/^capability //p' runtime/image.manifest > "$work/capabilities"
# Through a pipe: the key must not be in a file or in the arguments.
printf '%s\t%s\n' 'the DSMOS key' "$key" 'a path of this Mac' "$HOME/" 'a path of this Mac' "$root" "the name of this Mac's user" "/$me/" \
    "the name of this Mac's user" "$me@$(hostname -s)" |
    python3 -I scripts/lib/scan-package.py "$deb" --files "$work/files" --allowed "$work/allowed" \
        --capabilities "$work/capabilities" --apple media/20G1443 "${libraries[@]}" ||
    die "$1 must not be given to anybody"
log "$1 has only what it may have"
