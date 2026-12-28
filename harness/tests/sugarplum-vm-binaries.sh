#!/usr/bin/env bash
# Sourced by the VM runners that start a compositor or a probe: proves which binaries of ours a run used.
# aqua_check_binaries COMPOSITOR_PID PREFIX [INSTALLED]
#                                             call it once the compositor is up and everything is installed in the prefix,
#                                             before the first app. Either of the first two may be empty. INSTALLED is
#                                             /opt/sugarplum for a run of the login session, which uses what is there.
# `just vm-test` stages ~/sugarplum-work/stage/manifest.sha256, the hashes of the files built from the working tree, and passes
# its hash in SUGARPLUM_HARNESS_MANIFEST. The function checks that
#   - the manifest is that one, and every file it lists is as it says;
#   - the running compositor (/proc/PID/exe, not the file on disk) is the listed one;
#   - every file of ours in the prefix is a listed one: a copy an earlier run left there fails. So does a prefix without any, which
#     is the wrong one or cannot be read. With an image they can all be in that;
#   - for the login session, that INSTALLED has the files that are staged for it, no other and none less, in its payload and for
#     Apple's daemons, and that the running compositor is the one in there. Of the listed files that are staged it then looks
#     only at those in stage/, since it needs none of the others, so that it can run from a copy of stage/ alone.
# It prints a `BINARY OK|STALE sha256 path` line for the compositor and each file in the prefix, any `NOT THE CURRENT TREE`
# line of the manifest, and `BINARIES CURRENT`, `BINARIES NOT THE CURRENT TREE`, `BINARIES STALE` (returns 1), or
# `BINARIES UNKNOWN` when the runner was not started by `just vm-test`. All of it is in $logs/binaries.txt, with the manifest
# in $logs/manifest.sha256.
# The caller supplies $work, $stage and $logs, and if the session is that of another user, the array aqua_binaries_as, a command
# that runs another one as that user.
# shellcheck disable=SC2154

# Tests override it.
aqua_binaries_proc=${aqua_binaries_proc:-/proc}
aqua_binaries_as=()

aqua_check_binaries() {
    local out rc=0
    out=$(aqua_binaries_report "$@") || rc=$?
    printf '%s\n' "$out" | tee "$logs/binaries.txt"
    return "$rc"
}

aqua_binaries_report() {
    local pid=$1 prefix=$2 installed=${3:-} listed exe manifest=$stage/manifest.sha256 want=${SUGARPLUM_HARNESS_MANIFEST:-} stale=0 found=0 hash path name staged find_names=()
    local compositor=${SUGARPLUM_HARNESS_WINDOWSERVER_BIN:-$work/bin/sugarplum-windowserver}
    if [[ -s $manifest ]]; then
        cp "$manifest" "$logs/manifest.sha256"
    elif [[ -n $want ]]; then
        echo "BINARIES STALE $manifest is missing"
        return 1
    else
        echo 'BINARIES UNKNOWN nothing was staged by just vm-stage'
        return 0
    fi
    if [[ -n $want && $(sha256sum < "$manifest" | cut -d' ' -f1) != "$want" ]]; then
        echo 'STALE the manifest is not the one just vm-test staged: another vm-stage or vm-test ran since'
        stale=1
    fi
    if [[ -n $installed ]]; then compositor=$installed/payload/bin/sugarplum-windowserver; fi
    listed=$(sed -E "s#^([0-9a-f]{64}  )sugarplum-work/#\\1$work/#" "$manifest")
    if [[ -n $installed ]]; then listed=$(grep -vE "^[0-9a-f]{64}  $work/(bin|media)/" <<< "$listed"); fi
    # Prints `path: FAILED` for each file that differs.
    # An image is mounted over Darling's system directory, and has our dyld and iokitd in the place of the stock ones.
    if [[ -n ${SUGARPLUM_HARNESS_IMAGE:-} ]]; then listed=$(grep -vE '  /usr/local/libexec/darling/usr/(lib/dyld|sbin/iokitd)$' <<< "$listed"); fi
    LC_ALL=C sha256sum --quiet -c - 2>&1 <<< "$listed" || stale=1

    # An image can have a Darling of its own, which the manifest does not list. Its archive is named after the commit.
    local image_darling='' pin
    if [[ -n ${SUGARPLUM_HARNESS_IMAGE:-} && -s /opt/sugarplum/images/$SUGARPLUM_HARNESS_IMAGE/for-current ]]; then
        image_darling=$(< "/opt/sugarplum/images/$SUGARPLUM_HARNESS_IMAGE/for-current")
        pin=$(sed -n 's/^# submodule darling //p' "$manifest")
        if [[ -n $pin && $image_darling == "darling-${pin:0:12}-"* ]]; then
            echo "BINARY OK Darling of image $SUGARPLUM_HARNESS_IMAGE: $image_darling"
        else
            echo "BINARY STALE Darling of image $SUGARPLUM_HARNESS_IMAGE: $image_darling, not of the pinned ${pin:-unknown}"
            stale=1
        fi
    fi

    if [[ -n $pid ]]; then
        hash=$("${aqua_binaries_as[@]}" cat "$aqua_binaries_proc/$pid/exe" | sha256sum | cut -d' ' -f1) || hash=unreadable
        name=sugarplum-work/${compositor#"$work"/} exe=$compositor
        if [[ -n $installed ]]; then
            name=sugarplum-work/stage/payload/bin/sugarplum-windowserver
            exe=$("${aqua_binaries_as[@]}" readlink "$aqua_binaries_proc/$pid/exe") || exe=unreadable
        fi
        if [[ $exe == "$compositor" ]] && grep -qxF "$hash  $name" "$manifest"; then
            echo "BINARY OK $hash $compositor (running, pid $pid)"
        else
            echo "BINARY STALE $hash $exe (running, pid $pid)"
            stale=1
        fi
    fi

    if [[ -n $installed ]]; then
        aqua_binaries_installed "$manifest" sugarplum-work/stage/payload "$installed/payload" || stale=1
        aqua_binaries_installed "$manifest" sugarplum-work/media/daemons "$installed/apple/20G1443/daemons" || stale=1
    fi

    if [[ -n $prefix ]]; then
        staged=$(aqua_binaries_staged "$manifest")
        while read -r _ name; do find_names+=(-o -name "$name"); done <<< "$staged"
        while IFS= read -r path; do
            found=1
            hash=$("${aqua_binaries_as[@]}" cat "$path" | sha256sum | cut -d' ' -f1)
            if grep -qxF "$hash ${path##*/}" <<< "$staged"; then
                echo "BINARY OK $hash $path"
            else
                echo "BINARY STALE $hash $path"
                stale=1
            fi
        done < <("${aqua_binaries_as[@]}" find "$prefix" ${SUGARPLUM_HARNESS_IMAGE:+"/opt/sugarplum/images/$SUGARPLUM_HARNESS_IMAGE/libexec/darling"} -xdev -type f ! -path "*/usr/share/file/*" \( "${find_names[@]:1}" \) 2>/dev/null | sort)
        if ((!found)); then
            echo "BINARY STALE none of ours was found in $prefix"
            stale=1
        fi
    fi

    grep '^# NOT THE CURRENT TREE' "$manifest" | cut -c3- || true
    if ((stale)); then
        echo 'BINARIES STALE this run does not use the binaries just vm-test staged'
        return 1
    elif [[ -z $want ]]; then
        echo 'BINARIES UNKNOWN not started by just vm-test: they match the last just vm-stage, not necessarily the working tree'
    elif grep -q '^# NOT THE CURRENT TREE' "$manifest"; then
        echo "BINARIES NOT THE CURRENT TREE manifest $want"
    else
        echo "BINARIES CURRENT manifest $want"
    fi
}

# Fails unless FOLDER has exactly the files that the manifest lists in LISTED, with the same content. Prints one line, and one
# more for each file that is different, missing (`<`) or not listed (`>`).
aqua_binaries_installed() { # MANIFEST LISTED FOLDER
    local want have
    want=$(sed -nE "s#^([0-9a-f]{64}  )$2/#\\1./#p" "$1" | LC_ALL=C sort -k 2)
    have=$(cd "$3" 2>/dev/null && find . ! -type d -exec sha256sum {} + | LC_ALL=C sort -k 2)
    if [[ -n $want && $want == "$have" ]]; then
        echo "BINARY OK $3 has the $(wc -l <<< "$want" | tr -d ' ') staged files and no other"
        return 0
    fi
    echo "BINARY STALE $3 is not what is staged (sugarplum-vm-sddm-session.sh install):"
    diff <(cat <<< "$want") <(cat <<< "$have") | grep '^[<>]'
    return 1
}

# `sha256 name` for each binary of ours in the manifest, with the name it has in a prefix. The tracer is left out: a run that
# uses it installs it later, when it launches an app.
aqua_binaries_staged() {
    sed -nE 's#^([0-9a-f]{64})  sugarplum-work/(stage|media/daemons)/(.*/)?([^/]*)$#\1 \4#p' "$1" |
        sed 's/ dyld-cache-probe$/ dyld/; s/ libdyld-cache-probe\.dylib$/ libdyld.dylib/; s/ iokitd-patched$/ iokitd/' |
        grep -vE '\.(sh|py|gdb|txt|plist|sb|conf|desktop|sha256)$| libsugarplum-trace\.dylib$| sugarplum-windowserver$'
}
