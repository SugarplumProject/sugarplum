#!/usr/bin/env bash
# Offline test (no VM, no Docker) of harness/vm/vm-current.sh, through `vm-test.sh`, `vm-stage.sh` and `vm-deploy.sh` in a small
# fake repository: its build scripts write their sources into their outputs, vm-ssh.sh runs its command in a local directory that
# stands for the VM's home, and the runner is a stub that calls the real aqua_check_binaries. It checks that a test never runs
# on a binary that is not the current tree's: a changed, untracked or half-written source, another container image, a stale copy
# in dist/, on the VM, in a prefix or in the running compositor, a missing file and a failed build. And that nothing is
# built or copied when everything is current, and that another compositor tested on purpose is reported.
# shellcheck disable=SC2015,SC2016 # `a && b || fail` is meant so; the stubs and hooks expand their own variables
set -Eeuo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
T=$(mktemp -d)
export T
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; echo "--- last output:" >&2; tail -25 "$T/out" >&2; exit 1; }
unset "${!SUGARPLUM_@}"

# --- the fake repository --------------------------------------------------------------------------------------------
r=$T/repo
mkdir -p "$r"/{harness/{vm,tools,tests,probes,macos-probe},runtime/session/sddm,compat/{src,shims},rust/{crates/ws/src,scripts},scripts,config/cache-allowlists,docs}
cp "$repo"/harness/vm/*.sh "$r/harness/vm/"
cp "$repo/harness/tools/tree-sig.py" "$r/harness/tools/"
cp "$repo"/scripts/{in-submodule,submodule-pin}.sh "$r/scripts/"
cp "$here/sugarplum-vm-binaries.sh" "$r/harness/tests/"
printf '%s\n' SUGARPLUM_HARNESS_DEBIAN_VM_USER=tester "SUGARPLUM_HARNESS_DEBIAN_VM_PASSWORD=\"a pass'word\"" SUGARPLUM_HARNESS_DEBIAN_VM_PORT=1 > "$r/.env"
echo 'one' > "$r/rust/crates/ws/src/main.rs"
for f in rust/{Cargo.toml,Cargo.lock,flake.nix,flake.lock} compat/build-lib.sh compat/src/a.c compat/shims/a.c harness/probes/a.c \
    harness/tests/sugarplum-vm-a.gdb harness/tests/sugarplum-vm-a.py runtime/{a.sh,paths.sh,a.py} runtime/session/sugarplum-session.sh \
    runtime/session/sddm/sugarplum.desktop runtime/session/sddm/sugarplum-sddm.conf harness/macos-probe/a.c \
    config/cache-allowlists/{dock-images,finder-images,systemuiserver-images,controlcenter-images,calculator-boundary-selection}.txt docs/a.md; do echo "$f" > "$r/$f"; done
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
builder compat/build-overlays.sh overlays dist/overlays/System/Library/CoreServices/SystemVersion.plist \
    dist/overlays/usr/lib/lib{aqua-app-metadata-test,sugarplum-preference-access,sugarplum-mounted-volumes,sugarplum-software-opencl,sugarplum-system-gaps}.dylib
builder rust/scripts/build-mach-o.sh mach-o dist/mach-o/{libsugarplum-layer-readback.dylib,sugarplum-mach-relay}
builder harness/probes/build.sh probes dist/probes/{memory-entry-probe,skylight-client-probe,freadlink-probe,finder-services-probe}
# The overlay build first removes what an earlier one left, by the real script's own line.
clean=$(grep '^rm -rf "${overlay_dir:?}"/' "$repo/compat/build-overlays.sh")
sed -i.bak "2a\\
overlay_dir=dist/overlays; $clean" "$r/compat/build-overlays.sh"
builder compat/shims/build-finder-compat.sh finder dist/overlays/finder/{libsystem_eligibility,libfinder-page-trace}.dylib
builder compat/shims/build-apple-lsd.sh apple-lsd dist/apple-lsd/lsd/{launchservicesd,RunningBoard}
printf '#!/bin/sh\necho media/root\n' > "$r/harness/tools/launchservicesd-root.sh"
chmod 755 "$r/harness/tools/launchservicesd-root.sh"
builder compat/shims/build-apple-lsd-list.sh apple-lsd-list dist/apple-lsd/list/apple-lsd-list
builder compat/shims/build-apple-db.sh apple-db dist/apple-lsd/db/lsd
builder compat/shims/build-apple-filecoordination.sh apple-filecoordination dist/apple-lsd/filecoordination/filecoordinationd
builder compat/shims/build-apple-icons.sh apple-icons dist/apple-lsd/icons/iconservicesd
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
darling="darling-${pin1:0:12}-x86_64-debian13"
for f in usr/local/bin/darling usr/local/bin/darlingserver usr/local/libexec/darling/usr/libexec/darling/mldr \
    usr/local/libexec/darling/usr/lib/dyld usr/local/libexec/darling/usr/sbin/iokitd; do
    mkdir -p "$T/vmroot/${f%/*}"
    echo "$f" > "$T/vmroot/$f"
done
mkdir "$r/dist"
# rust and compat are Git repositories of their own; here they need not be registered as submodules.
for d in "$r/rust" "$r/compat"; do
    git init -q "$d"
    git -C "$d" add .
    git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm one
done
tar --zstd -C "$T/vmroot" -cf "$r/dist/$darling.tar.zst" usr
printf 'commit: %s\nupstream: %s\n' "$pin1" "$pin2" > "$r/dist/$darling.manifest.txt"
echo "archive-hash  $darling.tar.zst" > "$r/dist/$darling.tar.zst.sha256"

# --- the fake VM ----------------------------------------------------------------------------------------------------
vm=$T/vm
mkdir -p "$vm" "$T/bin" "$T/vmbin"
cat > "$r/harness/vm/vm-ssh.sh" <<'SH'
#!/usr/bin/env bash
if [[ -e $T/vm-down ]]; then exit 255; fi
echo "${1:0:60}" | head -1 >> "$T/ssh"
cd "$T/vm" && HOME=$T/vm PATH=$T/vmbin:$PATH exec bash -c "$*"
SH
# `flock FILE COMMAND` and `flock -n FD`: nobody else is on this VM (test-vm-lock.sh tests the lock), and it has no processes.
printf '#!/bin/sh\nif [ "$1" = -n ]; then exit 0; fi\nshift\nexec "$@"\n' > "$T/vmbin/flock"
printf '#!/bin/sh\n' > "$T/vmbin/ps"
# macOS has no /proc, where a run reads its start time.
printf '#!/bin/sh\ncase $1 in /proc/*) ;; *) exec /bin/cat "$@" ;; esac\n' > "$T/vmbin/cat"
# The paths of the Darling files in the manifest are those of the VM: look for them in $T/vmroot.
cat > "$T/vmbin/sha256sum" <<SH
#!/usr/bin/env bash
set -o pipefail
if [[ \${*: -2:1} == -c ]]; then
    sed "s|  /usr/|  $T/vmroot/usr/|" "\${@: -1}" | $(command -v sha256sum) "\${@:1:\$#-1}" - | sed "s|^$T/vmroot||"
else
    exec $(command -v sha256sum) "\$@"
fi
SH
# Docker's answer is the images' layers; vm-test.sh samples no thermal state off macOS.
printf '#!/bin/sh\ncat "$T/layers"\n' > "$T/bin/docker"
printf '#!/bin/sh\necho Linux\n' > "$T/bin/uname"
# in-submodule.sh runs `nix develop . -c COMMAND...`.
printf '#!/bin/sh\nshift 3\nexec "$@"\n' > "$T/bin/nix"
echo layers1 > "$T/layers"
chmod 755 "$T"/bin/* "$T"/vmbin/* "$r"/harness/vm/*.sh
export PATH=$T/bin:$PATH
# The runner: installs two staged files in a prefix and "starts" the compositor, or the file that $T/running names.
cat > "$r/harness/tests/sugarplum-vm-apple-lsd.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
work=$HOME/sugarplum-work stage=$HOME/sugarplum-work/stage logs=$HOME/logs prefix=$HOME/prefix
aqua_binaries_proc=$HOME/proc
mkdir -p "$logs" "$prefix/usr/lib" "$HOME/proc/7"
source "$stage/sugarplum-vm-binaries.sh"
if [[ ! -e $T/empty-prefix ]]; then
    cp "$stage/payload/overlays/usr/lib/libsugarplum-layer-readback.dylib" "$prefix/usr/lib/"
    cp "$stage/payload/darling/dyld-cache-probe" "$prefix/usr/lib/dyld"
fi
cp "$(cat "$T/running" 2>/dev/null || echo "${SUGARPLUM_HARNESS_WINDOWSERVER_BIN:-$work/bin/sugarplum-windowserver}")" "$HOME/proc/7/exe"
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
ran() { ((status == 0)) && said 'RAN native-events'; }
# The run stopped before the test: the runner's command never reached the VM.
stopped() { ((status != 0)) && ! grep -q '^export SUGARPLUM_HARNESS_VM_LOCK_TOKEN=' "$T/ssh"; }
ws=$vm/sugarplum-work/bin/sugarplum-windowserver
all='apple-db apple-filecoordination apple-icons apple-lsd apple-lsd-list dyld-cache-probe finder mach-o overlays probes windowserver'

# --- current --------------------------------------------------------------------------------------------------------
vm_test
ran || fail 'the first run'
[[ $(builds) == "$all" ]] || fail "the first run built: $(builds)"
[[ $(cat "$ws") == *one* && -x $ws ]] || fail 'the compositor did not reach bin/'
said "BINARIES CURRENT manifest $(shasum -a 256 < "$vm/sugarplum-work/stage/manifest.sha256" | cut -d' ' -f1)" || fail 'no proof line'
said "BINARY OK $(shasum -a 256 < "$ws" | cut -d' ' -f1) $ws (running, pid 7)" || fail 'the compositor hash is not printed'
[[ $(grep -c '^BINARY OK' "$vm/logs/binaries.txt") == 3 ]] || fail 'the log directory lacks the compositor and the prefix files'
cmp -s "$vm/logs/manifest.sha256" "$vm/sugarplum-work/stage/manifest.sha256" || fail 'the log directory lacks the manifest'
for d in rust compat; do
    grep -qx "# submodule $d $(git -C "$r/$d" rev-parse HEAD)" "$vm/logs/manifest.sha256" || fail "the manifest does not name the commit of $d"
done
grep -qx "# submodule darling $pin1" "$vm/logs/manifest.sha256" && grep -qx "# submodule darling-dyld $dyld1" "$vm/logs/manifest.sha256" ||
    fail 'the manifest does not name the pins of darling and darling-dyld'
if grep -rq "pass'word\|vm-askpass" "$vm/logs"; then fail 'the logs mention the askpass script'; fi
[[ $(sh "$vm/sugarplum-work/stage/vm-askpass.sh") == "a pass'word" ]] || fail 'the askpass script'
[[ -z $(find "$vm" -name '.incoming*') && ! -e $r/target/vm-stage/manifest.sha256.files ]] || fail 'temporary files are left'

# A prefix with none of our files says nothing about what the run used.
mv "$vm/prefix" "$T/prefix"
touch "$T/empty-prefix"
vm_test
((status != 0)) && said "BINARY STALE none of ours was found in $vm/prefix" && said 'BINARIES STALE' || fail "a prefix without our files passes: status $status"
rm "$T/empty-prefix"
rm -r "$vm/prefix"
mv "$T/prefix" "$vm/prefix"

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

# Two libraries that the overlay build made once. The second is another build's now, so the old copy must not replace it.
strays=(System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight usr/lib/libsugarplum-layer-readback.dylib)
for f in "${strays[@]}"; do mkdir -p "$r/dist/overlays/${f%/*}"; echo old > "$r/dist/overlays/$f"; done
vm_test
ran && [[ $(builds) == overlays && ! -e $r/dist/overlays/${strays[0]} && ! -e $r/dist/overlays/${strays[1]} && \
    ! -e $vm/sugarplum-work/stage/payload/overlays/${strays[0]} ]] || fail "a library in dist/ that is not built any more: built '$(builds)', staged '$(staged)'"
cmp -s "$r/dist/mach-o/libsugarplum-layer-readback.dylib" "$vm/sugarplum-work/stage/payload/overlays/usr/lib/libsugarplum-layer-readback.dylib" \
    || fail 'the readback library on the VM is not the one in dist/mach-o'

# Each source rebuilds only what is made from it.
echo changed >> "$r/compat/src/a.c"
vm_test
ran && [[ $(builds) == 'finder overlays' ]] || fail "a changed overlay source: built '$(builds)'"
echo changed >> "$r/compat/shims/a.c"
vm_test
ran && [[ $(builds) == 'apple-db apple-filecoordination apple-icons apple-lsd apple-lsd-list' ]] || fail "a changed shim source: built '$(builds)'"
echo changed >> "$r/harness/probes/a.c"
vm_test
ran && [[ $(builds) == probes ]] || fail "a changed test program: built '$(builds)'"
# Without a directory of Apple's files there is no build, instead of one with an empty argument.
cp -p "$r/harness/tools/launchservicesd-root.sh" "$T/root.sh"
printf '#!/bin/sh\nexit 1\n' > "$r/harness/tools/launchservicesd-root.sh"
vm_test
stopped && [[ -z $(builds) ]] && said 'the build of apple-lsd failed' || fail "no launchservicesd: built '$(builds)'"
mv "$T/root.sh" "$r/harness/tools/launchservicesd-root.sh"
vm_test
ran && [[ $(builds) == apple-lsd ]] || fail "launchservicesd is back: built '$(builds)'"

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
# Apple's files and ours are kept apart, by a list that names each: one that is not in it stops the run.
for f in stage/payload/shims/RunningBoard media/daemons/{launchservicesd,lsd,filecoordinationd,iconservicesd} stage/apple-lsd/apple-lsd-list; do
    [[ -s $vm/sugarplum-work/$f ]] || fail "$f is not on the VM"
done
[[ $(ls "$vm/sugarplum-work/stage/payload/shims") == RunningBoard ]] || fail "among our libraries: $(ls "$vm/sugarplum-work/stage/payload/shims")"
grep -q '^archive-hash ' "$vm/sugarplum-work/stage/payload/darling-archive.sha256" || fail 'the payload does not name the Darling archive'
echo new > "$r/dist/apple-lsd/icons/com.apple.new.plist"
vm_test
stopped && said 'dist/apple-lsd has com.apple.new.plist, which' || fail 'a file that is neither known as Apple'"'"'s nor as ours was staged'
rm "$r/dist/apple-lsd/icons/com.apple.new.plist"
mv "$r/runtime/session/sddm/sugarplum.desktop" "$T/"
vm_test
stopped && said 'sugarplum.desktop is missing' || fail 'a missing file did not stop the test'
run "$r/harness/vm/vm-stage.sh"
((status != 0)) || fail 'vm-stage passed without a file'
mv "$T/sugarplum.desktop" "$r/runtime/session/sddm/"
echo other > "$T/vmroot/usr/local/bin/darlingserver"
vm_test
stopped && said 'just vm-bootstrap installs it): /usr/local/bin/darlingserver' || fail "another Darling on the VM did not stop the test"
echo usr/local/bin/darlingserver > "$T/vmroot/usr/local/bin/darlingserver"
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
rm "$T/running"
echo 'mkdir -p "$prefix/a/b"; echo old > "$prefix/a/b/RunningBoard"' > "$T/hook-runner"
vm_test
refused && said "$vm/prefix/a/b/RunningBoard" || fail 'a stale file in the prefix passed'
rm -r "$vm/prefix"
echo 'echo old > "$stage/payload/shims/RunningBoard"' > "$T/hook-runner"
vm_test
refused && said 'sugarplum-work/stage/payload/shims/RunningBoard: FAILED' || fail 'a staged file changed before the run passed'
echo 'echo "# another run" >> "$stage/manifest.sha256"' > "$T/hook-runner"
vm_test
refused && said 'the manifest is not the one just vm-test staged' || fail 'another manifest passed'
rm "$T/hook-runner"
vm_test
ran || fail 'the run after stale files'
# Started by hand, without vm-test: it says that nobody compared the files with the working tree.
run env HOME="$vm" PATH="$T/vmbin:$PATH" bash "$vm/sugarplum-work/stage/sugarplum-vm-apple-lsd.sh"
((status == 0)) && said 'BINARIES UNKNOWN' && ! said 'BINARIES CURRENT' || fail 'a runner started by hand'

# --- another compositor on purpose ----------------------------------------------------------------------------------
before=$(cat "$ws")
echo five > "$r/rust/crates/ws/src/main.rs"
export SUGARPLUM_HARNESS_WINDOWSERVER_BIN=$T/old
vm_test
ran && [[ $(builds) == mach-o && $(cat "$ws") == "$before" ]] || fail "the override: built '$(builds)'"
[[ $(grep -c '^\*\*\* NOT THE CURRENT TREE: the compositor is ' "$T/out") == 2 ]] || fail 'vm-test does not say it before and after the run'
said 'BINARIES NOT THE CURRENT TREE' && ! said 'BINARIES CURRENT' || fail 'the runner does not say that the compositor is another one'
grep -q "^NOT THE CURRENT TREE: the compositor is $T/old" "$vm/logs/binaries.txt" || fail 'the log directory does not name the other compositor'
vm_test sddm-session
stopped && said 'SDDM starts the compositor' || fail 'the override with a mode it cannot reach'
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
# It runs what is installed, which has to be what is staged. The harness's own files are not needed, but for stage/.
login_work=$T/copy opt=$T/opt/sugarplum
mkdir -p "$login_work" "$opt/apple/20G1443" "$T/login-logs" "$T/login-proc/8"
cp -R "$vm/sugarplum-work/stage" "$login_work/"
cp -R "$vm/sugarplum-work/stage/payload" "$opt/"
cp -R "$vm/sugarplum-work/media/daemons" "$opt/apple/20G1443/"
ln -s "$opt/payload/bin/sugarplum-windowserver" "$T/login-proc/8/exe"
login_check() { # the runner's check of an installed session
    status=0
    env PATH="$T/vmbin:$PATH" HOME="$T/nobody" SUGARPLUM_HARNESS_MANIFEST="$(shasum -a 256 < "$login_work/stage/manifest.sha256" | cut -d' ' -f1)" "$BASH" -c '
        set -Eeuo pipefail
        work=$1 stage=$1/stage logs=$2 aqua_binaries_proc=$3
        source "$stage/sugarplum-vm-binaries.sh"
        aqua_check_binaries 8 "" "$4"' _ "$login_work" "$T/login-logs" "$T/login-proc" "$opt" > "$T/out" 2>&1 || status=$?
}
login_stale() { # WHAT WORDS
    login_check
    ((status != 0)) && said "$2" && said 'BINARIES STALE' || fail "$1 passes: status $status"
}
login_check
((status == 0)) && said 'BINARIES CURRENT' && said "$opt/payload/bin/sugarplum-windowserver (running, pid 8)" || fail "the installed session: status $status"
echo x > "$opt/payload/overlays/usr/lib/libold.dylib"
login_stale 'a file that is not staged' './overlays/usr/lib/libold.dylib'
rm "$opt/payload/overlays/usr/lib/libold.dylib"
mv "$opt/payload/bin/sugarplum-mach-relay" "$T/"
login_stale 'a missing file' './bin/sugarplum-mach-relay'
echo other > "$opt/payload/bin/sugarplum-mach-relay"
login_stale 'another relay' './bin/sugarplum-mach-relay'
mv "$T/sugarplum-mach-relay" "$opt/payload/bin/"
echo other >> "$opt/apple/20G1443/daemons/lsd"
login_stale 'another lsd' './lsd'
cp "$vm/sugarplum-work/media/daemons/lsd" "$opt/apple/20G1443/daemons/"
# The same compositor, but not the installed one.
ln -sfn "$login_work/stage/payload/bin/sugarplum-windowserver" "$T/login-proc/8/exe"
login_stale 'a compositor from another place' 'BINARY STALE'
ln -sfn "$opt/payload/bin/sugarplum-windowserver" "$T/login-proc/8/exe"
echo "# changed" >> "$login_work/stage/sugarplum-vm-a.py"
login_stale 'another script in stage/' 'sugarplum-vm-a.py: FAILED'
cp "$vm/sugarplum-work/stage/sugarplum-vm-a.py" "$login_work/stage/"
login_check
((status == 0)) || fail 'the installed session at the end'

# --- the real runners -----------------------------------------------------------------------------------------------
for f in "$here"/sugarplum-vm-*.sh; do
    # These name the compositor without starting it. The last three ask a running one for a screenshot or its window list.
    case ${f##*/} in
        sugarplum-vm-binaries.sh | sugarplum-vm-runtime.sh | sugarplum-vm-gc.sh) continue ;;
        sugarplum-vm-backend.sh | sugarplum-vm-apple-skylight.sh | sugarplum-vm-dock-launch.sh) continue ;;
    esac
    if grep -q 'bin/sugarplum-windowserver' "$f"; then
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
