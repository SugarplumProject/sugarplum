#!/usr/bin/env bash
# Retry missing cache images and, optionally, framework binding failures.
# SUGARPLUM_HARNESS_IMAGES_APP=dock (default finder) probes sugarplum-vm-dock.sh and appends to dock-images.txt instead.
set -euo pipefail
case ${SUGARPLUM_HARNESS_IMAGES_APP:-finder} in
    finder) runner=sugarplum-vm-finder.sh list=payload/images/finder-images.txt ;;
    dock) runner=sugarplum-vm-dock.sh list=payload/images/dock-images.txt ;;
    *) echo "SUGARPLUM_HARNESS_IMAGES_APP must be finder or dock (got '${SUGARPLUM_HARNESS_IMAGES_APP}')" >&2; exit 2 ;;
esac
cd "$HOME/sugarplum-work/stage"
test -s sugarplum-cache-paths
# The runners use what is installed, and compare that with the manifest of what is staged.
bash sugarplum-vm-install.sh
use_list() {
    sed -i -E "s#^[0-9a-f]{64}(  sugarplum-work/stage/$list)\$#$(sha256sum < "$list" | cut -d' ' -f1)\1#" manifest.sha256
    grep -q "^# NOT THE CURRENT TREE: $list" manifest.sha256 || sed -i "1i # NOT THE CURRENT TREE: $list was made longer by sugarplum-vm-finder-images.sh" manifest.sha256
    bash sugarplum-vm-install.sh
}
for ((n=0; n<16; n++)); do
    rc=0
    output=$(bash "$runner") || rc=$?
    echo "$output"
    logs=$(sed -n 's/^LOGS=//p' <<< "$output")
    [[ $rc == 134 && -f $logs/app.log ]] || exit "$rc"
    trace=$logs/app.log
    if grep -q 'Reason: image not found' "$trace"; then
        path=$(sed -n 's/^dyld: Library not loaded: //p' "$trace")
    elif [[ ${SUGARPLUM_HARNESS_FINDER_BINDINGS:-0} == 1 ]] && grep -q '^dyld: Symbol not found:' "$trace"; then
        # The abort payload repeats dyld's report. Read only the first one.
        path=$(sed -n '/^  Expected in: /{s///;p;q;}' "$trace")
        # Darling frameworks may import NSError from the already selected
        # CoreFoundation. In that case switch the importing framework.
        if [[ $path == /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation ]] &&
            grep -Fxq "dyld: Symbol not found: _OBJC_CLASS_\$_NSError" "$trace"; then
            path=$(sed -n '/^  Referenced from: /{s///;s/ (which was built for .*//;p;q;}' "$trace")
        fi
        [[ $path == /System/Library/Frameworks/* || $path == /System/Library/PrivateFrameworks/* ]] || exit "$rc"
    else
        exit "$rc"
    fi
    [[ -n $path && $path != *$'\n'* ]] || exit "$rc"
    grep -Fxq "$path" sugarplum-cache-paths || exit "$rc"
    if [[ $path == /System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight ]]; then
        echo "SkyLight, or a symbol in it, is missing although the app runs on Apple's from the cache: see the dyld lines of $trace" >&2
        exit "$rc"
    fi
    if grep -Fxq "$path" payload/images/calculator-boundary-selection.txt; then exit "$rc"; fi
    if grep -Fxq "$path" payload/images/finder-images.txt 2>/dev/null; then exit "$rc"; fi
    if grep -Fxq "$path" payload/images/dock-images.txt 2>/dev/null; then exit "$rc"; fi
    ((n < 15)) || exit "$rc"
    echo "$path" >> "$list"
    use_list
done
