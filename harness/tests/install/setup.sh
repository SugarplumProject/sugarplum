#!/usr/bin/env bash
# Sourced by test-install.sh before each of its parts (install/*.sh): the made-up files that are given to runtime/install.sh, the
# programs that it finds in front of the real ones, and what several parts use to run it and to look at what it did.
# Everything is in $tmp. The installation is in $root, which is $tmp/root at first, and `use` changes it.
# shellcheck disable=SC2034,SC2154 # the parts use these, and $here is from test-install.sh
tmp=$(mktemp -d)
trap 'chmod -R u+rwx "${tmp:?}"; rm -rf "${tmp:?}"' EXIT
tmp=$(cd "$tmp" && pwd -P)
fail() { echo "FAIL: $*" >&2; [[ ! -s $tmp/out ]] || tail -20 "$tmp/out" >&2; exit 1; }
root=$tmp/root payload=$tmp/given/payload apple=$tmp/given/apple key=$tmp/given/key
opt=$root/opt/sugarplum
into=$opt/apple/20G1443
cache=dyld/dyld_shared_cache_x86_64
mkdir -p "$root/proc" "$payload" "$apple/dyld" "$tmp/bin" "$tmp/aside"
# Takes a file or a folder away. Nothing is deleted before the end.
aside() { mv -T -- "$1" "$(mktemp -d "$tmp/aside/XXXXXX")/x"; }

# --- what is installed ----------------------------------------------------------------------------------------------
export TMPDIR=$tmp
# shellcheck source=harness/tests/image-inputs.sh
source "$here/image-inputs.sh"
make_payload "$payload"
make_apple "$apple"
pin "$payload" "$apple"
put compositor "$payload/bin/sugarplum-windowserver"
put library "$payload/overlays/usr/lib/liba.dylib"
chmod 775 "$payload/bin/"* "$payload/overlays"
chmod 660 "$payload/overlays/usr/lib/liba.dylib"
for t in ui opencl core finder-icons wallpaper menu-bar apps/Calculator.app apps/TextEdit.app; do put "file of $t" "$apple/$t/Versions/A/file"; ln -s A "$apple/$t/Versions/Current"; done
ln -s ../Versions/nowhere "$apple/ui/Versions/dangling"
sign_trees "$apple"
put 'not in the list' "$apple/daemons/other"
make_cache() { # FILE SIZE UUID-BYTES
    truncate -s "$2" "$1"
    # shellcheck disable=SC2059 # the bytes
    printf "$3" | dd of="$1" bs=1 seek=88 conv=notrunc status=none
}
uuid='\x18\x9a\x60\x52\xc4\x84\x3f\xd5\x80\xef\x60\xe6\x74\x77\x35\xc8'
make_cache "$apple/$cache" 2449473536 "$uuid"
secret=$(printf 'Kq7%.0s' {1..21})Z
printf '%s\n' "$secret" > "$key"
echo private > "$tmp/private" # which is no key, and must not be read
# shellcheck source=harness/tests/stand-ins.sh
source "$here/stand-ins.sh"
mkdir "$tmp/stand-ins"
stand_in_flock "$tmp/stand-ins"
export PATH=$PATH:$tmp/stand-ins
# Every program that the installer starts leaves its arguments in $tmp/arguments, as far as this can see them, with an @ in front if
# a user's rights are what it has (5). The scripts $tmp/at-any and $tmp/at-PROGRAM are run before it.
wrap_programs() { # PROGRAM...
    local program
    for program in "$@"; do
        # shellcheck disable=SC2016
        printf '#!%s\nprintf "%%s\\n" "${AS_OWNER:-}%s $*" >> %q\nprogram=%s\nif [[ -e %q ]]; then source %q; fi\nif [[ -e %q ]]; then source %q; fi\nexec %q "$@"\n' "$BASH" "$program" "$tmp/arguments" "$program" "$tmp/at-any" "$tmp/at-any" "$tmp/at-$program" "$tmp/at-$program" \
            "$(type -P "$program")" > "$tmp/bin/$program"
    done
    printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep" # no SDDM
    printf '#!/bin/sh\n' > "$tmp/bin/sleep" # /proc here is never late
    chmod +x "$tmp/bin/"*
    # With `plain` the installer has only these in front of the real ones if there is no script to run. That takes half the time.
    mkdir "$tmp/plain"
    cp "$tmp/bin/pgrep" "$tmp/bin/sleep" "$tmp/plain"
}
wrap_programs cp mv dd stat cmp chmod tr od mktemp python3 rm tar cat test sync flock ln touch

# shellcheck disable=SC2016
installer() {
    local programs=$tmp/bin:$tmp/plain hooks=("$tmp"/at-*)
    status=0
    if [[ -n ${plain:-} && ! -e ${hooks[0]} ]]; then programs=$tmp/plain; fi
    # Bash says here if it was killed.
    { PATH=$programs:$PATH bash -c 'echo $$ > "$0"; exec bash "$@"' "$tmp/pid" "$payload/runtime/install.sh" "$@" > "$tmp/out" 2>&1 || status=$?; } 2> /dev/null
    cat "$tmp/out" >> "$tmp/output"
}
install_all() { installer install --payload "$payload" --apple "$apple" --key "$key" --root "$root"; }
# Every file and folder, with what a replacement or a change of it would alter. The times only of files.
listing() {
    (cd "$root" && find . -path ./proc -prune -o -exec stat -c '%N %i %a %s %u' {} + && find . -path ./proc -prune -o -type f -exec stat -c '%n %Y' {} +) | LC_ALL=C sort
}
umask 077 # does not matter
# The key must not be in the output or in the arguments of a program. Each part ends with this.
no_key() {
    [[ -n $(head -c 1 -q "$tmp"/{,round-*/}arguments) && -n $(head -c 1 -q "$tmp"/{,round-*/}output) ]] 2>/dev/null || fail 'nothing was recorded'
    if grep -qsF "${secret:0:20}" "$tmp/arguments" "$tmp/output" "$tmp"/round-*/{arguments,output}; then fail 'the key is in the output or in an argument'; fi
}

# --- what it did ----------------------------------------------------------------------------------------------------
builder() { python3 -I "$payload/runtime/image.py" "$@"; }
inode() { stat -c %i "$1"; }
refused() { # WHAT WORDS
    ((status != 0)) && grep -qF -- "$2" "$tmp/out" || fail "$1: status $status"
    [[ $(listing) == "$before" ]] || fail "$1: changed $(diff <(echo "$before") <(listing) | head -5)"
}
process() { # EXE ARGUMENT...
    mkdir -p "$root/proc/4711"
    ln -sfn "$1" "$root/proc/4711/exe"
    printf '%s\0' "${@:2}" > "$root/proc/4711/cmdline"
}
kept() { # WHAT: all is as it was, but there can be a new image, and something left over in the folders of our files, which changes their size
    local gone
    gone=$(LC_ALL=C comm -23 <(echo "$before") <(listing) | grep -vE "^'?\./(opt/sugarplum(/images|/versions|/apple)?|etc/sugarplum)'? " || true)
    [[ -z $gone ]] || fail "$1: changed $gone"
}
compositor=/opt/sugarplum/payload/bin/sugarplum-windowserver launcher=/usr/local/bin/sugarplum-session
library=$payload/overlays/usr/lib/libdarling_crash_trace.dylib
in_image=libexec/darling/usr/lib/libdarling_crash_trace.dylib
active() { readlink "$opt/current"; }
# All that an update could change in an image: the content, mode, time and inode of each file. A switch changes the time of one folder.
image_files() { (cd "$opt/$1" && find . -type f -exec stat -c '%n %a %s %Y %i' {} + -exec sha256sum {} + && find . -type l -exec stat -c '%N %Y' {} +) | LC_ALL=C sort; }
images() { (cd "$opt/images" && LC_ALL=C && echo *); }
damage() { printf '\1' | dd of="$opt/$1/libexec/darling/usr/sbin/iokitd" bs=1 seek=2 conv=notrunc status=none; }

# --- versions -------------------------------------------------------------------------------------------------------
# It works in folders of its own, which take the names of the one above.
use() { root=$1 opt=$1/opt/sugarplum; }
# The same files under other names, which is enough: no file is changed, only replaced.
copy_root() { rm -rf -- "${2:?}"; cp -al -- "$1" "$2"; use "$2"; } # FROM TO
own=$payload/runtime/session/sugarplum-session.sh
cp "$own" "$tmp/launcher"
# The compositor and the launcher are in no image, so a payload can be another one without another image.
give() { # VERSION: `two-b` and `two` have the same image
    echo "$1" > "$payload/bin/sugarplum-windowserver"
    { cat "$tmp/launcher"; echo "# $1"; } > "$own"
    echo "${1%-?}" > "$library"
}
rollback() { installer rollback --root "$root"; }
last() { tail -n 1 "$tmp/out"; }
fails() { # CODE WORDS WHAT: with that as the last line
    [[ $status == "$1" && $(last) == "install.sh: "*"$2"* ]] || fail "$3: status $status, $(last)"
}
matches() { [[ $(cat "$opt/payload/image-id") == "$(basename "$(active)")" ]]; }
version() { local target; target=$(readlink "$opt/${1:-payload}") && echo "${target#versions/}"; } # [LINK]: its ID
versions() { (cd "$opt/versions" && LC_ALL=C && echo *); }
# Everything belongs together, and nothing is left over. BEFORE is the other version, or empty if there is none, and CHOSEN the one to go
# back to from a temporary one.
is_version() { # WHAT VERSION BEFORE [CHOSEN]
    local found before='' image version
    found="$(cat "$opt/payload/bin/sugarplum-windowserver") $(cat "$opt/current/$in_image")"
    [[ $found == "$2 ${2%-?}" ]] && matches || fail "$1: not $2, but $found"
    # A run that was cut short had not come to the launcher, and only a whole one brings it.
    [[ -n ${only_settled:-} || $(tail -n 1 "$root/usr/local/bin/sugarplum-session") == "# $2" ]] || fail "$1: not the launcher of $2"
    for version in "$opt"/versions/*; do
        if [[ -n ${was_stopped:-} && $version == *.new-remove ]]; then continue; fi
        [[ $version =~ /[0-9a-f]{12}$ && -d $version && ! -L $version && -s $version/image-id ]] || fail "$1: $version is left"
    done
    for found in payload payload.previous chosen payload.before; do
        if [[ -L $opt/$found ]]; then
            [[ -d $opt/versions/$(version "$found") ]] || fail "$1: $found leads to $(readlink "$opt/$found")"
        elif [[ -e $opt/$found ]]; then
            fail "$1: $found is no link"
        fi
    done
    [[ ! -L $opt/payload.before && $(content chosen) == "${4:-}" ]] || fail "$1: the chosen version is not '${4:-}', but '$(content chosen)'"
    if [[ -L $opt/previous || -L $opt/payload.previous ]]; then
        before="$(cat "$opt/payload.previous/bin/sugarplum-windowserver") $(cat "$opt/previous/$in_image")"
        [[ $(cat "$opt/payload.previous/image-id") == "$(basename "$(readlink "$opt/previous")")" ]] || fail "$1: the payload before is not the one of its image"
    fi
    [[ $before == "${3:+$3 ${3%-?}}" ]] || fail "$1: the version before is not '$3', but '$before'"
    for image in "$opt"/images/*; do
        if [[ -n ${was_stopped:-} && $image == *.new-remove ]]; then continue; fi
        [[ $image =~ /[0-9a-f]{16}$ ]] || fail "$1: $image is left"
        [[ $(stat -c %a "$image") == "$([[ $image -ef $opt/current ]] && echo 755 || echo 700)" ]] || fail "$1: the mode of $image is $(stat -c %a "$image")"
    done
    # A run that was stopped can leave a link beside its place, and an image that was to go.
    [[ -n ${was_stopped:-} || -z $(find "$root" -name '*.new-*') ]] || fail "$1: $(find "$root" -name '*.new-*' | head -3) is left"
}
content() { cat "$opt/$1/bin/sugarplum-windowserver" 2>/dev/null || true; } # LINK
found_state() { echo "$(content payload),$(content payload.previous),$(content chosen)"; }
# A STATE is what is installed: the version in use, the one before and the chosen one, with commas between. The last two can be empty.
is_state() { # WHAT STATE
    local version before chosen
    IFS=, read -r version before chosen <<< "$2"
    [[ $(found_state) == "$2" ]] || fail "$1: $(found_state), and not $2"
    is_version "$1" "$version" "$before" "$chosen"
}
uninstall() { installer uninstall --root "$root"; }
named() { installer install --payload "$payload" --root "$root" --name "$1" "${@:2}"; } # NAME [OPTION...]
try() { named "$1" --temporary; } # NAME
switch() { installer switch "$1" --root "$root" "${@:2}"; } # NAME|ID [OPTION...]
back() { installer back --root "$root" "$@"; }
remove() { installer remove "$1" --root "$root"; } # NAME|ID
tidy() { installer tidy --root "$root"; }
develop() { installer install --payload "${1:-$payload}" --root "$root" --development; } # [FOLDER]
# A Darling that starts as the image is closed: at any earlier time it is found before. The image is open again.
late_darling() { # WHAT COMMAND...
    copy_root "$tmp/versions" "$tmp/other"
    printf 'if [[ "$*" == "0700 -- "* ]]; then stat -c %%a %q > %q; mkdir -p %q; ln -sfn %q %q; fi\n' "$opt/$(active)" "$tmp/mode" "$root/proc/4711" "/opt/sugarplum/$(active)/bin/darling" "$root/proc/4711/exe" > "$tmp/at-chmod"
    "${@:2}"
    rm "$tmp/at-chmod"
    fails 4 'Darling is running (pid 4711)' "$1"
    [[ $(cat "$tmp/mode") == 755 && $(stat -c %a "$opt/$(active)") == 755 ]] || fail "$1: the image is closed"
    aside "$root/proc/4711"
}
# Three named versions, of which n-three is in use and n-two is the one before. two-b in n-one has the same image as two. In the other one
# the temporary version n-four is in use.
make_named() {
    local version
    use "$tmp/start-named"
    mkdir -p "$root/proc"
    give first
    install_all
    for version in one:two-b two:two three:three; do
        give "${version#*:}"
        named "n-${version%:*}"
    done
    is_state 'the named versions' three,two,
    copy_root "$root" "$tmp/start-chosen"
    give four
    try n-four
    is_state 'the temporary version' four,two,three
}
# The first with the version three, and two-b before it. The others with two and one, and with two-b and two.
make_versions() {
    use "$tmp/versions"
    mkdir -p "$root/proc"
    chmod 755 "$root"
    give two-b
    install_all
    give three
    install_all
    is_version 'the versions' three two-b
}
make_starts() {
    use "$tmp/start-two"
    mkdir -p "$root/proc"
    give one
    install_all
    give two
    install_all
    is_version 'the start' two one
    copy_root "$root" "$tmp/start-two-b"
    give two-b
    install_all
    is_version 'the other start' two-b two
}

# --- a run that is cut short at each step ---------------------------------------------------------------------------
# A run is killed or stopped before the first, the second ... change that it makes from the switch on. A kill leaves what is there then,
# so a run that is not killed shows them all: this keeps a copy of each. (8 really kills it.) There is one of the two versions, or no
# session starts, and each command that comes next has to find its way from there. A signal that it can act on leaves one of the two,
# whole, and the right one before it.
cat > "$tmp/at" <<'EOF'
case $program in
    mv | ln | chmod | touch | rm) changes=1 ;;
    *) changes= ;;
esac
if [[ -n $changes ]] && [[ -e $tmp/count || "$program $*" == 'chmod 0700 -- '* || "$program $*" == 'mv --exchange '* || "$*" == *versions/* ]]; then
    count=0
    if [[ -e $tmp/count ]]; then count=$(< "$tmp/count"); fi
    echo $((++count)) > "$tmp/count"
    if [[ $at == each ]]; then
        "$real_cp" -al "$tmp/cut" "$tmp/state-$count"
        echo "$program ${*##*/}" > "$tmp/state-$count.txt"
    elif ((count == at)); then
        kill -TERM "$(< "$tmp/pid")"
    fi
fi
EOF
run_at() { # FOLDER AT COMMAND...: on a copy of the folder
    copy_root "$1" "$tmp/cut"
    if [[ -e $tmp/count ]]; then aside "$tmp/count"; fi
    { printf 'tmp=%q at=%q real_cp=%q\n' "$tmp" "$2" "$(type -P cp)"; cat "$tmp/at"; } > "$tmp/at-any"
    "${@:3}"
    aside "$tmp/at-any"
}
# All that the next run can tell about a folder in $root: each name with its kind, mode, owner, size and time, and where a link leads. Of what
# is in a folder beside its place (NAME.new-XXXXXX), which every run only removes, just the modes.
traits() { # FOLDER
    find "$1" -path "$1/proc" -prune -o -type d -name '*.new-??????' -printf '%P\n' -prune -o -printf '%P %y %m %U %s %T@ %l\n' | LC_ALL=C sort
    find "$1" -path '*.new-??????/*' -printf '%y %m\n' | LC_ALL=C sort -u
}
# The command goes through these STATEs, from the one that is there to the one that it is for. Behind each is the one that a rollback has to
# find from there. Once it has left a STATE, it must not fall back to it. AGAIN is the STATE after the command is run once more from the
# last one: that one, if nothing is said. STOPS says if it is stopped by the signal at each step too.
interrupt() { # WHAT COMMAND GIVEN STOPS AGAIN STATE>AFTER-A-ROLLBACK...
    local what=$1 command=$2 stops=$4 again=$5 at states cut result outcome='' reached=0 all=("${@:6}") n folder=$tmp/start was_stopped='' only_settled=''
    local end=${all[-1]%>*} known='' traits skipped=0
    again=${again:-$end}
    give "$3"
    run_at "$folder" each "$command"
    ((status == 0)) || fail "$what: status $status"
    is_state "$what" "$end"
    states=$(< "$tmp/count")
    for ((at = 1; at <= states; at++)); do
        # A step within a folder that is not in its place yet makes no difference to what comes next.
        traits=$(traits "$tmp/state-$at")
        if [[ $traits == "$known" ]]; then skipped=$((skipped + 1)); continue; fi
        known=$traits
        cut="$what, killed at step $at ($(cat "$tmp/state-$at.txt"))"
        use "$tmp/state-$at"
        result=none
        if [[ -e $opt/current ]] && matches; then
            result=$(content payload)
            # The file goes with its version at each step.
            if [[ $command == develop_copy ]]; then
                [[ $(cat "$opt/payload/development" 2>/dev/null) == "$([[ $result != "${end%%,*}" ]] || echo "$payload")" ]] || fail "$cut: the file development is not the one of $result"
            fi
            [[ $(cat "$opt/current/$in_image") == "${result%-?}" ]] || fail "$cut: a mixture"
            if [[ $(stat -c %a "$opt/$(active)") == 700 ]]; then result+=-closed; fi
        fi
        # No session starts then, and only this link says that `back` has to be run again.
        if [[ $command == back && -L $tmp/start/opt/sugarplum/chosen && ! -L $opt/chosen && $result =~ ^none$|-closed$ ]]; then
            fail "$cut: the link chosen is gone, and no session can start ($result)"
        fi
        if [[ $outcome != *" $result" ]]; then outcome+=" $result"; fi
        # Only what each command begins with.
        copy_root "$tmp/state-$at" "$tmp/more"
        tidy
        ((status == 0)) || fail "$cut, then tidied: status $status"
        for ((n = reached; n < ${#all[@]}; n++)); do if [[ $(found_state) == "${all[n]%>*}" ]]; then break; fi; done
        ((n < ${#all[@]})) || fail "$cut, then tidied: $(found_state), and not one of ${all[*]:reached}"
        reached=$n only_settled=1
        is_state "$cut, then tidied" "${all[n]%>*}"
        only_settled=
        copy_root "$tmp/state-$at" "$tmp/more"
        "$command"
        ((status == 0)) || fail "$cut, then again: status $status"
        if [[ ${all[n]%>*} == "$end" ]]; then is_state "$cut, then again" "$again"; else is_state "$cut, then again" "$end"; fi
        use "$tmp/state-$at"
        rollback
        if [[ ${all[n]#*>} == none ]]; then
            fails 6 'there is no version before' "$cut, then rolled back"
        else
            ((status == 0)) || fail "$cut, then rolled back: status $status"
            is_state "$cut, then rolled back" "${all[n]#*>}"
        fi
    done
    ((reached == ${#all[@]} - 1)) || fail "$what: no step leaves $end"
    for ((at = 1; stops; at++)); do
        run_at "$folder" "$at" "$command"
        if ((status == 0)); then break; fi
        ((status == 143)) && [[ $(last) == *'stopped by a signal' ]] || fail "$what, stopped at step $at: status $status"
        was_stopped=1 only_settled=1
        for n in "${all[@]}"; do if [[ $(found_state) == "${n%>*}" ]]; then break; fi; done
        is_state "$what, stopped at step $at" "${n%>*}"
        was_stopped='' only_settled=''
        # From here on the image is there already, and need not be made for each step.
        if [[ $at == 1 && $(found_state) == "${all[0]%>*}" ]]; then
            copy_root "$root" "$tmp/early"
            folder=$tmp/early
        fi
    done
    ((at > 2 || !stops)) || fail "$what: only $at steps"
    echo "$what: ok at each of $states steps, of which $skipped change only what the next run removes:$outcome"
}
# What is given has the two files of an installed payload, with the ID of the image in use.
develop_copy() {
    basename "$(active)" > "$payload/image-id"
    echo /elsewhere > "$payload/development"
    develop
}
# Several at the same time, as they take long: each has what it changes in a folder of its own.
rounds=0
at_once() { # START ARGUMENT...: of interrupt
    rounds=$((rounds + 1))
    (
        umask 022 # as root, the owner of the given files runs some of it (5)
        main=$tmp tmp=$tmp/round-$rounds
        mkdir -p "$tmp/bin" "$tmp/aside"
        cp -R "$payload" "$tmp/payload"
        cp "$main"/{launcher,at} "$tmp"
        cp -al "$main/$1" "$tmp/start"
        # Not the same file as that of the others, who lock it too.
        cp "$main/$1/opt/sugarplum/lock" "$tmp/lock"
        mv "$tmp/lock" "$tmp/start/opt/sugarplum/lock"
        : > "$tmp/arguments"
        chmod 666 "$tmp/arguments"
        own=$tmp/payload/${own#"$payload/"} library=$tmp/payload/${library#"$payload/"} payload=$tmp/payload
        # The others need none, which saves time.
        wrap_programs mv ln chmod touch rm
        interrupt "${@:2}"
        touch "$tmp/passed"
    ) &
}
all_passed() {
    wait
    # What failed has said so.
    for ((; rounds; rounds--)); do [[ -e $tmp/round-$rounds/passed ]] || exit 1; done
}
