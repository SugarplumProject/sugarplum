#!/usr/bin/env bash
# Offline test (no VM, no Docker) of harness/vm/vm-current.sh, through `vm-test.sh`, `vm-stage.sh` and `vm-deploy.sh` in a small
# fake repository: its build scripts write their sources into their outputs, vm-ssh.sh runs its command in a local directory that
# stands for the VM's home, the installation makes a small image, and the runner is a stub that calls the real aqua_check_binaries.
# It checks that a test never runs on a binary that is not the current tree's: a changed, untracked or half-written source,
# another container image, a stale copy in dist/, on the VM, among the installed files, in the image or in the running compositor, a
# file in the prefix that hides one of the image, a missing file and a failed build. And that nothing is
# built or copied when everything is current, and that another compositor tested on purpose is reported. `just deploy` copies nothing to a
# VM whose package is not this tree's, and `just deploy --package` builds one and copies only that.
# shellcheck disable=SC2015,SC2016 # `a && b || fail` is meant so; the stubs and hooks expand their own variables
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
T=$(mktemp -d)
T=$(cd "$T" && pwd -P)
export T
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; echo "--- last output:" >&2; tail -25 "$T/out" >&2; exit 1; }
unset "${!SUGARPLUM_@}"

# --- the fake repository --------------------------------------------------------------------------------------------
r=$T/repo
mkdir -p "$r"/{harness/{vm,tools,tests,probes,macos-probe},runtime/{image,session/sddm},compat/{src,shims},rust/{crates/ws/src,scripts},scripts,config/cache-allowlists,docs}
cp "$repo"/harness/vm/*.sh "$r/harness/vm/"
cp "$repo"/harness/tools/{tree-sig.py,media.sh} "$r/harness/tools/"
cp "$repo"/scripts/{in-submodule,submodule-pin}.sh "$r/scripts/"
mkdir "$r/scripts/lib"
cp "$repo"/scripts/lib/{builds,package}.sh "$r/scripts/lib/"
cp "$here"/sugarplum-vm-{binaries,back}.sh "$r/harness/tests/"
printf '%s\n' SUGARPLUM_HARNESS_DEBIAN_VM_USER=tester "SUGARPLUM_HARNESS_DEBIAN_VM_PASSWORD=\"a pass'word\"" SUGARPLUM_HARNESS_DEBIAN_VM_PORT=1 > "$r/.env"
echo 'one' > "$r/rust/crates/ws/src/main.rs"
for f in rust/{Cargo.toml,Cargo.lock,flake.nix,flake.lock} compat/build-lib.sh compat/src/a.c compat/shims/a.c harness/probes/a.c \
    harness/tests/sugarplum-vm-a.gdb harness/tests/sugarplum-vm-a.py runtime/{a.sh,paths.sh,a.py,image.manifest,image/a.sh} runtime/session/sugarplum-session.sh \
    runtime/session/sddm/sugarplum.desktop runtime/session/sddm/sugarplum-sddm.conf harness/macos-probe/a.c \
    config/cache-allowlists/{dock-images,finder-images,systemuiserver-images,controlcenter-images,calculator-boundary-selection}.txt docs/a.md; do echo "$f" > "$r/$f"; done
cp "$repo/runtime/prefix-files.py" "$r/runtime/"
# What the package has besides the payload, and its version.
units=rust/crates/installer/setup/systemd/sugarplum-setup
mkdir -p "$r/${units%/*}"
for f in "$units".{service,sysusers.conf}; do echo "$f" > "$r/$f"; done
printf '[workspace.package]\nversion = "0.1.0"\n' > "$r/rust/Cargo.toml"
# Each build logs its name, does what the file $T/hook says, and writes what it was built from.
cat > "$T/build-lib.sh" <<'SH'
set -e
cd "$T/repo" # rust's builds start in its folder
echo "$1" >> "$T/builds"
put() { mkdir -p "$(dirname "$1")"; { echo "$1"; cat rust/crates/ws/src/*.rs compat/*/*.c harness/probes/*.c; } > "$1"; chmod 755 "$1"; }
if [[ $1 == "$(cat "$T/hook-build" 2>/dev/null)" ]]; then eval "$(cat "$T/hook")"; fi
SH
builder() { # SCRIPT NAME OUTPUT...
    local script=$r/$1 name=$2
    shift 2
    { echo '#!/usr/bin/env bash'; echo "source $T/build-lib.sh $name"; for f in "$@"; do echo "put $f"; done; } > "$script"
    chmod 755 "$script"
}
builder rust/scripts/build-windowserver.sh windowserver dist/windowserver/sugarplum-windowserver
# The same script builds the command, too, if it is asked for that.
{ sed 's/ windowserver$/ sugarplum/; s|^put .*|put dist/sugarplum/sugarplum|' "$r/rust/scripts/build-windowserver.sh" > "$T/build-command.sh"; }
sed -i.bak "1a\\
if [[ \$1 == --command ]]; then exec bash $T/build-command.sh; fi" "$r/rust/scripts/build-windowserver.sh"
rm "$r/rust/scripts/build-windowserver.sh.bak"
builder compat/build-overlays.sh overlays dist/overlays/System/Library/CoreServices/SystemVersion.plist \
    dist/overlays/usr/lib/lib{sugarplum-preference-access,sugarplum-mounted-volumes,sugarplum-system-gaps}.dylib
builder rust/scripts/build-mach-o.sh mach-o dist/mach-o/{sugarplum-mach-relay,sugarplum-render-server}
builder harness/probes/build.sh probes dist/probes/{memory-entry-probe,xpc-shmem-probe,mach-latency-probe,freadlink-probe,finder-services-probe}
# The overlay build first removes what an earlier one left, by the real script's own line.
clean=$(grep '^rm -rf "${overlay_dir:?}"/' "$repo/compat/build-overlays.sh")
sed -i.bak "2a\\
overlay_dir=dist/overlays; $clean" "$r/compat/build-overlays.sh"
builder compat/shims/build-finder-compat.sh finder dist/overlays/finder/{libsystem_eligibility,libfinder-page-trace}.dylib
builder compat/shims/build-apple-lsd.sh apple-lsd dist/apple-lsd/lsd/{RunningBoard,libapple-lsd-shim.dylib}
# Apple's files, as `just extract-media` leaves them.
mkdir -p "$r"/media/20G1443/{dyld,daemons,ui,opencl,core,finder-icons,apps,extras}
for f in launchservicesd lsd filecoordinationd iconservicesd; do echo "$f" > "$r/media/20G1443/daemons/$f"; done
builder compat/shims/build-apple-lsd-list.sh apple-lsd-list dist/apple-lsd/list/apple-lsd-list
builder compat/shims/build-apple-db.sh apple-db dist/apple-lsd/db/libapple-db-shim.dylib
builder compat/shims/build-apple-filecoordination.sh apple-filecoordination dist/apple-lsd/filecoordination/libapple-filecoordination-shim.dylib
builder compat/shims/build-apple-icons.sh apple-icons dist/apple-lsd/icons/libapple-icons-shim.dylib
builder compat/shims/build-apple-fonts.sh apple-fonts dist/apple-lsd/fonts/libapple-fonts-shim.dylib
builder compat/shims/build-apple-appleevents.sh apple-appleevents dist/apple-lsd/appleevents/libapple-appleevents-shim.dylib
builder compat/shims/build-apple-cvms.sh apple-cvms dist/apple-lsd/cvms/libapple-cvms-shim.dylib
builder scripts/build-dyld-probe.sh dyld-cache-probe dist/dyld-cache-probe dist/libdyld-cache-probe.dylib
builder harness/macos-probe/build.sh trace dist/macos-probe/libsugarplum-trace.dylib
mkdir -p "$r/scripts/container"
echo probe > "$r/scripts/container/build-dyld-probe-inner.sh"
# darling and darling-dyld are only pinned, not checked out.
git init -q "$r"
pin() { git -C "$r" update-index --add --cacheinfo "160000,$2,$1"; } # NAME COMMIT
pin1=$(printf '1%.0s' {1..40}) pin2=$(printf '2%.0s' {1..40}) dyld1=$(printf 'd%.0s' {1..40}) dyld2=$(printf 'e%.0s' {1..40})
pin darling "$pin1"
pin darling-dyld "$dyld1"
darling="darling-${pin1:0:12}-x86_64-debian13-opt-sugarplum-current"
mkdir "$r/dist"
# rust and compat are Git repositories of their own; here they need not be registered as submodules.
for d in "$r/rust" "$r/compat"; do
    git init -q "$d"
    git -C "$d" add .
    git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm one
done
echo archive > "$r/dist/$darling.tar.zst"
printf 'commit: %s\nupstream: %s\n' "$pin1" "$pin2" > "$r/dist/$darling.manifest.txt"
(cd "$r/dist" && shasum -a 256 "$darling.tar.zst") > "$r/dist/$darling.tar.zst.sha256"

# --- the fake VM ----------------------------------------------------------------------------------------------------
vm=$T/vm
mkdir -p "$vm" "$T/bin" "$T/vmbin"
cat > "$r/harness/vm/vm-ssh.sh" <<'SH'
#!/usr/bin/env bash
if [[ -e $T/vm-down ]]; then exit 255; fi
echo "${1:0:60}" | head -1 >> "$T/ssh"
cd "$T/vm" && HOME=$T/vm PATH=$T/vmbin:$PATH exec bash -c "${*//cd \/opt\//cd $T/opt/}"
SH
# `flock FILE COMMAND` and `flock -n FD`: nobody else is on this VM (test-vm-lock.sh tests the lock), and it has no processes.
printf '#!/bin/sh\nif [ "$1" = -n ]; then exit 0; fi\nshift\nexec "$@"\n' > "$T/vmbin/flock"
printf '#!/bin/sh\n' > "$T/vmbin/ps"
# macOS has no /proc, where a run reads its start time.
printf '#!/bin/sh\ncase $1 in /proc/*) ;; *) exec /bin/cat "$@" ;; esac\n' > "$T/vmbin/cat"
# The files of the package are below $T/package. The command says how it was called.
printf '#!/bin/sh\nif [ "$1" != -c ]; then exec %s "$@"; fi\nsed "s|  /usr/|  $T/package/usr/|" | %s "$@" | sed "s|^$T/package||"\n' "$(type -P sha256sum)"{,} > "$T/vmbin/sha256sum"
printf '#!/bin/sh\necho "command $*"\n[ ! -e "$T/doctor-fails" ]\n' > "$T/vmbin/sugarplum"
printf '#!/bin/sh\n[ -e "$T/session" ] && echo 4711\n' > "$T/vmbin/pgrep"
# Docker's answer is the images' layers; vm-test.sh samples no thermal state off macOS.
printf '#!/bin/sh\ncat "$T/layers"\n' > "$T/bin/docker"
printf '#!/bin/sh\necho Linux\n' > "$T/bin/uname"
# in-submodule.sh runs `nix develop . -c COMMAND...`.
printf '#!/bin/sh\nshift 3\nexec "$@"\n' > "$T/bin/nix"
echo layers1 > "$T/layers"
chmod 755 "$T"/bin/* "$T"/vmbin/* "$r"/harness/vm/*.sh
export PATH=$T/bin:$PATH
# What the real one leaves in /opt/sugarplum, of which this has only what aqua_check_binaries reads. The image has two of our files.
opt=$T/opt/sugarplum
cat > "$r/harness/tests/sugarplum-vm-install.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ -e $T/install-fails ]]; then echo 'install: somebody has a session'; exit 1; fi
if [[ $1 == package && -e $T/hook-apt ]]; then r=$T/repo; . "$T/hook-apt"; fi
echo "with: $*"
# The script that vm-deploy.sh has to copy with this one.
[[ -s ${0%/*}/sugarplum-vm-back.sh ]]
if [[ ${1:-} == package ]]; then echo "from ${0%/*}: $(cat "$2")"; exit; fi
rm -rf "${T:?}/opt"
mkdir -p "$T/opt/sugarplum/apple/20G1443" "$T/opt/sugarplum/images" "$T/opt/sugarplum/versions"
cp -R "$HOME/sugarplum-work/stage/payload" "$T/opt/sugarplum/versions/0123456789ab"
ln -s versions/0123456789ab "$T/opt/sugarplum/payload"
echo "$2" > "$T/opt/sugarplum/payload/name"
cp -R "$HOME/sugarplum-work/media/daemons" "$T/opt/sugarplum/apple/20G1443/"
python3 - "$T/opt/sugarplum" <<'PY'
import hashlib, json, pathlib, shutil, sys
root = pathlib.Path(sys.argv[1])
def digest(path): return hashlib.sha256(path.read_bytes()).hexdigest()
inputs = {f"payload:{name}": digest(root / "payload" / name) for name in (
    "darling/darling.tar.zst", "darling/dyld-cache-probe", "overlays/usr/lib/libsugarplum-system-gaps.dylib")}
inputs |= {"apple:daemons/lsd": digest(root / "apple/20G1443/daemons/lsd"), "apple:ui": "a tree of Apple's"}
name = hashlib.sha256(json.dumps(inputs).encode()).hexdigest()[:16]
system = root / "images" / name / "libexec/darling"
paths = {f"libexec/darling/{folder}": {"type": "folder"} for folder in ("private", "private/var", "usr", "usr/lib")}
for path, source in {"usr/lib/dyld": "darling/dyld-cache-probe", "usr/lib/libsugarplum-system-gaps.dylib": "overlays/usr/lib/libsugarplum-system-gaps.dylib"}.items():
    (system / path).parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(root / "payload" / source, system / path)
    paths[f"libexec/darling/{path}"] = {"type": "file", "sha256": digest(system / path), "from": f"payload:{source}"}
for path, source in {"bin/darling": "", "bin/darlingserver": "", "libexec/darling/usr/libexec/darling/mldr": "", "libexec/darling/usr/sbin/iokitd": "",
                     "libexec/darling/usr/libexec/lsd": "apple:daemons/lsd", "libexec/darling/bin/ls": ""}.items():
    file = root / "images" / name / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(path)
    paths[path] = {"type": "file", "sha256": digest(file), "from": source or "payload:darling/darling.tar.zst"}
(root / "images" / name / "image.json").write_text(json.dumps({"format": 1, "id": name, "inputs": inputs, "paths": paths}))
(root / "current").symlink_to(f"images/{name}")
(root / "payload/image-id").write_text(name + "\n")
PY
echo installed
SH
# The runner: gets a prefix ready and "starts" the compositor, or the file that $T/running names.
cat > "$r/harness/tests/sugarplum-vm-native-events.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
work=$HOME/sugarplum-work stage=$HOME/sugarplum-work/stage logs=$HOME/logs prefix=$HOME/prefix opt=$T/opt/sugarplum
aqua_binaries_proc=$HOME/proc aqua_binaries_root=$opt prefix_own=('.*' 'Library/Caches/*')
mkdir -p "$logs" "$prefix"/{usr/lib,private/var} "$HOME/proc/7"
source "$stage/sugarplum-vm-binaries.sh"
printf 'layout 1\nimage %s\n' "$(basename "$(readlink -f "$opt/current")")" > "$prefix/.sugarplum-image-prefix"
ln -sfn "$(cat "$T/running" 2>/dev/null || echo "$opt/versions/0123456789ab/bin/sugarplum-windowserver")" "$HOME/proc/7/exe"
eval "$(cat "$T/hook-runner" 2>/dev/null)"
aqua_check_binaries 7 "$prefix"
echo "RAN $*"
SH

run() { # COMMAND...: its output in $T/out, its status in $status; the builds and ssh calls of this command only
    : > "$T/builds"
    : > "$T/ssh"
    status=0
    "$@" > "$T/out" 2>&1 < /dev/null || status=$?
}
vm_test() { run "$r/harness/vm/vm-test.sh" "${@:-calculator}"; }
builds() { sort "$T/builds" | paste -sd' ' -; }
staged() { sed -n 's/^\[.*\] staging ~\///p' "$T/out" | sed 's|.*/||' | sort | paste -sd' ' -; }
said() { grep -qF -- "$1" "$T/out"; }
ran() { ((status == 0)) && said installed && said RAN; }
# The run stopped before the test: the runner's command never reached the VM.
stopped() { ((status != 0)) && ! grep -q '^export SUGARPLUM_HARNESS_VM_LOCK_TOKEN=' "$T/ssh"; }
ws=$vm/sugarplum-work/stage/payload/bin/sugarplum-windowserver
all='apple-appleevents apple-cvms apple-db apple-filecoordination apple-fonts apple-icons apple-lsd apple-lsd-list dyld-cache-probe finder mach-o overlays probes windowserver'

# --- current --------------------------------------------------------------------------------------------------------
vm_test
ran || fail 'the first run'
[[ $(builds) == "$all" ]] || fail "the first run built: $(builds)"
[[ $(cat "$ws") == *one* && -x $ws ]] || fail 'the compositor did not reach the payload'
said "BINARIES CURRENT manifest $(shasum -a 256 < "$vm/sugarplum-work/stage/manifest.sha256" | cut -d' ' -f1)" || fail 'no proof line'
said "BINARY OK $(shasum -a 256 < "$ws" | cut -d' ' -f1) $opt/versions/0123456789ab/bin/sugarplum-windowserver (running, pid 7)" || fail 'the compositor hash is not printed'
[[ $(grep -c '^BINARY OK' "$vm/logs/binaries.txt") == 14 ]] || fail "the log directory lacks the compositor, the image, its two files, Darling's four, Apple's daemon or the prefix: $(cat "$vm/logs/binaries.txt")"
said "BINARY OK the image's Darling is $darling.tar.zst, and pinned is $pin1" || fail 'the commit of the Darling is not printed'
cmp -s "$vm/logs/manifest.sha256" "$vm/sugarplum-work/stage/manifest.sha256" || fail 'the log directory lacks the manifest'
for d in rust compat; do
    grep -qx "# submodule $d $(git -C "$r/$d" rev-parse HEAD)" "$vm/logs/manifest.sha256" || fail "the manifest does not name the commit of $d"
done
grep -qx "# submodule darling $pin1" "$vm/logs/manifest.sha256" && grep -qx "# submodule darling-dyld $dyld1" "$vm/logs/manifest.sha256" ||
    fail 'the manifest does not name the pins of darling and darling-dyld'
if grep -rq "pass'word\|vm-askpass" "$vm/logs"; then fail 'the logs mention the askpass script'; fi
[[ $(sh "$vm/sugarplum-work/stage/vm-askpass.sh") == "a pass'word" ]] || fail 'the askpass script'
[[ -z $(find "$vm" -name '.incoming*') && ! -e $r/target/vm-stage/manifest.sha256.files ]] || fail 'temporary files are left'

# The version has the name of the branch, or of the commit, with the characters that a name can have.
installs() { sed -n 's/^with: //p' "$T/out"; }
named() { # BRANCH NAME
    git -C "$r" symbolic-ref HEAD "refs/heads/$1"
    vm_test
    ran && [[ $(installs) == "--name $2 --temporary" ]] || fail "the name of the branch $1: $(installs)"
}
named 'wip@home(x)=ü' wip-home-x----
named 0123456789ab branch-0123456789ab
named _x branch-_x
named feature/a-b feature/a-b
# A runner never starts on what an earlier installation left.
touch "$T/install-fails"
vm_test
((status != 0)) && said 'somebody has a session' && ! said RAN && ! said BINARIES || fail "a failed installation: status $status"
rm "$T/install-fails"

vm_test
ran && [[ -z $(builds) && -z $(staged) && $(wc -l < "$T/ssh") -eq 3 ]] || fail "a current tree: built '$(builds)', staged '$(staged)', $(wc -l < "$T/ssh") ssh calls"
run "$r/harness/vm/vm-stage.sh"
((status == 0)) && [[ -z $(builds) && $(wc -l < "$T/ssh") -eq 2 ]] || fail 'vm-stage on a current tree'

echo changed >> "$r/docs/a.md"
echo '# changed' >> "$r/harness/tests/sugarplum-vm-a.py"
vm_test
ran && [[ -z $(builds) && $(staged) == 'manifest.sha256 sugarplum-vm-a.py' ]] || fail "a harness change: built '$(builds)', staged '$(staged)'"

# --- sources and builds ---------------------------------------------------------------------------------------------
# Content decides, not the time: the changed source is as old as before.
touch -r "$r/rust/crates/ws/src/main.rs" "$T/time"
echo two > "$r/rust/crates/ws/src/main.rs"
touch -r "$T/time" "$r/rust/crates/ws/src/main.rs"
vm_test
ran && [[ $(builds) == 'mach-o windowserver' && $(cat "$ws") == *two* ]] || fail "a changed source: built '$(builds)'"
echo untracked > "$r/rust/crates/ws/src/new.rs"
vm_test
ran && [[ $(builds) == 'mach-o windowserver' && $(cat "$ws") == *untracked* ]] || fail "an untracked source: built '$(builds)'"
grep -qx "# submodule rust $(git -C "$r/rust" rev-parse HEAD)-dirty" "$vm/logs/manifest.sha256" || fail 'the manifest does not say that rust has changes'
# rust/flake.lock pins rustc and the message definitions, which the builds generate code from with a crate of rust.
for f in flake.lock crates/generator.rs; do
    echo changed >> "$r/rust/$f"
    vm_test
    ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "another $f of rust: built '$(builds)'"
done
# So does a folder that the caller names instead, by the content of its files and of the table beside it. One of a development
# shell is what the lock pins.
mkdir -p "$T/protocol/definitions/routines"
definition=$T/protocol/definitions/routines/One.sky
echo definition > "$definition"
echo table > "$T/protocol/one.tsv"
export SUGARPLUM_HARNESS_MIG_DEFINITIONS=$T/protocol/definitions
vm_test
ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "other message definitions: built '$(builds)'"
vm_test
ran && [[ -z $(builds) ]] || fail "the same message definitions: built '$(builds)'"
for f in "$definition" "$T/protocol/one.tsv"; do
    touch -r "$f" "$T/time"
    echo changed > "$f"
    touch -r "$T/time" "$f"
    vm_test
    ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "changed message definitions, ${f##*/}: built '$(builds)'"
    said "NOT THE CURRENT TREE: the message definitions are" || fail 'other message definitions are not reported'
done
echo new > "${definition%/*}/Two.sky"
vm_test
ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "a new message definition: built '$(builds)'"
ln -s protocol/definitions "$T/link"
export SUGARPLUM_HARNESS_MIG_DEFINITIONS=$T/link
vm_test
ran && [[ -z $(builds) ]] || fail "a link to the same message definitions: built '$(builds)'"
echo 'changed behind the link' > "$definition"
vm_test
ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "changed message definitions behind a link: built '$(builds)'"
mkdir -p "$T/no-table/definitions" "$T/a space/definitions" "$T/spaced-table/definitions"
echo table | tee "$T/a space/one.tsv" > "$T/spaced-table/a table.tsv"
for f in "$T/none" protocol/definitions "$definition" "$T/no-table/definitions" "$T/a space/definitions" "$T/spaced-table/definitions"; do
    SUGARPLUM_HARNESS_MIG_DEFINITIONS=$f vm_test
    stopped && [[ -z $(builds) ]] && said SUGARPLUM_HARNESS_MIG_DEFINITIONS || fail "message definitions in $f"
done
export SUGARPLUM_HARNESS_MIG_DEFINITIONS=/nix/store/0-source/definitions
vm_test
ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "back to the pinned message definitions: built '$(builds)'"
unset SUGARPLUM_HARNESS_MIG_DEFINITIONS
vm_test
ran && [[ -z $(builds) ]] || fail "the pinned message definitions without a shell: built '$(builds)'"
! said 'NOT THE CURRENT TREE' || fail 'the pinned message definitions are reported as other ones'
mkdir -p "$r/rust/target/debug"
echo x > "$r/rust/target/debug/x.rs"
vm_test
ran && [[ -z $(builds) ]] || fail "Cargo's own output: built '$(builds)'"
echo 'channel' > "$r/rust/rust-toolchain.toml"
vm_test
ran && [[ $(builds) == 'mach-o windowserver' ]] || fail "a source that appeared: built '$(builds)'"
echo layers2 > "$T/layers"
vm_test
ran && [[ $(builds) == 'dyld-cache-probe windowserver' ]] || fail "another container image: built '$(builds)'"
echo old > "$r/dist/windowserver/sugarplum-windowserver"
vm_test
ran && [[ $(builds) == windowserver && $(cat "$ws") == *untracked* ]] || fail "another file in dist/: built '$(builds)'"

# Libraries that a build made once: in the folders of both builds, and on the VM. None of them gets into what an image is made from.
strays=(System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight usr/lib/libsugarplum-gone.dylib)
for f in "${strays[@]}"; do
    mkdir -p "$r/dist/overlays/${f%/*}" "$vm/sugarplum-work/stage/payload/overlays/${f%/*}"
    echo old | tee "$r/dist/overlays/$f" > "$vm/sugarplum-work/stage/payload/overlays/$f"
done
echo old > "$r/dist/mach-o/libsugarplum-gone.dylib"
vm_test
ran && [[ $(builds) == overlays && ! -e $r/dist/overlays/${strays[0]} && ! -e $r/dist/overlays/${strays[1]} && \
    ! -e $vm/sugarplum-work/stage/payload/overlays/${strays[0]} && -z $(find "$vm/sugarplum-work/stage" "$opt" -name '*sugarplum-gone*') ]] || fail "a library in dist/ that is not built any more: built '$(builds)', staged '$(staged)'"
rm "$r/dist/mach-o/libsugarplum-gone.dylib"

# Each source rebuilds only what is made from it.
echo changed >> "$r/compat/src/a.c"
vm_test
ran && [[ $(builds) == 'finder overlays' ]] || fail "a changed overlay source: built '$(builds)'"
echo changed >> "$r/compat/shims/a.c"
vm_test
ran && [[ $(builds) == 'apple-appleevents apple-cvms apple-db apple-filecoordination apple-fonts apple-icons apple-lsd apple-lsd-list' ]] || fail "a changed shim source: built '$(builds)'"
echo changed >> "$r/harness/probes/a.c"
vm_test
ran && [[ $(builds) == probes ]] || fail "a changed test program: built '$(builds)'"
# Nothing runs without Apple's files, or with those of the scripts before `sugarplum extract`.
mv "$r/media/20G1443/daemons" "$T/daemons"
vm_test
stopped && [[ ! -s $T/ssh ]] && said 'media/20G1443 lacks daemons.' || fail "no daemons: status $status"
mkdir "$r/media/20G1443/root"
vm_test
stopped && [[ ! -s $T/ssh ]] && said 'just extract-media INSTALLER' && said 'Remove media/20G1443 (' || fail "the old layout: status $status"
rmdir "$r/media/20G1443/root"
mv "$T/daemons" "$r/media/20G1443/daemons"
echo changed >> "$r/media/20G1443/daemons/lsd"
vm_test
ran && [[ -z $(builds) && $(staged) == 'lsd manifest.sha256' ]] || fail "another lsd: built '$(builds)', staged '$(staged)'"

hook() { echo "$1" > "$T/hook-build"; echo "$2" > "$T/hook"; } # NAME COMMANDS: what the build NAME does first
echo three > "$r/rust/crates/ws/src/main.rs"
hook windowserver 'exit 3'
vm_test
stopped && said 'the build of windowserver failed' || fail 'a failed build did not stop the test'
run "$r/harness/vm/vm-stage.sh"
((status != 0)) || fail 'vm-stage passed with a failed build'
hook mach-o 'put() { [[ $1 == *relay* ]] || { mkdir -p "$(dirname "$1")"; echo x > "$1"; }; }; rm -f dist/mach-o/sugarplum-mach-relay'
vm_test
stopped && said 'wrote no dist/mach-o/sugarplum-mach-relay' || fail 'a build without its output did not stop the test'
# The source changes while it is built, with its old content put back by the end: it is built once more.
echo again > "$r/rust/crates/ws/src/main.rs"
hook windowserver 'if [[ ! -e $T/once ]]; then touch "$T/once"; echo x > rust/crates/ws/src/main.rs; echo again > rust/crates/ws/src/main.rs; fi'
vm_test
ran && [[ $(builds) == 'mach-o windowserver windowserver' && $(cat "$ws") == *again* ]] || fail "a source written during its build: built '$(builds)'"
hook windowserver 'date +%s%N >> rust/crates/ws/src/new.rs'
echo four > "$r/rust/crates/ws/src/main.rs"
vm_test
stopped && said 'the sources keep changing' || fail 'sources that never rest did not stop the test'
rm "$T/hook"* "$r/rust/crates/ws/src/new.rs"
vm_test
ran && [[ $(cat "$ws") == *four* && $(cat "$ws") != *again* ]] || fail 'the run after a failure'

# --- the VM's copies ------------------------------------------------------------------------------------------------
echo stale > "$ws"
vm_test
ran && [[ -z $(builds) && $(staged) == sugarplum-windowserver && $(cat "$ws") == *four* ]] || fail "a stale compositor on the VM: staged '$(staged)'"
rm "$vm/sugarplum-work/stage/payload/bin/sugarplum-mach-relay"
echo x > "$vm/sugarplum-work/stage/vm-askpass.sh"
vm_test
ran && [[ $(staged) == sugarplum-mach-relay ]] && sh "$vm/sugarplum-work/stage/vm-askpass.sh" | grep -q word || fail "a missing file on the VM: staged '$(staged)'"
echo old > "$vm/sugarplum-work/stage/payload/overlays/usr/lib/libgone.dylib"
# Scripts that are in runtime/ now, and two files that are not ours to remove.
mkdir -p "$vm/sugarplum-work/stage/sddm"
for f in sugarplum-session.sh sugarplum-vm-prefix.sh sddm/sugarplum.desktop mine.sh sddm/autologin.conf; do echo old > "$vm/sugarplum-work/stage/$f"; done
vm_test
ran && [[ ! -e $vm/sugarplum-work/stage/payload/overlays/usr/lib/libgone.dylib ]] || fail 'an overlay that is not built any more is still on the VM'
for f in sugarplum-session.sh sugarplum-vm-prefix.sh sddm/sugarplum.desktop; do [[ ! -e $vm/sugarplum-work/stage/$f ]] || fail "$f, which has a new place, is still on the VM"; done
for f in mine.sh sddm/autologin.conf; do [[ $(cat "$vm/sugarplum-work/stage/$f") == old ]] || fail "$f was changed or removed"; done
cmp -s "$r/dist/$darling.tar.zst" "$vm/sugarplum-work/stage/payload/darling/darling.tar.zst" || fail 'the payload lacks the Darling archive'
for f in image.manifest image/a.sh prefix-files.py; do [[ -s $vm/sugarplum-work/stage/payload/runtime/$f ]] || fail "the payload lacks runtime/$f"; done
# Apple's files and ours are kept apart, and a file that a build of ours is not known to write stops the run.
for f in stage/payload/shims/RunningBoard media/daemons/{launchservicesd,lsd,filecoordinationd,iconservicesd} stage/apple-lsd/apple-lsd-list; do
    [[ -s $vm/sugarplum-work/$f ]] || fail "$f is not on the VM"
done
[[ $(cd "$vm/sugarplum-work/stage/payload/shims" && LC_ALL=C && echo *) == 'RunningBoard libapple-appleevents-shim.dylib libapple-cvms-shim.dylib libapple-db-shim.dylib libapple-filecoordination-shim.dylib libapple-fonts-shim.dylib libapple-icons-shim.dylib libapple-lsd-shim.dylib' ]] || fail "among our libraries: $(ls "$vm/sugarplum-work/stage/payload/shims")"
grep -q "  $darling.tar.zst\$" "$vm/sugarplum-work/stage/darling-archive.sha256" && [[ ! -e $vm/sugarplum-work/stage/payload/darling-archive.sha256 ]] || fail 'nothing beside the payload names the Darling archive'
echo new > "$r/dist/apple-lsd/icons/com.apple.new.plist"
vm_test
stopped && said 'dist/apple-lsd has com.apple.new.plist, which' || fail 'a file that is not known as ours was staged'
rm "$r/dist/apple-lsd/icons/com.apple.new.plist"
mv "$r/runtime/session/sddm/sugarplum.desktop" "$T/"
vm_test
stopped && said 'sugarplum.desktop is missing' || fail 'a missing file did not stop the test'
run "$r/harness/vm/vm-stage.sh"
((status != 0)) || fail 'vm-stage passed without a file'
mv "$T/sugarplum.desktop" "$r/runtime/session/sddm/"
mv "$r/compat/.git" "$T/compat.git"
vm_test
stopped && said 'compat is not checked out; run git submodule update --init' || fail 'a submodule without its files did not stop the test'
mv "$T/compat.git" "$r/compat/.git"
touch "$T/vm-down"
vm_test
stopped && said 'Could not lock the VM over ssh' || fail 'an unreachable VM'
rm "$T/vm-down"

# --- the proof of the run -------------------------------------------------------------------------------------------
refused() { ((status != 0)) && said 'BINARIES STALE' && ! said 'RAN'; }
echo old-compositor > "$T/old"
echo "$T/old" > "$T/running"
vm_test
refused && said "BINARY STALE $(shasum -a 256 < "$T/old" | cut -d' ' -f1)" || fail 'a stale running compositor passed'
# The same file, but not the installed one.
echo "$ws" > "$T/running"
vm_test
refused && said "BINARY STALE $(shasum -a 256 < "$ws" | cut -d' ' -f1) $ws" || fail 'a compositor from another place passed'
# Nor that of another version, which was /opt/sugarplum/payload until now.
mkdir -p "$T/versions/other/bin"
cp "$ws" "$T/versions/other/bin/sugarplum-windowserver"
echo "$T/versions/other/bin/sugarplum-windowserver" > "$T/running"
vm_test
refused && said "BINARY STALE $(shasum -a 256 < "$ws" | cut -d' ' -f1) $T/versions/other/bin/" || fail 'the same compositor of another version passed'
rm "$T/running"
stale() { # WHAT COMMANDS WORDS: refuses a run in which COMMANDS happened before the check
    echo "$2" > "$T/hook-runner"
    vm_test
    refused && said "$3" || fail "$1 passed"
    rm -rf "${vm:?}/prefix"
}
stale 'a file in the prefix that hides one of the image' 'echo old > "$prefix/usr/lib/dyld"' "BINARY STALE $vm/prefix/usr/lib/dyld hides the image's"
stale 'a file in the place of a folder of the image' 'rm -r "$prefix/usr"; echo old > "$prefix/usr"' "BINARY STALE $vm/prefix/usr hides the image's"
stale 'a prefix of another image' 'echo "image other" > "$prefix/.sugarplum-image-prefix"' 'was not got ready for this image'
stale 'a prefix that is none' 'rm "$prefix/.sugarplum-image-prefix"' 'is no prefix of the image'
stale 'a staged file that changed' 'echo old > "$stage/payload/shims/RunningBoard"' 'sugarplum-work/stage/payload/shims/RunningBoard: FAILED'
stale 'a staged daemon that is not the installed one' 'echo old >> "$opt/apple/20G1443/daemons/lsd"' './lsd'
stale 'an installed file that is not staged' 'echo x > "$opt/payload/overlays/usr/lib/libold.dylib"' './overlays/usr/lib/libold.dylib'
stale 'a missing installed file' 'rm "$opt/payload/bin/sugarplum-mach-relay"' './bin/sugarplum-mach-relay'
stale 'another installed relay' 'echo other > "$opt/payload/bin/sugarplum-mach-relay"' './bin/sugarplum-mach-relay'
stale 'a changed file of the image' 'echo old > "$opt/current/libexec/darling/usr/lib/dyld"' '/libexec/darling/usr/lib/dyld'
stale 'a missing file of the image' 'rm "$opt/current/libexec/darling/usr/lib/dyld"' 'BINARY STALE No such file or directory'
for each in bin/darling bin/darlingserver libexec/darling/usr/{libexec/darling/mldr,sbin/iokitd,libexec/lsd}; do
    stale "a changed $each in the image" "echo old > \"\$opt/current/$each\"" "/$each"
done
stale 'an image without iokitd' 'sed -i.bak "s#/usr/sbin/iokitd#/usr/sbin/other#" "$opt/current/image.json"' '/libexec/darling/usr/sbin/iokitd is not in the image'
stale 'an image of another payload' 'echo other > "$opt/payload/image-id"' "and the payload's is other"
stale 'an image made from another library' 'sed -i.bak "s/\"payload:darling\/dyld-cache-probe\": \"[0-9a-f]*/\"payload:darling\/dyld-cache-probe\": \"0/" "$opt/current/image.json"' \
    'payload:darling/dyld-cache-probe, which the image was made from'
stale 'no image' 'rm "$opt/current"' 'is no image of the payload'
stale 'a missing daemon of Apple' 'rm "$opt/apple/20G1443/daemons/lsd"' '< '
# All installed versions share Apple's folder, and another tree can need more in there.
echo 'echo x > "$opt/apple/20G1443/daemons/appleeventsd"' > "$T/hook-runner"
vm_test
ran && said 'staged files. Of another tree are:' && said '  ./appleeventsd' || fail "a file of Apple's that only another tree needs is taken for a stale one"
rm -f "$opt/apple/20G1443/daemons/appleeventsd"
# What the user and the running system have in the prefix, and what the image lacks, hides nothing.
echo 'mkdir -p "$prefix"/{Library/Caches,usr/local/libexec}; echo x | tee "$prefix/private/var/a" "$prefix/Library/Caches/b" > "$prefix/usr/local/libexec/a-probe"' > "$T/hook-runner"
vm_test
ran && said "BINARY OK $vm/prefix hides nothing of the image" || fail 'the files of a prefix are taken for hiding ones'
rm -r "$vm/prefix"
echo 'echo "# another run" >> "$stage/manifest.sha256"' > "$T/hook-runner"
vm_test
refused && said 'the manifest is not the one just vm-test staged' || fail 'another manifest passed'
rm "$T/hook-runner"
vm_test
ran || fail 'the run after stale files'
# Started by hand, without vm-test: it says that nobody compared the files with the working tree.
run env HOME="$vm" PATH="$T/vmbin:$PATH" bash "$vm/sugarplum-work/stage/sugarplum-vm-native-events.sh"
((status == 0)) && said 'BINARIES UNKNOWN' && ! said 'BINARIES CURRENT' || fail 'a runner started by hand'

# --- just deploy ----------------------------------------------------------------------------------------------------
deploy() { run "$r/harness/vm/vm-deploy.sh" "$@"; }
payload_on_vm=$vm/sugarplum-work/stage/payload
in_package=("$T"/package/usr/{bin/sugarplum,lib/systemd/system/sugarplum-setup.service,lib/sysusers.d/sugarplum-setup.conf})
echo '# deployed' >> "$r/runtime/a.sh"
# The package. The real script is tested with test-package.sh.
cat > "$r/scripts/build-package.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$T/repo"
echo package >> "$T/builds"
die() { echo "$*" >&2; exit 1; }
. scripts/lib/package.sh
if [[ -e $T/hook-package ]]; then . "$T/hook-package"; fi
mkdir -p dist/packages
echo "a package of $(package_version)" > "$(package_file "$(package_version)")"
SH
chmod 755 "$r/scripts/build-package.sh"
commit() { git -C "$r" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m "$1"; }
commit one
# Nothing is copied before it is clear that this can go on.
refuses() { # WHAT WORDS...
    local words
    ((status != 0)) && [[ -z $(staged) && -z $(installs) ]] || fail "$1: status $status, staged '$(staged)'"
    for words in "${@:2}"; do said "$words" || fail "$1: it does not say '$words'"; done
}
# The VM has no package, or another one: it is installed first.
with_package() { # WHAT WORDS...
    local words
    [[ $status == 0 && $(installs) == "package $vm/sugarplum-work/package/sugarplum-desktop_"*_amd64.deb$'\n'"--name feature/a-b update $payload_on_vm" ]] ||
        fail "$1: status $status, installed with '$(installs)'"
    for words in "${@:2}"; do said "$words" || fail "$1: it does not say '$words'"; done
}
touch "$T/session"
deploy
refuses 'a deploy without the package during a session' 'Log out first'
rm "$T/session"
touch "$T/install-fails"
deploy
((status != 0)) && said 'could not install the package' && [[ -z $(staged) ]] || fail "a deploy whose package can not be installed: status $status"
rm "$T/install-fails"
# What apt does with the package.
echo 'mkdir -p "$T"/package/usr/{bin,lib/{systemd/system,sysusers.d}}
cp "$r/dist/sugarplum/sugarplum" "$T/package/usr/bin/sugarplum"
cp "$r/rust/crates/installer/setup/systemd/sugarplum-setup.service" "$T/package/usr/lib/systemd/system/sugarplum-setup.service"
cp "$r/rust/crates/installer/setup/systemd/sugarplum-setup.sysusers.conf" "$T/package/usr/lib/sysusers.d/sugarplum-setup.conf"' > "$T/hook-apt"
deploy
with_package 'a deploy to a VM without the package' "  /usr/bin/sugarplum is missing" "  /usr/lib/systemd/system/sugarplum-setup.service is missing"
echo '# deployed again' >> "$r/runtime/a.sh"
echo old > "${in_package[2]}"
deploy
with_package 'a deploy to a VM with another package' "  /usr/lib/sysusers.d/sugarplum-setup.conf is another one"
! said '/usr/bin/sugarplum is' || fail 'it names a file that is the same'
echo '# and again' >> "$r/runtime/a.sh"
touch "$T/session"
deploy
refuses 'a deploy during a session' 'Log out first'
rm "$T/session"
deploy
((status == 0)) && [[ -z $(builds) && $(staged) == 'a.sh manifest.sha256' && $(installs) == "--name feature/a-b update $payload_on_vm" ]] || fail "a deploy: status $status, built '$(builds)', staged '$(staged)', installed with '$(installs)'"
said "$(shasum -a 256 < "$ws" | cut -d' ' -f1)  bin/sugarplum-windowserver" && [[ $(tail -1 "$T/out") == 'command doctor' ]] || fail 'a deploy does not say what is installed'
# A test needs the same manifest, although it does not need the command.
vm_test
ran && [[ -z $(builds) && -z $(staged) ]] || fail "a test after a deploy: built '$(builds)', staged '$(staged)'"
touch "$T/doctor-fails"
deploy
((status != 0)) && said 'command doctor' || fail 'a deploy passes with a problem that the doctor found'
rm "$T/doctor-fails"
# Another command is built, and is not on the VM.
echo six > "$r/rust/crates/ws/src/main.rs"
deploy
with_package 'a deploy with another command' "  /usr/bin/sugarplum is another one"
[[ $(builds) == 'mach-o package sugarplum windowserver' ]] || fail "a deploy with another command built '$(builds)'"
rm "$T/hook-apt"
git -C "$r" checkout -q --detach
deploy
[[ $(installs) == "--name commit-$(git -C "$r" rev-parse --short HEAD) update $payload_on_vm" ]] || fail "the name of a commit: $(installs)"
git -C "$r" symbolic-ref HEAD refs/heads/feature/a-b
before=$(find "$vm/sugarplum-work" -type f -exec shasum -a 256 {} + | sort)
unstaged() { [[ $(find "$vm/sugarplum-work" -type f -exec shasum -a 256 {} + | sort) == "$before" && ! -e $vm/sugarplum-work/package ]]; }
deploy --package
((status == 0)) && [[ $(builds) == package && $(installs) == "package $vm/sugarplum-work/package/sugarplum-desktop_0.1.0~git"*.*.*+dirty_amd64.deb ]] && unstaged || fail "a deploy of the package: status $status, built '$(builds)', installed with '$(installs)'"
said "from $vm/sugarplum-work/package: a package of 0.1.0~git" && [[ $(tail -1 "$T/out") == 'command doctor' ]] || fail 'another package was installed, or with another script'
touch "$T/install-fails"
deploy --package
((status != 0)) && said 'somebody has a session' && unstaged || fail "a package that can not be installed: status $status"
rm "$T/install-fails"
touch "$T/session"
deploy --package
refuses 'a deploy of the package during a session' 'Log out first'
rm "$T/session"
# Not one of another commit, which can be there from before.
echo 'git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m two' > "$T/hook-package"
deploy --package
refuses 'a commit during the build of the package' 'the commit changed'
echo 'exit 3' > "$T/hook-package"
deploy --package
refuses 'a package that can not be built'
rm "$T/hook-package"
for arguments in --other '--package --package'; do
    # shellcheck disable=SC2086 # several
    deploy $arguments
    ((status == 2)) && [[ ! -s $T/ssh && -z $(builds) ]] || fail "deploy $arguments: status $status"
done

# --- another compositor on purpose ----------------------------------------------------------------------------------
echo five > "$r/rust/crates/ws/src/main.rs"
export SUGARPLUM_HARNESS_WINDOWSERVER_BIN=$T/old
vm_test
ran && [[ $(builds) == mach-o && $(cat "$ws") == old-compositor ]] || fail "the override: built '$(builds)'"
[[ $(grep -c '^\*\*\* NOT THE CURRENT TREE: the compositor is ' "$T/out") == 2 ]] || fail 'vm-test does not say it before and after the run'
said 'BINARIES NOT THE CURRENT TREE' && ! said 'BINARIES CURRENT' || fail 'the runner does not say that the compositor is another one'
grep -q "^NOT THE CURRENT TREE: the compositor is $T/old" "$vm/logs/binaries.txt" || fail 'the log directory does not name the other compositor'
run "$r/harness/vm/vm-deploy.sh"
((status != 0)) && [[ ! -s $T/ssh ]] || fail 'the override was deployed'
SUGARPLUM_HARNESS_WINDOWSERVER_BIN=$T/none vm_test
stopped && said "there is no file $T/none" || fail 'an override without a file'
unset SUGARPLUM_HARNESS_WINDOWSERVER_BIN
vm_test
ran && [[ $(cat "$ws") == *five* ]] && ! said 'NOT THE CURRENT TREE' || fail 'the run after the override'

# --- the pins of darling and darling-dyld ---------------------------------------------------------------------------
pin darling-dyld "$dyld2"
vm_test
ran && [[ $(builds) == dyld-cache-probe ]] && grep -qx "# submodule darling-dyld $dyld2" "$vm/logs/manifest.sha256" || fail "another probe commit: built '$(builds)'"
echo changed >> "$r/scripts/container/build-dyld-probe-inner.sh"
vm_test
ran && [[ $(builds) == dyld-cache-probe ]] || fail "another probe script: built '$(builds)'"
sed -i.bak "s/^commit: .*/commit: $pin2/" "$r/dist/$darling.manifest.txt"
vm_test
ran && said "*** NOT THE CURRENT TREE: Darling was built from $pin2" && said 'BINARIES NOT THE CURRENT TREE' || fail 'an archive of another commit is not reported'
mv "$r/dist/$darling.manifest.txt.bak" "$r/dist/$darling.manifest.txt"
pin darling "$pin2"
vm_test
stopped && [[ -z $(builds) ]] && said 'Darling has not been built from the pinned fork yet' && said 'run just build-darling' ||
    fail 'a pinned Darling without its archive did not stop the test'
git -C "$r" rm -q --cached darling
vm_test
stopped && said 'this repository pins no commit of darling' || fail 'a missing pin did not stop the test'
pin darling "$pin1"
vm_test
ran && ! said 'NOT THE CURRENT TREE' || fail 'the run after the pin came back'

# The tracer is built and staged for the runs that use it.
SUGARPLUM_HARNESS_SKYLIGHT_TRACE=1 vm_test
ran && [[ $(builds) == trace && $(staged) == 'libsugarplum-trace.dylib manifest.sha256' ]] || fail "the tracer: built '$(builds)', staged '$(staged)'"

# --- the login session ----------------------------------------------------------------------------------------------
# Another user's run has a copy of stage/, nothing else of the harness, and reads the user's prefix and processes as that user.
login_work=$T/copy
mkdir -p "$login_work" "$T/login-logs"
cp -R "$vm/sugarplum-work/stage" "$login_work/"
run env PATH="$T/vmbin:$PATH" HOME="$T/nobody" SUGARPLUM_HARNESS_MANIFEST="$(shasum -a 256 < "$login_work/stage/manifest.sha256" | cut -d' ' -f1)" "$BASH" -c '
    set -Eeuo pipefail
    work=$1 stage=$1/stage logs=$2 aqua_binaries_proc=$3 aqua_binaries_root=$4 prefix_own=(".*")
    source "$stage/sugarplum-vm-binaries.sh"
    as_user() { echo "$1" >> "$logs/as-user"; "$@"; }
    aqua_binaries_as=(as_user)
    aqua_check_binaries 7 "$5"' _ "$login_work" "$T/login-logs" "$vm/proc" "$opt" "$vm/prefix"
((status == 0)) && said 'BINARIES CURRENT' && said "$opt/versions/0123456789ab/bin/sugarplum-windowserver (running, pid 7)" || fail "the installed session: status $status"
[[ $(sort -u "$T/login-logs/as-user" | xargs) == 'cat python3 readlink' ]] || fail "as the session's user ran: $(cat "$T/login-logs/as-user")"

# --- the real runners -----------------------------------------------------------------------------------------------
for f in "$here"/sugarplum-vm-*.sh; do
    # These name the compositor without starting it. The last three ask a running one for a screenshot or its window list.
    case ${f##*/} in
        sugarplum-vm-binaries.sh | sugarplum-vm-runtime.sh | sugarplum-vm-gc.sh) continue ;;
        sugarplum-vm-backend.sh | sugarplum-vm-apple-skylight.sh | sugarplum-vm-dock-launch.sh) continue ;;
    esac
    if grep -qE 'bin/sugarplum-windowserver|SUGARPLUM_HARNESS_WINDOWSERVER_BIN' "$f"; then
        grep -q '^ *\(logs=[^ ]* \)\{0,1\}aqua_check_binaries ' "$f" || fail "${f##*/} starts the compositor without aqua_check_binaries"
    fi
done
# A script that a runner or a runtime script sources or runs exists here under that name, so vm_file_table, which
# stages every harness/tests/sugarplum-vm-* and runtime/*, has it.
if grep -n '\$stage/runtime/' "$here"/sugarplum-vm-*.sh; then fail 'a runner looks for runtime/ outside the payload'; fi
for f in $(grep -ohE '(\$(stage|payload)/(sugarplum-vm-|runtime/)[a-z0-9-]+|\$\{BASH_SOURCE\[0\]%/\*\}/[a-z-]+)\.(sh|py|gdb)' "$here"/sugarplum-vm-*.sh "$repo"/runtime/*.sh |
    sed -E 's/^\$\{BASH_SOURCE\[0\]%\/\*\}/runtime/; s/.*(sugarplum-vm-|runtime\/)/\1/' | sort -u); do
    if [[ $f == runtime/* ]]; then file=$repo/$f; else file=$here/$f; fi
    [[ -s $file ]] || fail "a runner or a runtime script uses $f, which is not in harness/tests or runtime"
done
echo 'vm-current: ok'
