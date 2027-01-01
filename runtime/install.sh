#!/usr/bin/env bash
# Installs Sugarplum for everybody on this machine, goes back to the version before, or removes it again. Run it as root:
#   install.sh install --payload DIR [--apple DIR] [--key FILE] [--repair] [--development]
#                      puts our files, Apple's files and the DSMOS key where paths.sh says, makes the system image from them and
#                      switches to it, and installs the login session: the launcher, its entry in SDDM's list and an SDDM setting.
#                      DIR and FILE are laid out as paths.sh describes them. Without --apple or --key, those that are installed stay.
#                      With --repair it also reads the image in use, and makes it again if a file in it was damaged.
#                      With --development the installed payload says that it is a development version from DIR (`development` in paths.sh)
#   install.sh rollback
#                      switches to the payload and the image that were in use before the last install that changed one of them, and
#                      keeps those of now. So a second one comes back
#   install.sh uninstall
#                      removes all of that, also what a run or a setup that was cut short has left and images that are damaged. Then
#                      nothing of ours is there any more, or it fails. What the users have in their homes, their prefixes too, stays, and
#                      so does a file in /opt/sugarplum that is not ours, which it names
#   install.sh tidy
#                      only removes what a run that was cut short has left, after it completed that one or took it back, and images that
#                      are not in use any more. So there is as much space as there can be
#   install.sh in-use
#                      says who keeps the others from running, and changes nothing. A line for the first session and one for the first
#                      Darling that it finds, with tabs between: `session PID USER` and `darling PID USER PREFIX` (the prefix can be empty).
#                      Exits with 0 if there is neither, else with 3 or 4 as below
#   install.sh restart-needed
#                      succeeds if SDDM has not read our setting yet, which needs a restart. This one needs no root
# With --root DIR it works in DIR instead of /, for a package. Then it needs no root, and the files belong to whoever runs it.
# With --progress it prints `step NAME` before each step: check, apple, key, payload, image, switch, session, clean; for rollback
# check, verify, switch, session; for uninstall check, remove. All other lines are for people, and can change.
# If it fails, the last line on stderr says why, and the exit code is one of these:
#   2 wrong arguments     3 somebody has a session     4 a Darling runs, and the image would be another one, be repaired or go
#   5 the lock is taken, but there is no session that it can see. It says by whom     6 there is no version before
#   7 the disk is full, or would be     8 the key is missing or does not look like one     9 the version before is damaged
#   130, 143 a signal     1 everything else
# It cannot say whether a key is the right one: the program that calls it does that first.
#
# It refuses while any user has a session, and nobody can log in to one while it runs (take_lock). It can run again at any time:
# what is already as it should be stays untouched, and the rest is made beside its place and then put there in one step. So a run
# that is cut short leaves the old files or the new ones, never half of them.
# An image is images/ID (image.py), and `current` is a link to the one in use. An image is never changed: an update makes a new one, in
# which what is the same is hard links into the old one. A damaged one is made again as a whole, beside its place, and takes only files
# from the damaged one that are still right. image-id in a payload says which image it belongs to. The payload that was in
# use before stays, as payload.previous, and `previous` is a link to its image. That can be the one in use, since not every file of a
# payload is in the image. Neither is there without the other.
# `development` in a payload says how that version was last installed, and goes with it in a rollback. It is no part of the version: one
# that is only installed in another way than before gets or loses the file, and the version before stays. A given payload can have both
# files, as a copy of an installed one has. They are not taken from there.
# Only the image in use can be entered by others than root (0755). The others have a setuid launcher too, so their top folder is 0700.
# No mode of a file in an image is ever changed, since the file can be in several.
# A switch is several renames. The link `current` decides which version is in use, and a session starts only with the payload of
# that image (prepare.sh). All that a Darling uses without a session is in its image, so it only matters if that changes. If a run
# is cut short in between, settle() puts the payloads where they belong, as the next run starts.
# Whoever supplies the payload is trusted: root runs its image.py, and installs a setuid program that is in it. The care about links
# and owners is against others: another user who can write to a folder on the way, and files that change while this runs.
# The files it is given may belong to a user. Root never opens them: a user could put a link to a
# file that only root can read in their place at any moment. Programs with the rights of that user read them (as_owner), and root
# writes what they send to a folder that nobody else can enter. Then it looks at the copy: there may be only folders and files,
# and among Apple's files links that stay in their tree. Only a tree of Apple's itself, its signature and the cache may be links,
# which are followed. Every mode is set anew, for anybody to read and only root to write.
# shellcheck disable=SC2329 # cleanup is run by the trap
set -Eeuo pipefail
umask 022

payload=/opt/sugarplum/payload
previous_payload=/opt/sugarplum/payload.previous
# Beside its place in the payload, for the name that a new one has first.
mark=/opt/sugarplum/development
lock=/opt/sugarplum/lock
apple=/opt/sugarplum/apple/20G1443
key=/etc/sugarplum/dsmos-key
launcher=/usr/local/bin/sugarplum-session
desktop=/usr/local/share/wayland-sessions/sugarplum.desktop
sddm=/etc/sddm.conf.d/sugarplum.conf
images=/opt/sugarplum/images
current=/opt/sugarplum/current
previous=/opt/sugarplum/previous
# Where a setup unpacks Apple's files (sugarplum-paths). It is only there while that runs.
staging=/opt/sugarplum/setup
apple_trees=(ui opencl core finder-icons apps/Calculator.app apps/TextEdit.app)
apple_signatures=(ui.sig opencl.sig core.sig finder-icons.sig)
apple_daemons=(daemons/{launchservicesd,lsd,com.apple.lsd.plist,filecoordinationd,com.apple.FileCoordination.plist}
    daemons/{appleeventsd,com.apple.coreservices.appleevents.plist}
    daemons/{iconservicesagent,iconservicesd,com.apple.iconservices.iconservices{agent,d}.plist}
    daemons/com.apple.{fontd.useragent,FontWorker}.plist
    daemons/{system,com.apple.iconservices{agent,d}}.sb)
# The shared cache of 20G1443: its size, and the UUID in its header.
cache=dyld/dyld_shared_cache_x86_64
cache_id='2449473536 189a6052c4843fd580ef60e6747735c8'
# Without these a payload is none.
payload_files=(runtime/{paths,prepare,desktop}.sh runtime/image.{py,manifest} runtime/session/sugarplum-session.sh
    runtime/session/sddm/sugarplum{.desktop,-sddm.conf} bin/sugarplum-windowserver bin/sugarplum-mach-relay
    bin/sugarplum-render-server darling/darling.tar.zst)
root=
scratch=()
reader=()
progress=
with_repair=
# What `development` in the payload has to say, or nothing if there must be none.
development=
# Set while the image in use can be closed, or the payloads are not where they belong.
switching=
in_session=3 has_darling=4 is_locked=5 no_previous=6 no_space=7 bad_key=8 is_damaged=9

fail() { echo "install.sh: ${*:2}" >&2; exit "$1"; } # CODE WHY
die() { fail 1 "$@"; }
usage() {
    fail 2 'usage: install.sh install --payload DIR [--apple DIR] [--key FILE] [--repair] [--development] | rollback | uninstall | tidy | in-use | restart-needed, each with [--root DIR] [--progress]'
}
step() { if [[ -n $progress ]]; then echo "step $1"; fi; }
cleanup() {
    local status=$? full=0
    trap '' INT TERM HUP
    if [[ -n $switching ]]; then
        # What is left beside its place may be a payload that is needed. Then the next run settles it.
        (settle) > /dev/null 2>&1 || return 0
    fi
    # Before what was made is removed again. The program that had no space has said so in its own words.
    if ((status == 1)) && [[ -d $root/opt/sugarplum ]] && (($(free_space) < 16 << 10)); then full=1; fi
    if ((${#scratch[@]})); then rm -rf -- "${scratch[@]}"; fi
    if ((full)); then fail "$no_space" 'there is not enough disk space for /opt/sugarplum'; fi
}
# Control characters are the same in every locale, and all others stay as they are.
on_one_line() { local LC_ALL=C; printf '%s' "${1//[[:cntrl:]]/?}"; } # TEXT
free_space() { df -Pk "$root/opt/sugarplum" | awk 'NR == 2 { print $4 }'; } # in KB
# Everything is made beside its place, so a disk that is full does no harm. But it is better to know it before copying gigabytes.
need_space() { # KB WHAT
    local free
    free=$(free_space)
    if ((free < $1)); then
        # Those that a run could not remove at its end. A finished one of a run that was cut short is among them, and is made again.
        remove_images "$root$current" "$root$previous"
        free=$(free_space)
    fi
    if ((free < $1)); then fail "$no_space" "$2 needs $(($1 >> 10)) MB in /opt/sugarplum, and $((free >> 10)) MB are free"; fi
}
size_of() { # PATH...: in KB, as far as its owner can read it
    { as_owner du -skcD -- "$@" 2>/dev/null || true; } | awk 'END { print $1 + 0 }'
}
# What a run that was killed left beside the places of its files.
remove_leftovers() {
    local path
    for path in "$payload" "$mark" "$apple" "$key" "$launcher" "$desktop" "$sddm" "$current" "$previous"; do rm -rf -- "$root$path".new-??????; done
    for path in "$root$images"/*; do
        if [[ ${path##*/} =~ ^[0-9a-f]{16}\.new-[A-Za-z0-9]{6}$ ]]; then rm -rf -- "$path"; fi
    done
}

# The pid of a session, of whichever user: its launcher or its compositor.
session_pid() {
    local proc exe argument
    for proc in "$root"/proc/[0-9]*; do
        exe=$(readlink "$proc/exe" 2>/dev/null) || continue
        exe=${exe% (deleted)}
        if [[ $exe == "$payload/bin/sugarplum-windowserver" ]]; then echo "${proc##*/}"; return 0; fi
        case ${exe##*/} in bash | sh | dash) ;; *) continue ;; esac
        while IFS= read -r -d '' argument; do
            if [[ $argument == "$launcher" ]]; then echo "${proc##*/}"; return 0; fi
        done 2>/dev/null < "$proc/cmdline" || true
    done
    return 1
}
refuse_session() { # WHAT-NOW
    local pid
    if pid=$(session_pid); then fail "$in_session" "a Sugarplum session is running (pid $pid). Log out first. $1"; fi
}
# The pid of a Darling that runs from one of our images, of whichever user. That of its server if it can be, which says more.
darling_pid() {
    local proc exe found=''
    for proc in "$root"/proc/[0-9]*; do
        exe=$(readlink "$proc/exe" 2>/dev/null) || continue
        if [[ $exe == "$images"/* || $exe == "$current"/* ]]; then
            found=${proc##*/}
            if [[ ${exe% (deleted)} == */darlingserver ]]; then break; fi
        fi
    done
    [[ -n $found ]] && echo "$found"
}
# Sets darling_user and darling_prefix for a process of a Darling. Only its server knows the prefix.
look_at_darling() { # PID
    local words=()
    darling_prefix=''
    # darlingserver PREFIX UID GID ... It runs as root, but these are the user's.
    mapfile -d '' -t words 2>/dev/null < "$root/proc/$1/cmdline" || true
    if [[ ${words[0]:-} == *darlingserver && ${words[1]:-} == /* && ${words[2]:-} =~ ^[0-9]+$ ]]; then
        darling_prefix=${words[1]}
        darling_user=$(id -un -- "${words[2]}" 2>/dev/null) || darling_user=${words[2]}
    else
        darling_user=$(owner_of "$1")
    fi
}
owner_of() { stat -c %U "$root/proc/$1" 2>/dev/null || echo unknown; } # PID
refuse_darling() { # WHAT-NOW
    local pid whose='' how="with \`darling shutdown\`"
    pid=$(darling_pid) || return 0
    look_at_darling "$pid"
    if [[ -n $darling_prefix ]]; then
        # Quoted, since a user chooses the name of the prefix.
        whose=" for the user $darling_user with the prefix ${darling_prefix@Q}" how="as that user: DPREFIX=${darling_prefix@Q} $current/bin/darling shutdown"
    fi
    fail "$has_darling" "Darling is running (pid $pid)$whose, and has the image in use. Shut it down first, $how. $1"
}
in_use() {
    local pid status=0
    if pid=$(session_pid); then
        printf 'session\t%s\t%s\n' "$pid" "$(owner_of "$pid")"
        status=$in_session
    fi
    if pid=$(darling_pid); then
        look_at_darling "$pid"
        printf 'darling\t%s\t%s\t%s\n' "$pid" "$darling_user" "${darling_prefix//[[:cntrl:]]/?}"
        ((status)) || status=$has_darling
    fi
    return "$status"
}
# Says who has the lock, for the message. /proc/locks is no help: it names the process that took the lock, and that was a flock which has
# long ended. The lock belongs to the open file, and fdinfo says of each open file which locks it has.
lock_holders() {
    local file pid name last='' found=() more=''
    for file in "$root"/proc/[0-9]*/fd/*; do
        pid=${file%/fd/*} pid=${pid##*/}
        if [[ $pid == "$last" || ! $file -ef $root$lock ]] || ! grep -q '^lock:' "$root/proc/$pid/fdinfo/${file##*/}" 2>/dev/null; then continue; fi
        last=$pid
        # Whoever runs a program can give it any name.
        name=$(tr -d '[:cntrl:]' 2>/dev/null < "$root/proc/$pid/comm") || name=
        if ((${#found[@]} == 3)); then more=' and others'; break; fi
        found+=("${name:-a program} (pid $pid, user $(owner_of "$pid"))")
    done
    if ((${#found[@]})); then
        printf ' by %s' "${found[0]}"
        if ((${#found[@]} > 1)); then printf ', %s' "${found[@]:1}"; fi
        printf '%s' "$more"
    fi
}
# Takes the lock, which this process has until it ends. A session shares it for as long as it runs (sugarplum-session.sh), so
# there is none now and none can start, and neither can another one of these. Sessions of a launcher that did not know the lock
# are what session_pid is still for. Any user can open the file and so lock it too, which keeps this from running for as long as
# they like. That is accepted: it does no more harm than staying logged in. But then root is told who it is.
take_lock() {
    local path=$root$lock
    if [[ ! -e $path && ! -L $path ]]; then (set -o noclobber; : > "$path") 2>/dev/null || true; fi
    [[ -f $path && ! -L $path ]] || die "$path is not a file"
    exec 8< "$path"
    flock -n 8 || fail "$is_locked" "$path is locked$(lock_holders). A Sugarplum session and another install.sh do that while they run. Nothing was changed"
    # An uninstall can have removed the file after it was opened here. Then a lock on it keeps nobody out.
    [[ $(stat -L -c %i /dev/fd/8) == "$(stat -c %i "$path" 2>/dev/null)" ]] || fail "$is_locked" 'Sugarplum was being removed. Nothing was changed. Run this again'
    own_file 0644 "$path"
}

# Sets reader, which as_owner puts in front of a command, for the source PATH: whose rights a program needs to read it. That is
# the first owner on the way there who is not root, since they decide what is found from there on. If all of the way is root's,
# or this is not root, nothing changes.
set_reader() { # PATH
    local user group
    reader=()
    if ((EUID)); then return 0; fi
    user=$(python3 -I - "$1" <<'PY'
import os, sys
path = sys.argv[1]
here, ahead, links = "/", path.split("/")[::-1], 0
while ahead:
    name = ahead.pop()
    if name in ("", "."):
        continue
    if name == "..":
        here = os.path.dirname(here)
        continue
    here = os.path.join(here, name)
    try:
        status = os.lstat(here)
        target = os.readlink(here) if os.path.islink(here) else None
    except OSError as error:
        sys.exit(f"install.sh: {error}")
    if status.st_uid:
        print(status.st_uid)
        sys.exit()
    if target is not None:
        links += 1
        if links > 40:
            sys.exit(f"install.sh: {path} has too many links")
        here = "/" if target.startswith("/") else os.path.dirname(here)
        ahead += target.split("/")[::-1]
print(0)
PY
    ) || return 1
    if [[ $user == 0 ]]; then return 0; fi
    # Not the group of the file, which its owner need not be in.
    group=$(id -g -- "+$user" 2>/dev/null) || group=65534
    reader=(setpriv --reuid "$user" --regid "$group" --clear-groups --no-new-privs --)
}
# That user can take such a program over. So it gets neither the lock nor a file that root has opened to write, and what it says
# is not relied on.
as_owner() { "${reader[@]}" "$@" 8<&-; }

# tree list ROOT NAME...   prints a line for every file, folder and link in ROOT/NAME, with its content's hash and the mode and
#                          owner that it will have. With --installed, those that it has
# tree check ROOT NAME...  only looks. Both fail for what must not be installed. With --no-links, that is every link
# tree modes ROOT          sets the modes and the owner of all in there, and of ROOT last, as nobody else can enter it until then
tree() {
    ${tree_as:-} python3 -I - "$@" "--owner=$EUID" <<'PY'
import hashlib, os, stat, sys
command, *arguments = sys.argv[1:]
options = {a for a in arguments if a.startswith("--")}
top, *names = [a for a in arguments if a not in options]
# Not whose rights this has.
owner = next(int(o.partition("=")[2]) for o in options if o.startswith("--owner="))

def walk(path):
    yield path
    if stat.S_ISDIR(os.lstat(path).st_mode):
        with os.scandir(path) as entries:
            for name in sorted(entry.name for entry in entries):
                yield from walk(os.path.join(path, name))

def wanted_mode(status):
    return 0o755 if stat.S_ISDIR(status.st_mode) or status.st_mode & 0o100 else 0o644

def content(path):
    digest = hashlib.sha256()
    with open(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
        while block := stream.read(1 << 20):
            digest.update(block)
    return digest.hexdigest()

def refuse(path, why):
    sys.exit(f"install.sh: {path} {why}: refusing to install it")

sys.excepthook = lambda kind, error, trace: sys.stderr.write(f"install.sh: {error}\n")

if command == "modes":
    for path in reversed(list(walk(top))):
        status = os.lstat(path)
        os.chown(path, owner, -1 if owner else 0, follow_symlinks=False)
        if not stat.S_ISLNK(status.st_mode):
            os.chmod(path, wanted_mode(status))
    sys.exit()

for name in names:
    tree = os.path.normpath(os.path.join(os.path.realpath(top), name))
    if command == "list" and "--installed" not in options:
        tree = os.path.realpath(tree)
    try:
        os.lstat(tree)
    except FileNotFoundError:
        sys.exit(f"install.sh: {os.path.join(top, name)} is missing")
    for path in walk(tree):
        status = os.lstat(path)
        shown = os.path.normpath(os.path.join(name, os.path.relpath(path, tree)))
        mode, user = wanted_mode(status), owner
        if "--installed" in options:
            mode, user = stat.S_IMODE(status.st_mode), status.st_uid
        if stat.S_ISLNK(status.st_mode):
            target = os.readlink(path)
            inside = os.path.realpath(path) + "/"
            if "--no-links" in options:
                refuse(path, "is a link")
            if target.startswith("/") or not inside.startswith(tree + "/") or not (os.path.normpath(os.path.join(os.path.dirname(path), target)) + "/").startswith(tree + "/"):
                refuse(path, "is a link that leads out of its tree")
            line = ["link", target]
        elif stat.S_ISDIR(status.st_mode):
            line = ["folder", oct(mode), str(user)]
        elif stat.S_ISREG(status.st_mode):
            line = ["file", oct(mode), str(user), content(path) if command == "list" else ""]
        else:
            refuse(path, "is neither a file nor a folder")
        if command == "list":
            print(repr(shown), *line)
PY
}
tree_of_owner() { local tree_as=as_owner; tree "$@"; }

# A folder of ours, which nobody but root may be able to change, or what is put in there would not be safe.
make_folder() { # PATH
    local path=$root$1 owner mode
    if [[ -L $path || ( -e $path && ! -d $path ) ]]; then die "$path is not a folder"; fi
    if [[ ! -d $path ]]; then mkdir -p "$path"; fi
    read -r owner mode < <(stat -c '%u %a' "$path")
    if ((owner != EUID || (8#$mode & 8#022) != 0)); then die "$path can be changed by others than root (owner $owner, mode $mode)"; fi
}
new_folder() { # PATH: sets new, a folder beside PATH for what will take its place
    new=$(mktemp -d "$root$1.new-XXXXXX")
    scratch+=("$new")
}
# Copies NAME... in SOURCE to FOLDER, which is there already and keeps its mode, so that nobody else can enter it. tar lets no name
# or link in what it is sent lead out of FOLDER.
copy() { # SOURCE FOLDER [-h] NAME...: -h follows the links that are named, and all others in there
    as_owner tar -c -f - --sparse -C "$1" "${@:3}" | tar -x -f - --no-same-owner --no-same-permissions --no-overwrite-dir -C "$2" ||
        die "could not copy $1"
}
put_in_place() { # NEW PATH
    tree modes "$1"
    # After a power loss there must not be a folder with its new name and empty files, nor may the old one be gone by then.
    sync -f "$1"
    refuse_session "$2 stays as it was"
    exchange "$1" "$2"
    # What was there before, if anything.
    rm -rf -- "$1"
    echo "installed $2"
}
exchange() { # FOLDER PATH: what is at PATH, if anything, is FOLDER then
    if [[ -e $root$2 ]]; then mv --exchange -T -- "$1" "$root$2"; else mv -T -- "$1" "$root$2"; fi && sync -f "$root${2%/*}"
}

# The payload, the image that is made from it, and the switch to that. The image comes first, from the new payload beside its place:
# then only renames are left, which take no time.
install_payload() { # SOURCE
    local new='' file want have from=$root$payload id repair=
    step payload
    set_reader "$1" || die "cannot read $1"
    for file in "${payload_files[@]}"; do as_owner test -s "$1/$file" || die "$1/$file is missing: that is not our payload"; done
    want=$(tree_of_owner list --no-links "$1" . | without_own)
    have=$(tree list --installed "$from" . 2>/dev/null | without_own) || have=
    if [[ $want != "$have" ]]; then
        if [[ $(without_modes <<< "$want") == "$(without_modes <<< "$have")" ]]; then repair=1; fi
        new_payload "$1"
        from=$new
    fi
    # Root runs this copy, which nobody else can change.
    id=$(python3 -I "$from/runtime/image.py" id --payload "$from" --apple "$root$apple") && [[ $id =~ ^[0-9a-f]{16}$ ]] ||
        die 'cannot say which image this gives. Nothing but the files of Apple was changed'
    if [[ $(image_in_use) != "$id" ]]; then refuse_darling 'The payload and the image stay as they were'; fi
    step image
    make_image "$from" "$id"
    step switch
    if [[ -z $new && $(image_of_payload "$root$payload") == "$id" ]]; then
        echo "unchanged $payload"
        if [[ $(image_in_use) == "$id" ]]; then
            echo "unchanged $current"
            mark_payload
            return 0
        fi
    else
        # The same files, but Apple's are others. The payload has to name the new image, and is replaced as a whole for that: by a copy of
        # the installed one, which the ID and the image were made from. The given one can have changed since.
        if [[ -z $new ]]; then
            set_reader "$from" || die "cannot read $payload"
            new_payload "$from"
        fi
    fi
    switch_image "$id" "$new" "$repair"
    if [[ -z $new ]]; then mark_payload; fi
}
# For a list of tree: without our own files in an installed payload, and without the modes.
without_own() { sed -E "/^'(image-id|development)['\/]/d"; }
without_modes() { sed -E 's/ 0o[0-7]+ [0-9]+//'; }
new_payload() { # SOURCE: sets new
    need_space "$(size_of "$1")" 'Our files'
    new_folder "$payload"
    # Not even for a moment: settle() takes a payload with an image-id for complete.
    copy "$1" "$new" --anchored --exclude=./image-id --exclude=./development .
    tree check --no-links "$new" .
}
# Has the installed payload say how it is installed now, in one step. What it says is no other version, so nothing else changes.
mark_payload() {
    local file=$root$payload/development new
    if [[ -z $development ]]; then
        if [[ ! -e $file && ! -L $file ]]; then return 0; fi
        rm -rf -- "$file"
        echo "removed $payload/development"
    else
        if [[ -f $file && ! -L $file && $(tr -d '\0' < "$file") == "$development" ]]; then
            own_file 0644 "$file"
            return 0
        fi
        # Not in the payload, where a run that is cut short would leave a file that is not ours.
        new=$(mktemp "$root$mark.new-XXXXXX")
        scratch+=("$new")
        echo "$development" > "$new"
        own_file 0644 "$new"
        if [[ -d $file && ! -L $file ]]; then rm -rf -- "$file"; fi
        mv -fT -- "$new" "$file"
        echo "installed $payload/development"
    fi
    sync -f "$root$payload"
}

# The ID of an image, or nothing if it is none of ours. It is at the start of image.json, which has 20 MB.
id_of_image() { # IMAGE
    head -c 100 "$1/image.json" 2>/dev/null | sed -nE '1s/^\{"format": 1, "id": "([0-9a-f]{16})".*/\1/p' || true
}
image_of_link() { if [[ -L $root$1 ]]; then id_of_image "$root$1"; fi; } # PATH
image_in_use() { image_of_link "$current"; }
image_of_payload() { head -c 17 "$1/image-id" 2>/dev/null | sed -nE '1s/^([0-9a-f]{16})$/\1/p' || true; } # FOLDER
make_image() { # PAYLOAD ID
    local image=$root$images/$2 new base differences in_place=
    make_folder "$images"
    if [[ -e $image || -L $image ]]; then
        [[ -d $image && ! -L $image ]] || die "$images/$2 is there, but is not a folder"
        if [[ $image -ef $root$current ]]; then in_place=1; fi
        differences='image.json is not the one of this image'
        # The one in use is not read each time, as that takes a while.
        if [[ $(id_of_image "$image") == "$2" ]] && { [[ -n $in_place && -z $with_repair ]] || differences=$(python3 -I "$1/runtime/image.py" verify "$image" 2>&1); }; then
            echo "unchanged $images/$2"
            return 0
        fi
        echo "$images/$2 is damaged, and is made again:"
        head -n 5 <<< "$differences"
        if [[ -n $in_place ]]; then
            # It stays until there is a whole one.
            refuse_darling 'The image stays as it was'
        else
            # Under a name that the next run removes, if this one is cut short.
            new_folder "$images/$2"
            mv -T -- "$image" "$new/damaged"
            rm -rf -- "$new"
        fi
    fi
    new_folder "$images/$2"
    base=()
    if [[ -n $(image_in_use) ]]; then
        base=(--previous "$(realpath -- "$root$current")")
    elif [[ -L $root$current ]]; then
        echo "WARNING: cannot read the image that $current leads to. The new one takes nothing from it"
    fi
    # The first one has everything anew, and a repair may have to unpack everything too. Darling's archive has a fifth of its files' size.
    if [[ -n $in_place ]] || ((!${#base[@]})); then
        reader=()
        need_space "$(($(size_of "$1/darling/darling.tar.zst") * 6 + $(size_of "$root$apple"/{ui,opencl,core,finder-icons})))" 'The system image'
    fi
    python3 -I "$1/runtime/image.py" build --payload "$1" --apple "$root$apple" --out "$new" "${base[@]}" || die 'could not make the image'
    # Darling sets the prefixes up again on it, as after a switch (look_newer).
    if [[ -n $in_place ]]; then touch -- "$new/libexec/darling"; fi
    # Nobody but root can enter it before it is in use (settle).
    sync -f "$new"
    if [[ -n $in_place ]]; then
        # Its name and all links to it stay. So there is only this one step, and the payloads and `previous` have no part in it.
        refuse_session 'The image stays as it was'
        close_image 'The image stays as it was'
        exchange "$new" "$images/$2"
        settle
        switching=
        rm -rf -- "$new"
        echo "repaired $images/$2"
        return 0
    fi
    mv -T -- "$new" "$image"
    sync -f "$root$images"
    echo "installed $images/$2"
}
# Keeps everybody but root out of the image in use, and looks for a Darling once more: one that was started since this looked first would
# go on with the old image. After this none can be started, but by root and by who has a folder in the image open. The end of
# this opens the image that is in use then, also if it fails here (cleanup).
close_image() { # WHAT-NOW
    local image
    switching=1
    image=$(realpath -e -- "$root$current" 2>/dev/null) || image=
    if [[ $image == "$root$images"/* ]]; then
        chmod 0700 -- "$image"
        # /proc can take a moment to show a program that is being started.
        sleep .2
    fi
    refuse_darling "$1"
}
switch_image() { # ID NEW-PAYLOAD REPAIR: no new payload if the installed one is that of the image. REPAIR if only modes are others
    local old keep=
    old=$(image_in_use)
    if [[ -e $root$current && ! -L $root$current ]]; then die "$current is not a link"; fi
    if [[ -n $2 ]]; then
        if [[ -n $development ]]; then echo "$development" > "$2/development"; fi
        tree modes "$2"
        # Last, as settle() takes a payload that has one for complete.
        echo "$1" > "$2/image-id"
        sync -f "$2"
    fi
    if [[ -n $old && $(image_of_payload "$root$payload") == "$old" ]]; then keep=1; fi
    # That is no other version, so the one before stays.
    if [[ $old == "$1" && -n $3 ]]; then keep=; fi
    if [[ $old != "$1" ]]; then look_newer "$1"; fi
    refuse_session "$payload stays as it was"
    switching=1
    if [[ $old != "$1" ]]; then close_image "$payload stays as it was"; fi
    if [[ -n $2 ]]; then
        exchange "$2" "$payload"
        echo "installed $payload"
    fi
    # In this order, by which settle() can tell how far it came.
    if [[ -n $keep ]]; then put_link "images/$old" "$previous"; fi
    if [[ $old != "$1" ]]; then
        put_link "images/$1" "$current"
        sync -f "$root${current%/*}"
        echo "installed $current -> images/$1"
    else
        echo "unchanged $current"
    fi
    if [[ -n $keep ]]; then exchange "$2" "$previous_payload"; fi
    settle
    switching=
    if [[ -n $2 ]]; then rm -rf -- "$2"; fi
}
# Darling sets a prefix up again if a folder in the top levels of the image is newer than its last boot. The image can be an old one
# that is used again.
look_newer() { touch -- "$root$images/$1/libexec/darling"; } # ID

# Puts everything where it belongs, whatever a run that was cut short has left, and closes the images that are not in use. Each payload
# names its image. This is what there can be, where * is a payload beside its place (payload.new-XXXXXX):
#   current  previous  payload  payload.previous  *
#   old      older     new      older             old    an install before it changed a link: back to the old version
#   old      old       new      older             old    an install between the two links: on to the new one
#   new      old       new      older             old    an install after them: only the payload before is not in its place
#   now      before    before   now                      a rollback before it changed the links, which it does in one step: back
# If the image stays the same, `new` and `old` are the same in there, and a rollback is one step. Then it is the third line, or, before
# `previous` is changed, all is in its place: the new version is in use, and the one before it is still the older one. That is also so if
# `older` and `old` are the same image: nothing says then which of the two payloads was in use last.
# It uses no `set -e`, since cleanup calls it where that has no effect.
settle() {
    local now before given old from image mode changed=
    now=$(image_in_use) before=$(image_of_link "$previous") given=$(image_of_payload "$root$payload")
    if [[ -n $now && $given != "$now" ]]; then
        if [[ -n $given && $before == "$now" && $(id_of_image "$root$images/$given") == "$given" ]]; then
            refuse_darling 'An update that was cut short has to be completed'
            put_link "images/$given" "$current" && sync -f "$root${current%/*}" || return 1
            if from=$(find_payload "$now"); then exchange "$from" "$previous_payload" || return 1; fi
            now=$given
        elif from=$(find_payload "$now") || { [[ -n $given && $given == "$before" ]] && from=$(find_payload "$now" "$root$previous_payload"); }; then
            refuse_darling 'An update that was cut short has to be undone'
            exchange "$from" "$payload" || return 1
        fi
    fi
    old=$(image_of_payload "$root$previous_payload")
    if [[ -n $before && $before != "$old" ]] && from=$(find_payload "$before"); then
        exchange "$from" "$previous_payload" || return 1
        old=$before
    fi
    if [[ -n $old && $(id_of_image "$root$images/$old") == "$old" ]]; then
        if [[ $before != "$old" ]]; then put_link "images/$old" "$previous" || return 1; fi
    else
        # Installations from before there was a payload.previous have such a link too.
        if [[ -L $root$previous ]]; then rm -f -- "$root$previous" || return 1; fi
        rm -rf -- "$root$previous_payload" || return 1
    fi
    for image in "$root$images"/*; do
        [[ ${image##*/} =~ ^[0-9a-f]{16}$ && -d $image && ! -L $image ]] || continue
        mode=700
        if [[ $image -ef $root$current ]]; then mode=755; fi
        if [[ $(stat -c %a "$image") == "$mode" ]]; then continue; fi
        # It would lose its files. The next run does it.
        if [[ $mode == 700 ]] && darling_pid > /dev/null; then continue; fi
        chmod "0$mode" -- "$image" || return 1
        changed=1
    done
    # After a power loss the image in use would still be closed, and no session could start.
    if [[ -n $changed ]]; then sync -f "$root$images" || return 1; fi
}
# The payload of an image, if there is one beside its place or among PATH.
find_payload() { # ID [PATH...]
    local path
    for path in "$root$payload".new-?????? "${@:2}"; do
        if [[ -d $path && ! -L $path && $(image_of_payload "$path") == "$1" ]]; then echo "$path"; return 0; fi
    done
    return 1
}

roll_back() {
    local now id differences file
    now=$(image_in_use) id=$(image_of_link "$previous")
    [[ -n $id ]] || fail "$no_previous" 'there is no version before this one'
    [[ -n $now && $(image_of_payload "$root$payload") == "$now" ]] || die 'the installed files are not those of the image in use. Install Sugarplum again'
    if [[ $id != "$now" ]]; then refuse_darling 'This version stays'; fi
    step verify
    for file in "${payload_files[@]}"; do
        [[ -s $root$previous_payload/$file ]] || fail "$is_damaged" "the version before is damaged: $previous_payload/$file is missing. This one stays"
    done
    # With its own image.py, which knows how it was made. An image that is in use stays so, whatever is in it.
    if [[ $id != "$now" ]] && ! differences=$(python3 -I "$root$previous_payload/runtime/image.py" verify "$root$images/$id" 2>&1); then
        head -n 5 <<< "$differences"
        fail "$is_damaged" "the version before is damaged: see the files of $images/$id above. This one stays"
    fi
    step switch
    refuse_session 'This version stays'
    if [[ $id != "$now" ]]; then
        look_newer "$id"
        close_image 'This version stays'
    fi
    exchange "$root$previous_payload" "$payload"
    echo "installed $payload"
    if [[ $id != "$now" ]]; then
        # Both links at once.
        mv --exchange -T -- "$root$current" "$root$previous"
        sync -f "$root${current%/*}"
        echo "installed $current -> images/$id"
    else
        echo "unchanged $current"
    fi
    settle
    switching=
}
put_link() { # TARGET PATH
    local new=$root$2.new-switch
    ln -sfn -- "$1" "$new"
    mv -fT -- "$new" "$root$2"
}
# Removes our images but for those that the links KEEP lead to. Without a KEEP it is each one that has the name of an image, else only
# those that are whole enough to say that they are ours.
remove_images() { # KEEP...
    local image link
    # One of a Darling that is not in use any more. The next run removes it.
    if darling_pid > /dev/null; then
        if ((!$#)); then refuse_darling 'Some of Sugarplum is removed already. Then run this again'; fi
        return 0
    fi
    for image in "$root$images"/*; do
        [[ ${image##*/} =~ ^[0-9a-f]{16}$ ]] || continue
        if (($#)); then [[ -d $image && ! -L $image && $(id_of_image "$image") == "${image##*/}" ]] || continue; fi
        for link in "$@"; do
            if [[ $image -ef $link ]]; then continue 2; fi
        done
        # Under another name first: if this is cut short, there must be no half image under its own, and the next run removes the rest.
        mv -T -- "$image" "$image.new-remove"
        rm -rf -- "$image.new-remove"
        echo "removed $images/${image##*/}"
    done
}

# The size and the UUID of a shared cache.
id_of_cache() { # FILE
    [[ -f $1 ]] || return 1
    echo "$(stat -L -c %s "$1") $(od -An -tx1 -j88 -N16 "$1" | tr -d ' \n')"
}
install_apple() { # SOURCE
    local new name want have installed=$root$apple have_cache=0 sources
    step apple
    if [[ -z $1 ]]; then
        if [[ ! -L $installed/$cache && $(id_of_cache "$installed/$cache") == "$cache_id" ]] && tree check "$installed" "${apple_trees[@]}" &&
            tree check --no-links "$installed" "${apple_signatures[@]}" "${apple_daemons[@]}"; then return 0; fi
        die "the files of Big Sur 20G1443 are not all in $apple. Say where they are with --apple"
    fi
    set_reader "$1" || die "cannot read $1"
    want=$(tree_of_owner list "$1" "${apple_trees[@]}" "${apple_signatures[@]}" "${apple_daemons[@]}")
    # The 2.4 GB of the cache are neither copied again nor read. Only root can write the installed one, and it got there by a
    # rename after its copy was complete, so its size and UUID are enough to say that it is this one.
    if [[ ! -L $installed/$cache && $(id_of_cache "$installed/$cache") == "$cache_id" ]]; then have_cache=1; fi
    have=$(tree list --installed "$installed" "${apple_trees[@]}" "${apple_signatures[@]}" "${apple_daemons[@]}" 2>/dev/null) || have=
    if ((have_cache)) && [[ $want == "$have" ]]; then
        echo "unchanged $apple"
        return 0
    fi
    sources=("${apple_trees[@]/#/$1/}")
    if ((!have_cache)); then sources+=("$1/$cache"); fi
    need_space "$(size_of "${sources[@]}")" "Apple's files"
    new_folder "$apple"
    mkdir "$new"/{dyld,apps,daemons}
    for name in "${apple_trees[@]}"; do
        mkdir "$new/$name"
        copy "$1/$name" "$new/$name" .
    done
    copy "$1" "$new" -h "${apple_signatures[@]}"
    for name in "${apple_signatures[@]}"; do
        [[ ! -L $new/$name && $(head -c 66 "$new/$name") =~ ^[0-9a-f]{64}$ ]] || die "$1/$name is not the signature of a tree"
    done
    copy "$1" "$new" "${apple_daemons[@]}"
    if ((have_cache)); then
        # Both names are root's.
        ln -- "$installed/$cache" "$new/$cache"
    else
        as_owner test -f "$1/$cache" || die "$1/$cache is missing"
        copy "$1" "$new" -h "$cache"
        [[ ! -L $new/$cache && $(id_of_cache "$new/$cache") == "$cache_id" ]] || die "$1/$cache is not the shared cache of Big Sur 20G1443"
    fi
    tree check "$new" "${apple_trees[@]}"
    tree check --no-links "$new" "${apple_signatures[@]}" "${apple_daemons[@]}" "$cache"
    put_in_place "$new" "$apple"
}

# The key goes neither to the output nor to another program's arguments. As the installed file is for everybody to read, it is
# made sure that it is a key and not some other file that only root can read.
install_key() { # FILE
    local new
    step key
    if [[ -z $1 ]]; then
        if [[ ! -L $root$key ]] && is_key "$root$key"; then return 0; fi
        fail "$bad_key" "there is no DSMOS key in $key. Give one with --key"
    fi
    new=$(mktemp "$root$key.new-XXXXXX")
    scratch+=("$new")
    set_reader "$1" || fail "$bad_key" "cannot read the key in $1, which has to be a file"
    as_owner dd if="$1" bs=128 count=1 iflag=nofollow,nonblock status=none | cat > "$new" || fail "$bad_key" "cannot read the key in $1, which has to be a file"
    is_key "$new" || fail "$bad_key" "$1 is not a DSMOS key, which has 64 characters"
    if [[ -f $root$key && ! -L $root$key ]] && cmp -s "$new" "$root$key"; then
        own_file 0644 "$root$key"
        echo "unchanged $key"
        return 0
    fi
    own_file 0644 "$new"
    mv -fT -- "$new" "$root$key"
    echo "installed $key"
}
is_key() { # FILE
    local size content
    size=$(stat -c %s "$1" 2>/dev/null) && [[ -f $1 && ( $size == 64 || $size == 65 ) ]] || return 1
    content=$(LC_ALL=C tr -d '\0' < "$1")
    [[ ${#content} == 64 && $content != *[^[:print:]]* ]]
}
own_file() { # MODE FILE
    if ((EUID == 0)); then chown root:root "$2"; fi
    chmod "$1" "$2"
}
# From the installed payload. A file that is the same keeps its time, or SDDM would look as if it had not read its setting.
install_file() { # MODE NAME PATH
    local from=$root$payload/runtime/session/$2 to=$root$3 new
    mkdir -p "${to%/*}"
    if [[ -f $to && ! -L $to ]] && cmp -s "$from" "$to"; then
        own_file "$1" "$to"
        echo "unchanged $3"
        return 0
    fi
    new=$(mktemp "$to.new-XXXXXX")
    scratch+=("$new")
    cat "$from" > "$new"
    own_file "$1" "$new"
    mv -fT -- "$new" "$to"
    echo "installed $3"
}

# True if the running SDDM started before our setting was written.
restart_needed() {
    local pid started
    [[ -e $root$sddm ]] || return 1
    pid=$(pgrep -xo sddm) || return 1
    started=$(date -d "$(ps -o lstart= -p "$pid")" +%s) || return 1
    ((started < $(stat -c %Y "$root$sddm")))
}

install_session() {
    step session
    install_file 0755 sugarplum-session.sh "$launcher"
    install_file 0644 sddm/sugarplum.desktop "$desktop"
    install_file 0644 sddm/sugarplum-sddm.conf "$sddm"
    if restart_needed; then echo 'NOTE: SDDM must be restarted to read ReuseSession=false (this ends graphical sessions)'; fi
}

main() {
    local command=${1:-} from_payload='' from_apple='' from_key='' with_development='' rooted=0 folder path left=''
    (($#)) || usage
    shift
    while (($#)); do
        if [[ $1 == --progress ]]; then
            progress=1
            shift
            continue
        fi
        if [[ $1 == --repair ]]; then
            [[ $command == install ]] || usage
            with_repair=1
            shift
            continue
        fi
        if [[ $1 == --development ]]; then
            [[ $command == install ]] || usage
            with_development=1
            shift
            continue
        fi
        (($# >= 2)) || usage
        path=$2
        [[ $path == /* ]] || path=$PWD/$path
        case $1 in
            --payload) from_payload=$path ;;
            --apple) from_apple=$path ;;
            --key) from_key=$path ;;
            --root) root=$(realpath -- "$path"); root=${root%/} rooted=1 ;;
            *) usage ;;
        esac
        shift 2
    done
    if [[ $command == restart-needed ]]; then restart_needed; return; fi
    # Without root, the programs of other users have no name in /proc, and in-use would say that there are none.
    [[ $rooted == 1 || $EUID == 0 ]] || die 'has to be run as root'
    if [[ $command == in-use ]]; then in_use; return; fi
    trap cleanup EXIT
    trap 'fail 143 "stopped by a signal"' TERM HUP
    trap 'fail 130 "stopped by a signal"' INT
    case $command in
        install)
            [[ -n $from_payload ]] || usage
            if [[ -n $with_development ]]; then development=$(on_one_line "$from_payload"); fi
            step check
            refuse_session 'Nothing was changed'
            make_folder /opt/sugarplum
            take_lock
            make_folder "${apple%/*}"
            make_folder "${key%/*}"
            settle
            remove_leftovers
            install_apple "$from_apple"
            install_key "$from_key"
            install_payload "$from_payload"
            install_session
            step clean
            remove_images "$root$current" "$root$previous" ;;
        rollback)
            step check
            refuse_session 'Nothing was changed'
            [[ -d $root/opt/sugarplum ]] || fail "$no_previous" 'Sugarplum is not installed'
            make_folder /opt/sugarplum
            take_lock
            settle
            remove_leftovers
            roll_back
            install_session ;;
        uninstall)
            step check
            refuse_session 'Nothing was changed'
            refuse_darling 'Nothing was changed'
            make_folder /opt/sugarplum
            take_lock
            close_image 'Nothing was changed'
            step remove
            switching=
            rm -f -- "$root$launcher" "$root$desktop" "$root$sddm" "$root$key"
            # For a link this is the link.
            rm -rf -- "$root$current" "$root$previous" "$root$payload" "$root$previous_payload" "$root$apple" "$root$staging"
            remove_images
            remove_leftovers
            for folder in "$images" "${apple%/*}" "${key%/*}" /opt/sugarplum; do
                # The lock last, as from then on an install or a login can start.
                if [[ $folder == /opt/sugarplum ]]; then rm -f -- "$root$lock"; fi
                if [[ -d $root$folder ]]; then rmdir --ignore-fail-on-non-empty -- "$root$folder"; fi
            done
            echo "removed $launcher $desktop $sddm $key $payload $apple $current and our images. The users' files, with their prefixes, are still there"
            if [[ -d $root/opt/sugarplum ]]; then left=$(cd "$root/opt/sugarplum" && find . -mindepth 1 \( ! -type d -o -empty \) -printf '%P\n' | awk 'NR <= 5' | paste -sd' ' -); fi
            if [[ -n $left ]]; then echo "NOTE: /opt/sugarplum stays, because there is something in it that is not Sugarplum's: ${left//[[:cntrl:]]/?}"; fi ;;
        tidy)
            refuse_session 'Nothing was changed'
            [[ -d $root/opt/sugarplum ]] || return 0
            make_folder /opt/sugarplum
            take_lock
            settle
            remove_leftovers
            remove_images "$root$current" "$root$previous" ;;
        *) usage ;;
    esac
}
main "$@"
exit
