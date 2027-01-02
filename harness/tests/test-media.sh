#!/usr/bin/env bash
# Offline test (no installer, no Rust) of harness/tools/media.sh in a small fake repository, whose in-submodule.sh writes the folder that
# `sugarplum extract` would: what it runs, which installer it takes, that an extraction happens once, and that it never changes a folder
# that is there, neither one of the scripts before `sugarplum extract` nor one that lacks something.
# shellcheck disable=SC2015 # `a && b || fail` is meant so
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; echo "--- last output:" >&2; tail -25 "$tmp/out" >&2; exit 1; }
unset "${!SUGARPLUM_@}"
export CALLS=$tmp/calls
# The path has a space, as that of an installer often does.
r="$tmp/a repo" media="$tmp/a repo/media/20G1443"
mkdir -p "$r"/{harness/tools,scripts}
cp "$here/../tools/media.sh" "$r/harness/tools/"
cat > "$r/scripts/in-submodule.sh" <<'SH'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$@" > "$CALLS"
[[ -z ${FAILS:-} ]] || exit 1
while [[ $1 != --out ]]; do shift; done
mkdir "$2" # as `sugarplum extract`, which wants to make it
mkdir "$2"/{dyld,daemons,ui,opencl,core,finder-icons,wallpaper,menu-bar,apps,extras}
SH
chmod +x "$r/scripts/in-submodule.sh"
run() { status=0; rm -f "$CALLS"; "$r/harness/tools/media.sh" "$@" > "$tmp/out" 2>&1 < /dev/null || status=$?; }
said() { grep -qF -- "$1" "$tmp/out"; }
refused() { ((status == 1)) && [[ ! -e $CALLS ]]; }
extracted() { # INSTALLER: the program ran with it, and with the extras
    ((status == 0)) && [[ $(< "$CALLS") == "$(printf '%s\n' rust cargo run --release -p sugarplum-installer-cli -- extract --extras --out "$media" "$1")" ]]
}
what_is_there() { (cd "$r" && find media | LC_ALL=C sort); }

for arguments in '' 'extract a b' 'check a' other; do
    # shellcheck disable=SC2086 # a list of words
    run $arguments
    ((status == 2)) && [[ ! -e $CALLS ]] || fail "the arguments '$arguments': status $status"
done

# --- nothing is there -------------------------------------------------------------------------------------------------
run check
refused && said 'there is no media/20G1443. Run: just extract-media INSTALLER' || fail "no media/: status $status"
run extract
refused && said "there is no installer $r/InstallAssistant.pkg" || fail "no installer: status $status"
run extract "$tmp/gone.iso"
refused && said "there is no installer $tmp/gone.iso" && [[ ! -e $r/media ]] || fail "an installer that is not there: status $status"

# --- which installer --------------------------------------------------------------------------------------------------
touch "$r/InstallAssistant.pkg" "$tmp/of variable.iso" "$tmp/named.iso"
run extract
extracted "$r/InstallAssistant.pkg" || fail "the installer in the repository: status $status"
rm -r "$media"
export SUGARPLUM_HARNESS_INSTALLER="$tmp/of variable.iso"
run extract
extracted "$SUGARPLUM_HARNESS_INSTALLER" || fail "the installer of the variable: status $status"
rm -r "$media"
FAILS=1 run extract "$tmp/named.iso"
((status == 1)) && [[ -s $CALLS && ! -e $media ]] || fail "a failed extraction: status $status"
# A relative path is one of the caller's folder, not of rust/, where the program runs.
cd "$tmp"
run extract named.iso
extracted "$tmp/named.iso" || fail "a relative path: status $status"

# --- it is there ------------------------------------------------------------------------------------------------------
run check
((status == 0)) && said 'media/20G1443 is complete' || fail "after the extraction: status $status"
run extract named.iso
((status == 0)) && [[ ! -e $CALLS ]] && said 'nothing to extract' || fail "a second extraction: status $status"
rmdir "$media"/{core,extras}
before=$(what_is_there)
for command in check extract; do
    run "$command"
    refused && said 'media/20G1443 lacks core extras. Remove media/20G1443, then run: just extract-media INSTALLER' ||
        fail "$command, and some of it is missing: status $status"
done
[[ $(what_is_there) == "$before" ]] || fail 'the folder that lacks something was changed'

# --- the layout of the scripts before ---------------------------------------------------------------------------------
rm -r "$media"
mkdir -p "$media"/{dyld,opencl,finder-icons} "$r/media/lsd-probe/out"
for old in root ui-resources manifest.txt; do
    mkdir "$media/$old"
    before=$(what_is_there)
    for command in check extract; do
        run "$command"
        refused && said 'has the layout of the scripts before' && said 'Remove media/20G1443 media/lsd-probe (' || fail "$command with $old: status $status"
    done
    [[ $(what_is_there) == "$before" ]] || fail "the old layout with $old was changed"
    rmdir "$media/$old"
done
echo 'media: ok'
