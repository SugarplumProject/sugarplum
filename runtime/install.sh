#!/usr/bin/env bash
# Installs Sugarplum for everybody on this machine, goes back to the version before, or removes it again. Run it as root:
#   install.sh install --payload DIR [--apple DIR] [--key FILE] [--repair] [--development] [--name NAME] [--temporary]
#                      puts our files, Apple's files and the DSMOS key where paths.sh says, makes the system image from them and
#                      switches to it, and installs the login session: the launcher, its entry in SDDM's list and an SDDM setting.
#                      DIR and FILE are laid out as paths.sh describes them. Without --apple or --key, those that are installed stay.
#                      With --repair it also reads the image in use, and makes it again if a file in it was damaged.
#                      With --development the installed version says that it is a development version from DIR (`development` in paths.sh).
#                      With --name the version has that name, and another name is always another version. NAME has up to 100 letters,
#                      digits and ._/+- and starts with a letter or digit. It is not 12 hex digits, which are an ID.
#                      With --temporary, `back` goes to the version that was in use before, and no rollback goes to this one
#   install.sh rollback
#                      switches to the version that was in use before the last install or switch, and keeps the one of now. So a second
#                      one comes back
#   install.sh switch NAME|ID
#                      switches to an installed version, which is the newest one of that name. Nothing is copied or built
#   install.sh back
#                      goes back from a temporary version to the one that was chosen. If none is in use, it changes nothing
#   install.sh remove NAME|ID
#                      removes the version with that ID, or all of that name, with their images if no other version has them
#   install.sh uninstall
#                      removes all of that, also what a run or a setup that was cut short has left and images that are damaged. Then
#                      nothing of ours is there any more, or it fails. What the users have in their homes, their prefixes too, stays, and
#                      so does a file in /opt/sugarplum that is not ours, which it names
#   install.sh tidy
#                      only removes what a run that was cut short has left, after it completed that one or took it back, and the
#                      versions and images that an install would not keep. So there is as much space as there can be
#   install.sh in-use
#                      says who keeps the others from running, and changes nothing. A line for the first session and one for the first
#                      Darling that it finds, with tabs between: `session PID USER` and `darling PID USER PREFIX` (the prefix can be empty).
#                      Exits with 0 if there is neither, else with 3 or 4 as below
#   install.sh restart-needed
#                      succeeds if SDDM has not read our setting yet, which needs a restart. This one needs no root
# With --root DIR it works in DIR instead of /, for a package. Then it needs no root, and the files belong to whoever runs it.
# With --progress it prints `step NAME` before each step: check, apple, key, payload, image, switch, session, clean; for rollback and
# switch check, verify, switch, session; for back check, switch, session; for uninstall and remove check, remove. All other lines are for people, and can change.
# If it fails, the last line on stderr says why, and the exit code is one of these:
#   2 wrong arguments     3 somebody has a session     4 a Darling runs, and the image would be another one, be repaired or go
#   5 the lock is taken, but there is no session that it can see. It says by whom     6 there is no version before
#   7 the disk is full, or would be     8 the key is missing or does not look like one     9 the version to switch to is damaged
#   10 there is no such version     11 the version cannot be removed, because it is in use or chosen
#   130, 143 a signal     1 everything else
# It cannot say whether a key is the right one: the program that calls it does that first.
#
# It refuses while any user has a session, and nobody can log in to one while it runs (take_lock). It can run again at any time:
# what is already as it should be stays untouched, and the rest is made beside its place and then put there in one step. So a run
# that is cut short leaves the old files or the new ones, never half of them.
# An image is images/ID (image.py), and `current` is a link to the one in use. An image is never changed: an update makes a new one, in
# which what is the same is hard links into the old one. A damaged one is made again as a whole, beside its place, and takes only files
# from the damaged one that are still right.
# A version is versions/ID, a whole payload, where ID is random. image-id in there says which image it belongs to, and is written last, so
# a version that has one is complete. Its time is when the version was installed, and that of the folder when it was last switched to.
# `name` has its name, if it has one. Nobody ever changes a file of a version, so files that are the same are one file in all of them.
# The links, all relative, say which version is what:
#   payload            the one in use. This link decides
#   payload.previous   the one before, for a rollback. Without its image it is none, and the link goes
#   chosen             only while a temporary version is in use: the one to go back to. Every install, switch and rollback that is not
#                      temporary does that first, so a temporary version is never the one before
#   payload.before     only within a switch: the one that was in use
# `current` and `previous` lead to the images of the first two, and only follow them. That can be the same image, since not every file of
# a payload is in the image.
# An install keeps the first three, and of the others the newest of each name, up to kept_versions of them (remove_versions).
# `development` in a version says how it was last installed, and goes with it in a rollback. It is no part of the version: one
# that is only installed in another way than before gets or loses the file, and the version before stays. A given payload can have these
# files, as a copy of an installed one has. They are not taken from there.
# Only the image in use can be entered by others than root (0755). The others have a setuid launcher too, so their top folder is 0700.
# No mode of a file in an image is ever changed, since the file can be in several.
# A switch is several renames. First a link says which version was in use, then the link `payload` changes, and settle() does the rest. A
# session starts only if `current` is the image of `payload` (prepare.sh). All that a Darling uses without a session is in its image, so it
# only matters if that changes. If a run is cut short in between, the next one begins with settle(), which completes the switch.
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
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

payload=/opt/sugarplum/payload
versions=/opt/sugarplum/versions
previous_payload=/opt/sugarplum/payload.previous
payload_before=/opt/sugarplum/payload.before
chosen=/opt/sugarplum/chosen
# `development` beside its place in the payload, for the name that a new one has first.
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
    daemons/{CVMServer,CVMCompiler,com.apple.{cvmsServ,cvmsCompAgent_x86_64,cvmsCompAgent_x86_64_1}.plist}
    daemons/{system,com.apple.iconservices{agent,d}}.sb)
# The shared cache of 20G1443: its size, and the UUID in its header.
cache=dyld/dyld_shared_cache_x86_64
cache_id='2449473536 189a6052c4843fd580ef60e6747735c8'
# Without these a payload is none.
payload_files=(runtime/{paths,prepare,desktop}.sh runtime/image.{py,manifest} runtime/session/sugarplum-session.sh
    runtime/session/sddm/sugarplum{.desktop,-sddm.conf} bin/sugarplum-windowserver bin/sugarplum-mach-relay
    bin/sugarplum-render-server darling/darling.tar.zst)
# How many named versions stay that are neither in use, chosen nor the one before.
kept_versions=8
id_pattern='^[0-9a-f]{12}$' name_pattern='^[A-Za-z0-9][A-Za-z0-9._/+-]{0,99}$'
root=
scratch=()
reader=()
progress=
with_repair=
# What `development` in the payload has to say, or nothing if there must be none.
development=
# What the version is called, or nothing if it has no name.
name=
temporary=
# The version that this run uses or copies from. It may be none of those that always stay, and must not be removed to make space.
wanted=
# Set while the image in use can be closed, or the links do not belong together.
switching=
in_session=3 has_darling=4 is_locked=5 no_previous=6 no_space=7 bad_key=8 is_damaged=9 no_version=10 is_needed=11

fail() { echo "install.sh: ${*:2}" >&2; exit "$1"; } # CODE WHY
die() { fail 1 "$@"; }
usage() {
    fail 2 'usage: install.sh install --payload DIR [--apple DIR] [--key FILE] [--repair] [--development] [--name NAME] [--temporary] | rollback | switch NAME|ID | back | remove NAME|ID | uninstall | tidy | in-use | restart-needed, each with [--root DIR] [--progress]'
}
step() { if [[ -n $progress ]]; then echo "step $1"; fi; }
cleanup() {
    local status=$? full=0
    trap '' INT TERM HUP
    # What it cannot do is up to the next run.
    if [[ -n $switching ]]; then (settle) > /dev/null 2>&1 || true; fi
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
    local free id
    free=$(free_space)
    if ((free < $1)); then
        # Those that a run could not remove at its end. A finished one of a run that was cut short is among them, and is made again.
        remove_images
        free=$(free_space)
    fi
    # While a Darling runs no image goes, and a version without its image takes next to nothing.
    if ((free < $1)) && ! darling_pid > /dev/null; then
        # The one that was switched to longest ago comes first.
        for id in $(list_versions . | tac); do
            is_spare "$id" || continue
            remove_version "$id"
            remove_images
            free=$(free_space)
            if ((free >= $1)); then break; fi
        done
    fi
    if ((free < $1)); then fail "$no_space" "$2 needs $(($1 >> 10)) MB in /opt/sugarplum, and $((free >> 10)) MB are free"; fi
}
size_of() { # PATH...: in KB, as far as its owner can read it
    { as_owner du -skcD -- "$@" 2>/dev/null || true; } | awk 'END { print $1 + 0 }'
}
# What a run that was killed left beside the places of its files.
remove_leftovers() {
    local path
    for path in "$payload" "$previous_payload" "$payload_before" "$chosen" "$mark" "$apple" "$apple/$cache" "$key" "$launcher" "$desktop" "$sddm" "$current" "$previous"; do
        rm -rf -- "$root$path".new-??????
    done
    for path in "$root$versions"/*; do
        # A link there is from convert().
        if [[ ${path##*/} =~ ^[0-9a-f]{12}\.new-[A-Za-z0-9]{6}$ || ( ${path##*/} =~ $id_pattern && -L $path ) ]]; then rm -rf -- "$path"; fi
    done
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
        if [[ $exe == "$versions"/*/bin/sugarplum-windowserver || $exe == "$payload/bin/sugarplum-windowserver" ]]; then echo "${proc##*/}"; return 0; fi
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
    if [[ -e $root$2 || -L $root$2 ]]; then mv --exchange -T -- "$1" "$root$2"; else mv -T -- "$1" "$root$2"; fi && sync -f "$root${2%/*}"
}

# The version, the image that is made from it, and the switch to that. The image comes first, from the new version beside its place:
# then only renames are left, which take no time.
install_payload() { # SOURCE
    local new='' file want have='' from='' each same='' now id='' repair='' how=''
    step payload
    set_reader "$1" || die "cannot read $1"
    for file in "${payload_files[@]}"; do as_owner test -s "$1/$file" || die "$1/$file is missing: that is not our payload"; done
    want=$(tree_of_owner list --no-links "$1" . | without_own)
    now=$(version_of "$payload")
    # An installed version with the same files: the one in use, or else the newest.
    for each in $now $(list_versions image-id); do
        if [[ $(name_of "$each") != "$name" || ( $each == "$now" && -n $have ) ]]; then continue; fi
        have=$(tree list --installed "$root$versions/$each" . 2>/dev/null | without_own) || have=-
        if [[ $have != "$want" ]]; then
            if [[ $each == "$now" && $(without_modes <<< "$have") == "$(without_modes <<< "$want")" ]]; then repair=1; fi
            continue
        fi
        if [[ -z $same ]]; then
            same=$each
            id=$(id_of_payload "$root$versions/$same")
        fi
        if [[ $(image_of_version "$each") == "$id" ]]; then from=$each; break; fi
    done
    wanted=${from:-$same}
    if [[ -z $from && -n $same ]]; then
        # The same files, but Apple's are others. That is a copy of the installed version, which the ID was made from. The given one can have
        # changed since.
        set_reader "$root$versions/$same" || die "cannot read $versions/$same"
        new_payload "$root$versions/$same"
    elif [[ -z $from ]]; then
        new_payload "$1"
        id=$(id_of_payload "$new")
    fi
    if [[ $(image_in_use) != "$id" ]]; then refuse_darling 'The version and the image in use stay as they were'; fi
    step image
    make_image "${new:-$root$versions/$from}" "$id"
    step switch
    if [[ -n $from && $from == "$now" && $(image_in_use) == "$id" ]]; then
        echo "unchanged $payload"
        echo "unchanged $current"
    else
        if [[ -n $new ]]; then finish_payload "$id"; fi
        if [[ -n $temporary ]]; then
            how=chosen
        # If only modes were others, that is no other version, and the one before stays.
        elif [[ -z $repair || $(image_in_use) != "$id" ]]; then
            how=before
        fi
        switch_to "${from:-$new_id}" "$how" "$payload stays as it was" "$new"
    fi
    # A new one says it already, and one that was there is never changed for a temporary install.
    if [[ -z $new && -z $temporary ]]; then mark_payload; fi
}
# For a list of tree: without our own files in an installed payload, and without the modes.
without_own() { sed -E "/^'(image-id|development|name)['\/]/d"; }
without_modes() { sed -E 's/ 0o[0-7]+ [0-9]+//'; }
# Root runs this copy, which nobody else can change.
id_of_payload() { # FOLDER
    local id
    id=$(python3 -I "$1/runtime/image.py" id --payload "$1" --apple "$root$apple") && [[ $id =~ ^[0-9a-f]{16}$ ]] ||
        die 'cannot say which image this gives. Nothing but the files of Apple was changed'
    echo "$id"
}
new_payload() { # SOURCE: sets new, and new_id, which is the version that it will be
    need_space "$(size_of "$1")" 'Our files'
    pick_id
    new_folder "$versions/$new_id"
    copy "$1" "$new" --anchored --exclude=./image-id --exclude=./development --exclude=./name .
    tree check --no-links "$new" .
}
pick_id() { # sets new_id
    make_folder "$versions"
    while
        new_id=$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')
        [[ -e $root$versions/$new_id || -L $root$versions/$new_id ]]
    do :; done
}
finish_payload() { # IMAGE-ID: adds what $new lacks to be a version
    local others=() each
    if [[ -n $development ]]; then echo "$development" > "$new/development"; fi
    if [[ -n $name ]]; then echo "$name" > "$new/name"; fi
    tree modes "$new"
    for each in $(version_of "$payload") $(list_versions image-id); do others+=("$root$versions/$each"); done
    share_files "$new" "${others[@]}"
    # Last, as a version that has one is complete.
    echo "$1" > "$new/image-id"
    sync -f "$new"
}
# Has each file in NEW be the one of the first VERSION that has the same there, with its mode and owner. It reads both, so a damaged file
# is never taken.
share_files() { # NEW VERSION...
    python3 -I - "$@" <<'PY'
import filecmp, os, stat, sys
new, *versions = sys.argv[1:]
own = {"image-id", "development", "name"}
spare = os.path.join(new, f".share-{os.getpid()}")

def kind(status):
    return status.st_dev, status.st_size, status.st_mode, status.st_uid, status.st_gid

for folder, _, names in os.walk(new):
    for name in names:
        path = os.path.join(folder, name)
        relative = os.path.relpath(path, new)
        status = os.lstat(path)
        if relative in own or not stat.S_ISREG(status.st_mode):
            continue
        tried = set()
        for version in versions:
            other = os.path.join(version, relative)
            try:
                found = os.lstat(other)
                if found.st_ino in tried or kind(found) != kind(status):
                    continue
                tried.add(found.st_ino)
                if filecmp.cmp(path, other, shallow=False):
                    os.link(other, spare)
                    os.replace(spare, path)
                    break
            except OSError:
                # Then it stays a file of its own.
                continue
PY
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
# These take what is not there or not complete for nothing.
image_of_payload() { head -c 17 "$1/image-id" 2>/dev/null | sed -nE '1s/^([0-9a-f]{16})$/\1/p' || true; } # FOLDER
target_of() { readlink -- "$root$1" 2>/dev/null || true; } # LINK
image_of_version() { image_of_payload "$root$versions/$1"; } # ID
is_complete() { [[ $1 =~ $id_pattern && -d $root$versions/$1 && ! -L $root$versions/$1 && -n $(image_of_version "$1") ]]; } # ID
version_of() { # LINK: the ID of the version that it leads to
    local target
    target=$(target_of "$1")
    if [[ $target == versions/* ]] && is_complete "${target#versions/}"; then echo "${target#versions/}"; fi
}
name_of() { # ID
    local line=''
    IFS= read -r line 2>/dev/null < "$root$versions/$1/name" || true
    if [[ $line =~ $name_pattern ]]; then echo "$line"; fi
}
has_image() { # ID: as far as its record says
    local image
    image=$(image_of_version "$1")
    [[ -n $image && $(id_of_image "$root$images/$image") == "$image" ]]
}
# The IDs of the versions, the one that was installed last first, or for `.` the one that was switched to last.
list_versions() { # image-id|.
    local path
    for path in "$root$versions"/*; do
        if is_complete "${path##*/}"; then echo "$(stat -c %.9Y -- "$path/$1") ${path##*/}"; fi
    done | LC_ALL=C sort -rn | cut -d ' ' -f 2
}
find_version() { # NAME|ID: the version, or the newest one of that name
    local id
    if [[ $1 =~ $id_pattern ]]; then
        is_complete "$1" && echo "$1"
        return
    fi
    for id in $(list_versions image-id); do
        if [[ $(name_of "$id") == "$1" ]]; then echo "$id"; return 0; fi
    done
    return 1
}
describe() { # ID
    local found
    found=$(name_of "$1")
    echo "${found:-without a name} ($1)"
}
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
        # Its name and all links to it stay. So there is only this one step, and the versions have no part in it.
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
# The switch to a version. HOW says what becomes of the one that is in use, if that is one that can be used: `before` for the version before,
# `chosen` for the one to go back to, if there is none yet, `exchange` if the two change places, as in a rollback, or nothing. A new
# version is still in FOLDER, and gets its place only when nothing keeps this from switching.
switch_to() { # ID HOW WHAT-NOW [FOLDER]
    local now image id
    now=$(image_in_use) image=$(image_of_payload "${4:-$root$versions/$1}") id=$(version_of "$payload")
    refuse_session "$3"
    switching=1
    if [[ $now != "$image" ]]; then
        look_newer "$image"
        close_image "$3"
    fi
    if [[ -n ${4:-} ]]; then
        mv -T -- "$4" "$root$versions/$1"
        sync -f "$root$versions"
    fi
    touch -- "$root$versions/$1"
    if [[ -z $id || $now != "$(image_of_version "$id")" ]]; then id=; fi
    case $2 in
        before) if [[ -n $id ]]; then put_link "versions/$id" "$payload_before"; fi ;;
        chosen) if [[ -n $id && ! -L $root$chosen ]]; then put_link "versions/$id" "$chosen"; fi ;;
    esac
    if [[ $2 == exchange ]]; then
        # Both links at once.
        mv --exchange -T -- "$root$previous_payload" "$root$payload"
    else
        put_link "versions/$1" "$payload"
    fi
    sync -f "$root${payload%/*}"
    echo "installed $payload -> versions/$1"
    settle
    switching=
    if [[ $now == "$image" ]]; then echo "unchanged $current"; else echo "installed $current -> images/$image"; fi
}
# Darling sets a prefix up again if a folder in the top levels of the image is newer than its last boot. The image can be an old one
# that is used again.
look_newer() { touch -- "$root$images/$1/libexec/darling"; } # ID

# Has all links say what `payload` says, whatever a run that was cut short has left, and closes the images that are not in use. A switch
# begins with `payload.before`, or with `chosen`. If `payload` still leads to the same version, it had not come further, and nothing was
# switched. Else this completes it. Each step can be the last one of a run: the next one finds what is left to do.
# It uses no `set -e`, since cleanup calls it where that has no effect.
settle() {
    local image mode changed=
    convert || return 1
    if [[ -L $root$payload_before ]]; then
        if [[ -n $(version_of "$payload_before") && $(target_of "$payload_before") != "$(target_of "$payload")" ]]; then
            # In this order, or a temporary version would seem to be in use.
            rm -f -- "$root$chosen" && mv -fT -- "$root$payload_before" "$root$previous_payload" || return 1
        else
            rm -f -- "$root$payload_before" || return 1
        fi
    fi
    image=$(image_of_payload "$root$payload")
    if [[ -n $image && $(image_in_use) != "$image" && $(id_of_image "$root$images/$image") == "$image" ]]; then
        if [[ -e $root$current && ! -L $root$current ]]; then die "$current is not a link"; fi
        refuse_darling 'A switch that was cut short has to be completed'
        put_link "images/$image" "$current" && sync -f "$root${current%/*}" || return 1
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
    # Only now, when a session can start again: while there is this link, somebody knows that there is something to go back to, and runs
    # this again (vm-lock-holder.sh).
    if [[ -L $root$chosen && ( -z $(version_of "$chosen") || $(target_of "$chosen") == "$(target_of "$payload")" ) ]]; then
        rm -f -- "$root$chosen" || return 1
    fi
    image=$(version_of "$previous_payload")
    # A rollback cannot go to the version in use. But with `chosen`, which is right by now, that one is temporary, and can be an installed
    # version that is used again, also the one before. Then it has to stay, since a rollback goes back to the chosen one first and counts
    # from there.
    if [[ -n $image && ( $(target_of "$previous_payload") != "$(target_of "$payload")" || -L $root$chosen ) ]] && has_image "$image"; then
        image=images/$(image_of_version "$image")
        if [[ $(target_of "$previous") != "$image" ]]; then put_link "$image" "$previous" || return 1; fi
    else
        rm -rf -- "$root$previous" "$root$previous_payload" || return 1
    fi
}
# Makes versions of the folders `payload` and `payload.previous`. They are folders in an installation from before there were versions, and
# after an install.sh of an older working tree. That one exchanged a new payload beside its place (payload.new-XXXXXX) with `payload`,
# changed `previous` and `current`, and then exchanged what was beside its place, the old one, with `payload.previous`. A rollback
# exchanged the two folders, and then the two links. If it was cut short, the folder of the image `current` is the one in use, and the one
# of `previous` is the one before. `payload` becomes a link last, and until then all of this is done again.
# This can go when nobody has such an installation or working tree any more.
convert() {
    local path now before
    if [[ -d $root$payload && ! -L $root$payload ]]; then
        # Somebody has installed since with the older script, which does not know these.
        rm -f -- "$root$chosen" "$root$payload_before" || return 1
        now=$(image_in_use) before=$(image_of_link "$previous")
        if [[ -n $now && $(image_of_payload "$root$payload") != "$now" ]]; then
            for path in "$root$payload".new-?????? "$root$previous_payload"; do
                if [[ $(image_of_payload "$path") == "$now" ]]; then exchange "$path" "$payload" || return 1; break; fi
            done
        elif [[ -n $before && $(image_of_payload "$root$previous_payload") != "$before" ]]; then
            for path in "$root$payload".new-??????; do
                if [[ $(image_of_payload "$path") == "$before" ]]; then exchange "$path" "$previous_payload" || return 1; break; fi
            done
        fi
    fi
    for path in "$previous_payload" "$payload"; do
        [[ -d $root$path && ! -L $root$path ]] || continue
        pick_id
        # In one step the folder gets its new name, and the link its place.
        ln -s -- "versions/$new_id" "$root$versions/$new_id" && exchange "$root$versions/$new_id" "$path" || return 1
    done
}

# Says what is wrong with a version, if its files or its image are not there.
problem_of() { # ID
    local file
    for file in "${payload_files[@]}"; do
        if [[ ! -s $root$versions/$1/$file ]]; then echo "$versions/$1/$file is missing"; return 0; fi
    done
    has_image "$1" || echo "its image $images/$(image_of_version "$1") is gone"
}
# Before a switch to an older version. Its own image.py knows how the image was made. One that is in use stays so, whatever is in it.
verify_version() { # ID WHICH
    local problem image
    problem=$(problem_of "$1") image=$(image_of_version "$1")
    [[ -z $problem ]] || fail "$is_damaged" "$2 is damaged: $problem. This one stays"
    if [[ $image != "$(image_in_use)" ]] && ! problem=$(python3 -I "$root$versions/$1/runtime/image.py" verify "$root$images/$image" 2>&1); then
        head -n 5 <<< "$problem"
        fail "$is_damaged" "$2 is damaged: see the files of $images/$image above. This one stays"
    fi
}
# Ends the use of a temporary version, if one is in use. If the chosen one cannot be used any more, the one in use becomes the chosen one,
# and lost says why.
go_back() {
    local id
    lost=
    id=$(version_of "$chosen")
    [[ -n $id ]] || return 0
    lost=$(problem_of "$id")
    if [[ -z $lost ]]; then
        switch_to "$id" '' 'The temporary version stays'
    else
        echo "the version $(describe "$id") that was chosen cannot be used any more: $lost. The one in use is the chosen one now"
        rm -f -- "$root$chosen"
        settle
    fi
}
roll_back() {
    local now id
    now=$(image_in_use) id=$(version_of "$previous_payload")
    [[ -n $id ]] || fail "$no_previous" 'there is no version before this one'
    [[ -n $now && $(image_of_payload "$root$payload") == "$now" ]] || die 'the installed files are not those of the image in use. Install Sugarplum again'
    if [[ $(image_of_version "$id") != "$now" ]]; then refuse_darling 'This version stays'; fi
    step verify
    verify_version "$id" 'the version before'
    step switch
    go_back
    # The temporary one can have been the one before too. If it is the chosen one now, there is none before it.
    [[ -n $(version_of "$previous_payload") ]] || fail "$no_previous" 'there is no version before this one'
    switch_to "$id" exchange 'This version stays'
}
switch_version() { # NAME|ID
    local id
    id=$(find_version "$1") || fail "$no_version" "there is no installed version $1"
    if [[ $(image_of_version "$id") != "$(image_in_use)" ]]; then refuse_darling 'This version stays'; fi
    step verify
    verify_version "$id" "the version $(describe "$id")"
    step switch
    go_back
    if [[ $(version_of "$payload") == "$id" && $(image_in_use) == "$(image_of_version "$id")" ]]; then
        echo "unchanged $payload -> versions/$id"
    else
        switch_to "$id" before 'This version stays'
    fi
}
put_link() { # TARGET PATH
    local new=$root$2.new-switch
    ln -sfn -- "$1" "$new" && mv -fT -- "$new" "$root$2"
}
# Under another name first: if this is cut short, there must be nothing that is half under its own, and the next run removes the rest
# (remove_leftovers).
remove_whole() { # PATH: in $root, which is there or not
    if [[ ! -e $1 && ! -L $1 ]]; then return 0; fi
    mv -T -- "$1" "$1.new-remove"
    rm -rf -- "$1.new-remove"
}
# Removes the images that no version has and that are not in use, if they are whole enough to say that they are ours. With `all` it is each
# one that has the name of an image.
remove_images() { # [all]
    local image version keep=' '
    # One of a Darling that is not in use any more. The next run removes it.
    if darling_pid > /dev/null; then
        if [[ ${1:-} == all ]]; then refuse_darling 'Some of Sugarplum is removed already. Then run this again'; fi
        return 0
    fi
    for version in "$root$versions"/*; do keep+="$(image_of_payload "$version") "; done
    for image in "$root$images"/*; do
        [[ ${image##*/} =~ ^[0-9a-f]{16}$ ]] || continue
        if [[ ${1:-} != all ]]; then
            [[ -d $image && ! -L $image && $(id_of_image "$image") == "${image##*/}" && $keep != *" ${image##*/} "* && ! $image -ef $root$current ]] || continue
        fi
        remove_whole "$image"
        echo "removed $images/${image##*/}"
    done
}
# Whether a version may go by itself.
is_spare() { # ID
    [[ $1 != "$wanted" && versions/$1 != "$(target_of "$payload")" && versions/$1 != "$(target_of "$previous_payload")" && versions/$1 != "$(target_of "$chosen")" ]]
}
remove_version() { # ID
    local which
    which=$(describe "$1")
    remove_whole "$root$versions/$1"
    echo "removed the version $which"
}
# Of the versions that may go, this leaves only the newest of each name, if it has its image, and of those the last ones that were switched
# to.
remove_versions() {
    local path id found names=$'\n' left=$kept_versions
    for path in "$root$versions"/*; do
        id=${path##*/}
        if [[ $id =~ $id_pattern ]] && ! is_complete "$id" && is_spare "$id"; then remove_version "$id"; fi
    done
    for id in $(list_versions image-id); do
        found=$(name_of "$id")
        if is_spare "$id" && { [[ -z $found || $names == *$'\n'$found$'\n'* ]] || ! has_image "$id"; }; then
            remove_version "$id"
        else
            names+=$found$'\n'
        fi
    done
    for id in $(list_versions .); do
        is_spare "$id" || continue
        if ((left)); then left=$((left - 1)); else remove_version "$id"; fi
    done
}
remove_named() { # NAME|ID
    local id ids=()
    for id in $(list_versions image-id); do
        if [[ $id == "$1" || $(name_of "$id") == "$1" ]]; then ids+=("$id"); fi
    done
    ((${#ids[@]})) || fail "$no_version" "there is no installed version $1"
    for id in "${ids[@]}"; do
        if [[ $id == "$(version_of "$payload")" ]]; then fail "$is_needed" "the version $(describe "$id") is in use. Nothing was removed"; fi
        if [[ $id == "$(version_of "$chosen")" ]]; then fail "$is_needed" "the version $(describe "$id") is the chosen one, and a temporary one is in use. Nothing was removed"; fi
    done
    step remove
    for id in "${ids[@]}"; do
        if [[ $id == "$(version_of "$previous_payload")" ]]; then
            rm -f -- "$root$previous" "$root$previous_payload"
            echo 'there is no version before this one any more'
        fi
        remove_version "$id"
    done
    remove_images
}

# The size and the UUID of a shared cache.
id_of_cache() { # FILE
    [[ -f $1 ]] || return 1
    echo "$(stat -L -c %s "$1") $(od -An -tx1 -j88 -N16 "$1" | tr -d ' \n')"
}
# Adjusts the installed cache for all programs, once (cache.py). Every program would do it for itself, which takes 200 MB of memory each.
# It works without that, so there is no need to remove versions if the disk has no space for a copy.
# A program that runs keeps the file that it has. So this can be done at any time.
adjust_cache() {
    local new installed=$root$apple/$cache adjusted=0
    python3 -I "$here/cache.py" is-adjusted "$installed" || adjusted=$?
    if ((adjusted == 0)); then return 0; fi
    ((adjusted != 1)) || die "$apple/$cache is damaged. \`sugarplum setup\` with the installer of Big Sur replaces it"
    ((adjusted == 3)) || die "could not look at $apple/$cache"
    if (($(free_space) < $(stat -c %s "$installed") >> 10)); then
        echo "not adjusted $apple/$cache, as there is no space for a copy. Until the next version is installed with $(($(stat -c %s "$installed") >> 20)) MB free, each program needs 200 MB more"
        return 0
    fi
    new=$(mktemp "$installed.new-XXXXXX")
    scratch+=("$new")
    cp --sparse=auto -- "$installed" "$new"
    python3 -I "$here/cache.py" adjust "$new" || die "could not adjust $apple/$cache"
    own_file 0644 "$new"
    sync -- "$new"
    mv -fT -- "$new" "$installed"
    echo "adjusted $apple/$cache"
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
        # This copy is nobody else's yet, so it needs no other one.
        python3 -I "$here/cache.py" adjust "$new/$cache" || die "could not adjust $1/$cache"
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
    local command=${1:-} from_payload='' from_apple='' from_key='' with_development='' version='' rooted=0 folder path left=''
    (($#)) || usage
    shift
    if [[ $command == switch || $command == remove ]]; then
        [[ ${1:-} =~ $name_pattern ]] || usage
        version=$1
        shift
    fi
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
        if [[ $1 == --temporary ]]; then
            [[ $command == install ]] || usage
            temporary=1
            shift
            continue
        fi
        (($# >= 2)) || usage
        if [[ $1 == --name ]]; then
            [[ $command == install && $2 =~ $name_pattern && ! $2 =~ $id_pattern ]] || usage
            name=$2
            shift 2
            continue
        fi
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
            if [[ -z $temporary ]]; then go_back; fi
            install_apple "$from_apple"
            install_key "$from_key"
            install_payload "$from_payload"
            install_session
            step clean
            remove_versions
            remove_images
            # Last, so that it only takes space that nothing else needs.
            adjust_cache ;;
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
        switch | remove)
            step check
            refuse_session 'Nothing was changed'
            [[ -d $root/opt/sugarplum ]] || fail "$no_version" 'Sugarplum is not installed'
            make_folder /opt/sugarplum
            take_lock
            settle
            remove_leftovers
            if [[ $command == remove ]]; then
                remove_named "$version"
            else
                switch_version "$version"
                install_session
            fi ;;
        back)
            step check
            refuse_session 'Nothing was changed'
            [[ -d $root/opt/sugarplum ]] || return 0
            make_folder /opt/sugarplum
            take_lock
            settle
            remove_leftovers
            step switch
            go_back
            # Also if a run that was cut short had come back already, but not as far as this.
            if [[ -n $(version_of "$payload") ]]; then install_session; fi
            if [[ -n $lost ]]; then fail "$is_damaged" "the version that was chosen cannot be used any more: $lost. The one in use stays"; fi ;;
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
            rm -rf -- "$root$current" "$root$previous" "$root$payload_before" "$root$chosen" "$root$staging"
            # Before the rest, which needs their names.
            remove_leftovers
            # For a link this is the link.
            for path in "$root$payload" "$root$previous_payload" "$root$apple" "$root$versions"/*; do
                if [[ ${path%/*} != "$root$versions" || ${path##*/} =~ $id_pattern ]]; then remove_whole "$path"; fi
            done
            remove_images all
            for folder in "$images" "$versions" "${apple%/*}" "${key%/*}" /opt/sugarplum; do
                # The lock last, as from then on an install or a login can start.
                if [[ $folder == /opt/sugarplum ]]; then rm -f -- "$root$lock"; fi
                if [[ -d $root$folder ]]; then rmdir --ignore-fail-on-non-empty -- "$root$folder"; fi
            done
            echo "removed $launcher $desktop $sddm $key $payload $apple $current, our versions and our images. The users' files, with their prefixes, are still there"
            if [[ -d $root/opt/sugarplum ]]; then left=$(cd "$root/opt/sugarplum" && find . -mindepth 1 \( ! -type d -o -empty \) -printf '%P\n' | awk 'NR <= 5' | paste -sd' ' -); fi
            if [[ -n $left ]]; then echo "NOTE: /opt/sugarplum stays, because there is something in it that is not Sugarplum's: ${left//[[:cntrl:]]/?}"; fi ;;
        tidy)
            refuse_session 'Nothing was changed'
            [[ -d $root/opt/sugarplum ]] || return 0
            make_folder /opt/sugarplum
            take_lock
            settle
            remove_leftovers
            remove_versions
            remove_images ;;
        *) usage ;;
    esac
}
main "$@"
exit
