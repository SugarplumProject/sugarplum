#!/usr/bin/env bash
# Sourced by the VM runners that start a compositor or a probe: proves which binaries of ours a run used.
# aqua_check_binaries COMPOSITOR_PID PREFIX   call it once the compositor is up and everything is installed in the prefix, before the
#                                             first app. Either may be empty
# `just vm-test` stages ~/sugarplum-work/stage/manifest.sha256, the hashes of the files built from the working tree, installs them, and
# passes the manifest's hash in SUGARPLUM_HARNESS_MANIFEST. The function checks that
#   - the manifest is that one, and every file it lists in stage/ is as it says;
#   - /opt/sugarplum has the files that are staged for it, no other and none less, in its payload and for Apple's daemons;
#   - the system image in use is the payload's, was made from these files and from a Darling of the pinned commit, and still has
#     our files, Darling's programs of our fork (DARLING below) and Apple's daemons as it was made with;
#   - the running compositor (/proc/PID/exe, not the file on disk) is the one in the payload;
#   - the prefix was got ready for this image, and nothing of ours or anybody's in it hides a file of the image, but for what the
#     running system writes (prefix_own in runtime/prefix.sh).
# It prints a `BINARY OK|STALE` line for the compositor, the image and each of these files in there, any `NOT THE CURRENT TREE`
# line of the manifest, and `BINARIES CURRENT`, `BINARIES NOT THE CURRENT TREE`, `BINARIES STALE` (returns 1), or
# `BINARIES UNKNOWN` when the runner was not started by `just vm-test`. All of it is in $logs/binaries.txt, with the manifest
# in $logs/manifest.sha256.
# The caller supplies $work, $stage and $logs and has sourced sugarplum-vm-runtime.sh, and if the session is that of another user, it
# sets the array aqua_binaries_as, a command that runs another one as that user.
# shellcheck disable=SC2154

# Tests override these two.
aqua_binaries_proc=${aqua_binaries_proc:-/proc}
aqua_binaries_root=${aqua_binaries_root:-/opt/sugarplum}
aqua_binaries_as=()

aqua_check_binaries() {
    local out rc=0
    out=$(aqua_binaries_report "$@") || rc=$?
    printf '%s\n' "$out" | tee "$logs/binaries.txt"
    return "$rc"
}

aqua_binaries_report() {
    local pid=$1 prefix=$2 listed exe hash manifest=$stage/manifest.sha256 want=${SUGARPLUM_HARNESS_MANIFEST:-} stale=0
    local compositor
    # `payload` is a link, and a process has the real path.
    compositor=$(readlink -f "$aqua_binaries_root/payload")/bin/sugarplum-windowserver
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
    # Those in media/ are only looked at where they are installed, so that a run needs no more than a copy of stage/.
    listed=$(sed -nE "s#^([0-9a-f]{64}  )sugarplum-work/stage/#\\1$stage/#p" "$manifest")
    # Prints `path: FAILED` for each file that differs.
    LC_ALL=C sha256sum --quiet -c - 2>&1 <<< "$listed" || stale=1

    if [[ -n $pid ]]; then
        hash=$("${aqua_binaries_as[@]}" cat "$aqua_binaries_proc/$pid/exe" | sha256sum | cut -d' ' -f1) || hash=unreadable
        exe=$("${aqua_binaries_as[@]}" readlink "$aqua_binaries_proc/$pid/exe") || exe=unreadable
        if [[ $exe == "$compositor" ]] && grep -qxF "$hash  sugarplum-work/stage/payload/bin/sugarplum-windowserver" "$manifest"; then
            echo "BINARY OK $hash $compositor (running, pid $pid)"
        else
            echo "BINARY STALE $hash $exe (running, pid $pid)"
            stale=1
        fi
    fi

    aqua_binaries_installed "$manifest" sugarplum-work/stage/payload "$aqua_binaries_root/payload" || stale=1
    aqua_binaries_installed "$manifest" sugarplum-work/media/daemons "$aqua_binaries_root/apple/20G1443/daemons" shared || stale=1
    aqua_binaries_image "$manifest" || stale=1
    if [[ -n $prefix ]]; then aqua_binaries_prefix "$prefix" || stale=1; fi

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
# more for each file that is different, missing (`<`) or not listed (`>`). image-id, development and name are
# install.sh's own. With `shared`, files that are not listed are only named: Apple's folder is the same for all installed versions, and the
# tree of another one can need more of Apple's files. A run uses none of them, as the image was made from the listed ones
# (aqua_binaries_image).
aqua_binaries_installed() { # MANIFEST LISTED FOLDER [shared]
    local want have others=''
    want=$(sed -nE "s#^([0-9a-f]{64}  )$2/#\\1./#p" "$1" | LC_ALL=C sort -k 2)
    have=$(cd "$3" 2>/dev/null && find . ! -type d ! -path ./image-id ! -path ./development ! -path ./name -exec sha256sum {} + | LC_ALL=C sort -k 2)
    if [[ ${4:-} == shared ]]; then
        others=$(awk 'NR == FNR { listed[substr($0, 67)]; next } !(substr($0, 67) in listed)' <(cat <<< "$want") <(cat <<< "$have"))
        if [[ -n $others ]]; then have=$(grep -vxF -- "$others" <<< "$have"); fi
    fi
    if [[ -n $want && $want == "$have" ]]; then
        if [[ -n $others ]]; then
            echo "BINARY OK $3 has the $(wc -l <<< "$want" | tr -d ' ') staged files. Of another tree are:"
            sed -E 's/^[0-9a-f]{64} +/  /' <<< "$others"
        else
            echo "BINARY OK $3 has the $(wc -l <<< "$want" | tr -d ' ') staged files and no other"
        fi
        return 0
    fi
    echo "BINARY STALE $3 is not what is staged (sugarplum-vm-install.sh):"
    diff <(cat <<< "$want") <(cat <<< "$have") | grep '^[<>]'
    return 1
}

# The image in use (image.json, see runtime/image.py) against the manifest.
aqua_binaries_image() { # MANIFEST
    python3 -I - "$1" "$aqua_binaries_root" "$stage/darling-archive.sha256" <<'PY'
import hashlib, json, os, re, sys

manifest, root, archive_hash = sys.argv[1:]
ARCHIVE = "payload:darling/darling.tar.zst"
# What we change in Darling is in these. The archive's hash says that they are those of the pinned commit.
DARLING = ("bin/darling", "bin/darlingserver", "libexec/darling/usr/libexec/darling/mldr", "libexec/darling/usr/sbin/iokitd")
stale = False


def say(ok, text):
    global stale
    stale |= not ok
    print(f"BINARY {'OK' if ok else 'STALE'} {text}")


def read(path):
    with open(path, encoding="utf-8") as stream:
        return stream.read()


try:
    image = os.path.realpath(f"{root}/current", strict=True)
    record = json.loads(read(f"{image}/image.json"))
    belongs = read(f"{root}/payload/image-id").strip()
    archive = read(archive_hash).split()
except (OSError, ValueError) as error:
    say(False, f"{root}/current is no image of the payload: {error}")
    sys.exit(1)
text = read(manifest)
staged = {name: digest for digest, name in re.findall(r"(?m)^([0-9a-f]{64})  sugarplum-work/(.*)$", text)}

say(record["id"] == os.path.basename(image) == belongs, f"image {record['id']} at {image}, and the payload's is {belongs}")
wrong = 0
for source, digest in record["inputs"].items():
    kind, _, name = source.partition(":")
    if kind == "payload":
        listed = staged.get(f"stage/payload/{name}")
    elif name.startswith("daemons/"):
        listed = staged.get(f"media/{name}")
    else:
        # One of Apple's trees, which nothing builds.
        continue
    if listed != digest:
        wrong += 1
        say(False, f"{digest} {source}, which the image was made from, and staged is {listed or 'none'}")
if not wrong:
    say(True, "the image was made from the staged files")

pin = re.search(r"(?m)^# submodule darling ([0-9a-f]{40})$", text)
commit = pin[1] if pin else "unknown"
say(len(archive) == 2 and archive[0] == record["inputs"].get(ARCHIVE) and archive[1].startswith(f"darling-{commit[:12]}-"),
    f"the image's Darling is {archive[-1] if archive else 'unknown'}, and pinned is {commit}")

for path in DARLING:
    if path not in record["paths"]:
        say(False, f"{image}/{path} is not in the image")
for path, entry in sorted(record["paths"].items()):
    if entry["type"] != "file":
        continue
    if path not in DARLING and (entry["from"] == ARCHIVE or not entry["from"].startswith(("payload:", "apple:daemons/"))):
        continue
    try:
        with open(f"{image}/{path}", "rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
    except OSError as error:
        digest = error.strerror
    say(digest == entry["sha256"], f"{digest} {image}/{path}")
sys.exit(stale)
PY
}

aqua_binaries_prefix() { # PREFIX
    "${aqua_binaries_as[@]}" python3 -I - "$aqua_binaries_root" "$1" "${prefix_own[@]}" <<'PY'
import importlib.util, os, sys

root, prefix, *own = sys.argv[1:]
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("prefix_files", f"{root}/payload/runtime/prefix-files.py")
prefix_files = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prefix_files)
image = os.path.realpath(f"{root}/current")
try:
    with open(f"{prefix}/.sugarplum-image-prefix", encoding="utf-8") as stream:
        ready = f"image {os.path.basename(image)}" in stream.read().splitlines()
    unknown = []
    found = list(prefix_files.hiding(prefix, f"{image}/libexec/darling", own, unknown))
except (OSError, ValueError) as error:
    sys.exit(print(f"BINARY STALE {prefix} is no prefix of the image, or cannot be read: {error}") or 1)
if not ready:
    print(f"BINARY STALE {prefix} was not got ready for this image")
for path in found:
    print(f"BINARY STALE {prefix}/{path} hides the image's")
for each in unknown:
    print(f"BINARY STALE {prefix}: could not look at {each}")
if ready and not found and not unknown:
    print(f"BINARY OK {prefix} hides nothing of the image")
sys.exit(bool(found or unknown) or not ready)
PY
}
