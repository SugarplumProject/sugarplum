# shellcheck shell=bash disable=SC2154,SC2034
# Sourced by harness/vm/vm-current.sh, for the VM, and by scripts/build-package.sh, for the Debian package: the only list of our builds, and
# the only list of the files of the payload (runtime/paths.sh says what that is).
#
# A build is current when its record in target/vm-builds/NAME has the signature of its sources (content, not mtime; untracked files
# count), its toolchain or container image, and its output. The record is written only if no source was written while the build ran;
# otherwise it is built again. Documentation and the scripts of the VM are no sources, so changing them builds nothing. Delete
# target/vm-builds to build everything again.
#
# Needs $root (the repository) as the current folder, and the functions log and die, of which die ends the script. Another
# compositor can be named in $build_override, which then takes the place of the one of this tree.

build_override=${build_override:-}
build_unneeded=${build_unneeded:-none}
# The definitions of the messages, which the builds of rust generate code from. Its development shell uses those that
# rust/flake.lock pins, unless this names a folder that is not of such a shell. Only then are there files to sign: the folder and
# the table beside it.
build_definitions=${SUGARPLUM_HARNESS_MIG_DEFINITIONS:-}
case $build_definitions in
    "" | /nix/store/*-source/definitions) build_definitions= ;;
    /*) [[ -d $build_definitions && -r $build_definitions ]] || die "SUGARPLUM_HARNESS_MIG_DEFINITIONS: there is no readable folder $build_definitions"
        # A link is signed by the name it points to, not by what is in the folder.
        build_definitions=$(realpath "$build_definitions") || exit 1 ;;
    *) die "SUGARPLUM_HARNESS_MIG_DEFINITIONS has to be an absolute path, and is $build_definitions" ;;
esac
[[ $build_definitions != *[[:space:]]* ]] || die "SUGARPLUM_HARNESS_MIG_DEFINITIONS: a path with a space does not work here: $build_definitions"
build_definition_sources=$build_definitions
if [[ -n $build_definitions ]]; then
    for build_definition_table in "${build_definitions%/*}"/*.tsv; do
        [[ -r $build_definition_table ]] || die "SUGARPLUM_HARNESS_MIG_DEFINITIONS: there is no readable .tsv file with the table beside $build_definitions"
        [[ $build_definition_table != *[[:space:]]* ]] || die "SUGARPLUM_HARNESS_MIG_DEFINITIONS: a path with a space does not work here: $build_definition_table"
        build_definition_sources+=" $build_definition_table"
    done
fi

# The submodules that our files are built from.
build_submodules=(rust compat)
check_submodules() {
    local name
    for name in "${build_submodules[@]}"; do
        [[ -e $name/.git ]] || die "$name is not checked out; run git submodule update --init"
    done
}
check_submodules

# ---------------------------------------------------------------- builds
# Darling and its dyld are built from the commits that these submodules pin, which need not be checked out.
darling_pin=$(scripts/submodule-pin.sh darling) || exit 1
dyld_pin=$(scripts/submodule-pin.sh darling-dyld) || exit 1
# The one that just build-darling makes, for a system image.
darling_build=darling-${darling_pin:0:12}-x86_64-debian13-opt-sugarplum-current
check_darling() {
    [[ -s dist/$darling_build.tar.zst && -s dist/$darling_build.tar.zst.sha256 && -s dist/$darling_build.manifest.txt ]] ||
        die "Darling has not been built from the pinned fork yet (dist/$darling_build.tar.zst, its .sha256 or its manifest is missing); run just build-darling"
}

# "name|toolchain|outputs|sources|command", from the repository root. The toolchain is `mac` (Apple's clang and
# SDK) or container images. rust/flake.lock is a source of the builds of rust, because it pins the message definitions
# and, for the one on macOS, rustc. A source that does not exist counts too: once it appears, the build is out of date. No
# two builds may have an output in common, because each signs its own. The command is signed with the toolchain, so the commits
# in the comment of dyld-cache-probe count as its sources: the pinned probe, and the Darling it is built in.
build_table() {
    local rust='rust/crates rust/Cargo.toml rust/Cargo.lock rust/.cargo rust/rust-toolchain rust/rust-toolchain.toml'
    rust+=" rust/scripts rust/flake.nix rust/flake.lock $build_definition_sources"
    local cross=sugarplum/cross-build:debian13
    if [[ -z $build_override ]]; then
        echo "windowserver|sugarplum/windowserver-build:debian13|dist/windowserver/sugarplum-windowserver|$rust|scripts/in-submodule.sh rust scripts/build-windowserver.sh \"\$PWD/dist/windowserver\""
    fi
    cat <<EOF
sugarplum|sugarplum/windowserver-build:debian13|dist/sugarplum/sugarplum|$rust|scripts/in-submodule.sh rust scripts/build-windowserver.sh --command "\$PWD/dist/sugarplum"
mach-o|mac|dist/mach-o/sugarplum-mach-relay dist/mach-o/sugarplum-render-server|$rust|scripts/in-submodule.sh rust scripts/build-mach-o.sh "\$PWD/dist/mach-o"
overlays|mac|dist/overlays/System dist/overlays/usr|compat/src compat/build-lib.sh compat/build-overlays.sh|compat/build-overlays.sh dist/overlays
finder|mac|dist/overlays/finder|compat/src compat/build-lib.sh compat/shims/build-finder-compat.sh|compat/shims/build-finder-compat.sh dist/overlays
apple-lsd|mac|dist/apple-lsd/lsd|compat/shims compat/build-lib.sh|compat/shims/build-apple-lsd.sh dist/apple-lsd
apple-lsd-list|mac|dist/apple-lsd/list|compat/shims compat/build-lib.sh|compat/shims/build-apple-lsd-list.sh dist/apple-lsd
apple-db|mac|dist/apple-lsd/db|compat/shims compat/build-lib.sh|compat/shims/build-apple-db.sh dist/apple-lsd
apple-filecoordination|mac|dist/apple-lsd/filecoordination|compat/shims compat/build-lib.sh|compat/shims/build-apple-filecoordination.sh dist/apple-lsd
apple-icons|mac|dist/apple-lsd/icons|compat/shims compat/build-lib.sh|compat/shims/build-apple-icons.sh dist/apple-lsd
apple-fonts|mac|dist/apple-lsd/fonts|compat/shims compat/build-lib.sh|compat/shims/build-apple-fonts.sh dist/apple-lsd
apple-appleevents|mac|dist/apple-lsd/appleevents|compat/shims compat/build-lib.sh|compat/shims/build-apple-appleevents.sh dist/apple-lsd
apple-cvms|mac|dist/apple-lsd/cvms|compat/shims compat/build-lib.sh|compat/shims/build-apple-cvms.sh dist/apple-lsd
probes|mac|dist/probes/memory-entry-probe dist/probes/xpc-shmem-probe dist/probes/freadlink-probe dist/probes/finder-services-probe|harness/probes|harness/probes/build.sh dist/probes
dyld-cache-probe|$cross|dist/dyld-cache-probe dist/libdyld-cache-probe.dylib|scripts/build-dyld-probe.sh scripts/container/build-dyld-probe-inner.sh|scripts/build-dyld-probe.sh --force # $dyld_pin in $darling_pin
EOF
    if [[ ${SUGARPLUM_HARNESS_SKYLIGHT_TRACE:-} == 1 ]]; then
        echo 'trace|mac|dist/macos-probe/libsugarplum-trace.dylib|harness/macos-probe|harness/macos-probe/build.sh'
    fi
}
# Those that the script that sources this needs. It lists the others in $build_unneeded, with spaces between them.
build_names() { build_table | cut -d'|' -f1 | grep -vxF "$(tr ' ' '\n' <<< "$build_unneeded")"; }
# Sets name, tools, outputs, sources and command, which the caller declares, to NAME's row.
build_row() {
    local row
    row=$(build_table | grep "^$1|") || die "no build named $1"
    IFS='|' read -r name tools outputs sources command <<< "$row"
}

sha_of_input() { shasum -a 256 | cut -d' ' -f1; }
# Two signatures of the given paths, of their content and of each file's last write. One line per group separated by `--`.
build_sig() { python3 -I "$root/harness/tools/tree-sig.py" --paths "$root" "$@"; }

build_clt=/Library/Developer/CommandLineTools
build_mac_toolchain=$({ clang --version; $build_clt/usr/bin/clang --version; cat $build_clt/SDKs/MacOSX.sdk/SDKSettings.json; } 2>&1 | sha_of_input)
build_toolchain() { # TOOLCHAIN COMMAND
    # shellcheck disable=SC2086 # $1 can be a list of images
    {
        echo "$2"
        case $1 in
            mac) echo "$build_mac_toolchain" ;;
            # The layers, not the image id: `docker build` gives an unchanged image a new id.
            *) docker image inspect -f '{{.RootFS.Layers}}' $1 ;;
        esac
    } 2>&1 | sha_of_input
}

# What the record of NAME would say now: one line each for its sources, toolchain and output.
build_record() {
    local name tools outputs sources command record
    build_row "$1"
    # shellcheck disable=SC2086 # lists of paths without spaces
    record="$(build_sig $sources -- $outputs | cut -d' ' -f1 | paste -d' ' <(printf 'sources\noutput\n') -)
toolchain $(build_toolchain "$tools" "$command")"
    [[ $(grep -Ec ' [0-9a-f]{64}$' <<< "$record") -eq 3 ]] || die "could not compute the signature of $name"
    printf '%s\n' "$record"
}

# Why NAME must be built, or nothing when it is current.
build_state() {
    local now line
    if [[ ! -s target/vm-builds/$1 ]]; then echo 'no record of its build'; return 0; fi
    now=$(build_record "$1") || exit 1
    while IFS= read -r line; do
        if ! grep -qxF "$line" "target/vm-builds/$1"; then echo "its ${line%% *} changed"; return 0; fi
    done <<< "$now"
}

build_one() { # NAME
    local name tools outputs sources command before after path record
    build_row "$1"
    mkdir -p target/vm-builds
    rm -f "target/vm-builds/$name"
    # shellcheck disable=SC2086
    before=$(build_sig $sources) || die "could not read the sources of $name"
    bash -c "$command" < /dev/null 9>&- || die "the build of $name failed: $command"
    for path in $outputs; do
        [[ -s $path ]] || die "the build of $name wrote no $path"
    done
    record=$(build_record "$name") || exit 1
    # Last, so that it also covers the record.
    # shellcheck disable=SC2086
    after=$(build_sig $sources) || die "could not read the sources of $name"
    if [[ $before != "$after" ]]; then
        log "the sources of $name were written to while it was built"
        return 0
    fi
    printf '%s\n' "$record" > "target/vm-builds/$name.new"
    mv -f "target/vm-builds/$name.new" "target/vm-builds/$name"
}

# Build what is not current, until a pass over all builds finds nothing to do.
build_all() {
    local pass name reason built
    check_darling
    for pass in 1 2 3 4; do
        built=0
        for name in $(build_names); do
            reason=$(build_state "$name") || exit 1
            [[ -n $reason ]] || continue
            log "building $name: $reason"
            build_one "$name"
            built=1
        done
        if ((!built)); then return 0; fi
    done
    die 'the sources keep changing while they are built; run it again once they are at rest'
}

# ---------------------------------------------------------------- the payload
file_mode() { if [[ -x $1 ]]; then echo 755; else echo 644; fi; }

# "source|path in the payload|mode" for every file of it. It has no file of Apple's. The builds have to be current.
payload_table() {
    local o=dist/overlays f place
    for f in runtime/*.sh runtime/*.py runtime/session/*.sh; do echo "$f|$f|755"; done
    for f in runtime/image/*.sh runtime/image.manifest runtime/session/sddm/{sugarplum.desktop,sugarplum-sddm.conf}; do echo "$f|$f|644"; done
    for f in calculator-boundary-selection finder-images dock-images; do
        echo "config/cache-allowlists/$f.txt|images/$f.txt|644"
    done
    # What runtime/image.manifest puts in an image, and Darling, which is the most of it.
    for f in $(find $o/System $o/usr -type f ! -name .DS_Store | LC_ALL=C sort); do
        echo "$f|overlays/${f#"$o"/}|$(file_mode "$f")"
    done
    echo "$o/finder/libsystem_eligibility.dylib|finder-overlay/libsystem_eligibility.dylib|755"
    for f in sugarplum-mach-relay sugarplum-render-server; do echo "dist/mach-o/$f|bin/$f|755"; done
    for f in dist/dyld-cache-probe dist/libdyld-cache-probe.dylib; do echo "$f|darling/${f##*/}|755"; done
    echo "dist/$darling_build.tar.zst|darling/darling.tar.zst|644"
    for f in dist/apple-lsd/{lsd,list,db,filecoordination,icons,fonts,appleevents,cvms}/*; do
        place=$(shim_place "${f##*/}") || exit 1
        if [[ -n $place ]]; then echo "$f|$place|$(file_mode "$f")"; fi
    done
    echo "${build_override:-dist/windowserver/sugarplum-windowserver}|bin/sugarplum-windowserver|755"
}
# Where a file of dist/apple-lsd goes, or nothing for a test program. Everything that the builds in compat/shims write is ours. An
# earlier version of them put Apple's daemons there too, which must never get into the payload. So each file is named here, and one
# that is not is an error.
shim_place() { # NAME
    case $1 in
        RunningBoard | sugarplum-runningboardd | libapple-icons-cache.dylib | \
            libapple-lsd-shim.dylib | libapple-db-shim.dylib | libapple-dock-prefs-shim.dylib | \
            libapple-filecoordination-shim.dylib | libapple-icons-shim.dylib | libapple-fonts-shim.dylib | \
            libapple-appleevents-shim.dylib | libapple-cvms-shim.dylib) echo "shims/$1" ;;
        apple-lsd-list | apple-db-query) ;;
        *) die "dist/apple-lsd has $1, which shim_place in scripts/lib/builds.sh does not know" ;;
    esac
}

# One `NOT THE CURRENT TREE: ...` line for each thing that is known not to come from the working tree.
not_current() {
    local built
    if [[ -n $build_override ]]; then
        echo "NOT THE CURRENT TREE: the compositor is $build_override (SUGARPLUM_HARNESS_WINDOWSERVER_BIN), sha256 $(sha_of_input < "$build_override")"
    fi
    if [[ -n $build_definitions ]]; then
        # shellcheck disable=SC2086 # a list of paths without spaces
        echo "NOT THE CURRENT TREE: the message definitions are $build_definitions (SUGARPLUM_HARNESS_MIG_DEFINITIONS), signature $(build_sig $build_definition_sources | cut -d' ' -f1)"
    fi
    built=$(sed -n 's/^commit: *//p' "dist/$darling_build.manifest.txt" | head -1)
    if [[ $built != "$darling_pin" ]]; then
        echo "NOT THE CURRENT TREE: Darling was built from ${built:-an unknown commit}, not from the pinned $darling_pin (just build-darling)"
    fi
}
