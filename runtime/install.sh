#!/usr/bin/env bash
# Installs Sugarplum for everybody on this machine, or removes it again. Run it as root:
#   install.sh install --payload DIR --apple DIR --key FILE
#                      puts our files, Apple's files and the DSMOS key where paths.sh says, and the login session: the launcher,
#                      its entry in SDDM's list and an SDDM setting. DIR and FILE are laid out as paths.sh describes them
#   install.sh uninstall
#                      removes all of that, and nothing else. What the users have in their homes, their prefixes too, stays
#   install.sh restart-needed
#                      succeeds if SDDM has not read our setting yet, which needs a restart. This one needs no root
# With --root DIR it works in DIR instead of /, for a package. Then it needs no root, and the files belong to whoever runs it.
# It refuses while any user has a session, and nobody can log in to one while it runs (take_lock). It can run again at any time:
# what is already as it should be stays untouched, and the rest is made beside its place and then put there in one step. So a run
# that is cut short leaves the old files or the new ones, never half of them.
# The files it is given may belong to a user, so it takes nothing on trust. Root never opens them: a user could put a link to a
# file that only root can read in their place at any moment. Programs with the rights of that user read them (as_owner), and root
# writes what they send to a folder that nobody else can enter. Then it looks at the copy: there may be only folders and files,
# and among Apple's files links that stay in their tree. Only a tree of Apple's itself, its signature and the cache may be links,
# which are followed. Every mode is set anew, for anybody to read and only root to write.
# shellcheck disable=SC2329 # cleanup is run by the trap
set -Eeuo pipefail
umask 022

payload=/opt/sugarplum/payload
lock=/opt/sugarplum/lock
apple=/opt/sugarplum/apple/20G1443
key=/etc/sugarplum/dsmos-key
launcher=/usr/local/bin/sugarplum-session
desktop=/usr/local/share/wayland-sessions/sugarplum.desktop
sddm=/etc/sddm.conf.d/sugarplum.conf
apple_trees=(ui opencl core finder-icons apps/Calculator.app apps/TextEdit.app)
apple_signatures=(ui.sig opencl.sig core.sig finder-icons.sig)
apple_daemons=(daemons/{launchservicesd,lsd,com.apple.lsd.plist,filecoordinationd,com.apple.FileCoordination.plist}
    daemons/{iconservicesagent,iconservicesd,com.apple.iconservices.iconservices{agent,d}.plist}
    daemons/{system,com.apple.iconservices{agent,d}}.sb)
# The shared cache of 20G1443: its size, and the UUID in its header.
cache=dyld/dyld_shared_cache_x86_64
cache_id='2449473536 189a6052c4843fd580ef60e6747735c8'
root=
scratch=()
reader=()

die() { echo "install.sh: $*" >&2; exit 1; }
usage() { die 'usage: install.sh install --payload DIR --apple DIR --key FILE [--root DIR] | uninstall [--root DIR] | restart-needed [--root DIR]'; }
cleanup() { if ((${#scratch[@]})); then rm -rf -- "${scratch[@]}"; fi; }
# What a run that was killed left beside the places of its files.
remove_leftovers() {
    local path
    for path in "$payload" "$apple" "$key" "$launcher" "$desktop" "$sddm"; do rm -rf -- "$root$path".new-??????; done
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
    if pid=$(session_pid); then die "a Sugarplum session is running (pid $pid). Log out first. $1"; fi
}
# Takes the lock, which this process has until it ends. A session shares it for as long as it runs (sugarplum-session.sh), so
# there is none now and none can start, and neither can another one of these. Sessions of a launcher that did not know the lock
# are what session_pid is still for. Any user can open the file and so lock it too, which keeps this from running for as long as
# they like. That is accepted: it does no more harm than staying logged in.
take_lock() {
    local path=$root$lock
    if [[ ! -e $path && ! -L $path ]]; then (set -o noclobber; : > "$path") 2>/dev/null || true; fi
    [[ -f $path && ! -L $path ]] || die "$path is not a file"
    exec 8< "$path"
    flock -n 8 || die "$path is locked: a Sugarplum session or another install.sh is running. Nothing was changed"
    # An uninstall can have removed the file after it was opened here. Then a lock on it keeps nobody out.
    [[ $(stat -L -c %i /dev/fd/8) == "$(stat -c %i "$path" 2>/dev/null)" ]] || die 'Sugarplum was being removed. Nothing was changed. Run this again'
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
    if [[ -e $root$2 ]]; then mv --exchange -T -- "$1" "$root$2"; else mv -T -- "$1" "$root$2"; fi
    sync -f "$root${2%/*}"
    # What was there before, if anything.
    rm -rf -- "$1"
    echo "installed $2"
}

install_payload() { # SOURCE
    local new file want have
    set_reader "$1" || die "cannot read $1"
    for file in runtime/{paths,prepare,desktop}.sh runtime/session/sugarplum-session.sh runtime/session/sddm/sugarplum{.desktop,-sddm.conf} \
        bin/sugarplum-windowserver bin/sugarplum-mach-relay darling-archive.sha256; do
        as_owner test -s "$1/$file" || die "$1/$file is missing: that is not our payload"
    done
    want=$(tree_of_owner list --no-links "$1" .)
    have=$(tree list --installed "$root$payload" . 2>/dev/null) || have=
    if [[ $want == "$have" ]]; then
        echo "unchanged $payload"
        return 0
    fi
    new_folder "$payload"
    copy "$1" "$new" .
    tree check --no-links "$new" .
    put_in_place "$new" "$payload"
}

# The size and the UUID of a shared cache.
id_of_cache() { # FILE
    [[ -f $1 ]] || return 1
    echo "$(stat -L -c %s "$1") $(od -An -tx1 -j88 -N16 "$1" | tr -d ' \n')"
}
install_apple() { # SOURCE
    local new name want have installed=$root$apple have_cache=0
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
    local new content size
    new=$(mktemp "$root$key.new-XXXXXX")
    scratch+=("$new")
    set_reader "$1" || die "cannot read the key in $1, which has to be a file"
    as_owner dd if="$1" bs=128 count=1 iflag=nofollow,nonblock status=none | cat > "$new" || die "cannot read the key in $1, which has to be a file"
    size=$(stat -c %s "$new")
    content=$(LC_ALL=C tr -d '\0' < "$new")
    [[ ${#content} == 64 && $content != *[^[:print:]]* && ( $size == 64 || $size == 65 ) ]] || die "$1 is not a DSMOS key, which has 64 characters"
    if [[ -f $root$key && ! -L $root$key ]] && cmp -s "$new" "$root$key"; then
        own_file 0644 "$root$key"
        echo "unchanged $key"
        return 0
    fi
    own_file 0644 "$new"
    mv -fT -- "$new" "$root$key"
    echo "installed $key"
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

main() {
    local command=${1:-} from_payload='' from_apple='' from_key='' rooted=0 folder path
    (($#)) || usage
    shift
    while (($#)); do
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
    [[ $rooted == 1 || $EUID == 0 ]] || die 'has to be run as root'
    trap cleanup EXIT
    trap 'exit 143' TERM HUP
    trap 'exit 130' INT
    case $command in
        install)
            [[ -n $from_payload && -n $from_apple && -n $from_key ]] || usage
            refuse_session 'Nothing was changed'
            make_folder /opt/sugarplum
            take_lock
            make_folder "${apple%/*}"
            make_folder "${key%/*}"
            remove_leftovers
            install_apple "$from_apple"
            install_key "$from_key"
            install_payload "$from_payload"
            install_file 0755 sugarplum-session.sh "$launcher"
            install_file 0644 sddm/sugarplum.desktop "$desktop"
            install_file 0644 sddm/sugarplum-sddm.conf "$sddm"
            if restart_needed; then echo 'NOTE: SDDM must be restarted to read ReuseSession=false (this ends graphical sessions)'; fi ;;
        uninstall)
            refuse_session 'Nothing was changed'
            make_folder /opt/sugarplum
            take_lock
            rm -f -- "$root$launcher" "$root$desktop" "$root$sddm" "$root$key"
            rm -rf -- "$root$payload" "$root$apple"
            remove_leftovers
            for folder in "${apple%/*}" "${key%/*}" /opt/sugarplum; do
                # The lock last, as from then on an install or a login can start.
                if [[ $folder == /opt/sugarplum ]]; then rm -f -- "$root$lock"; fi
                if [[ -d $root$folder ]]; then rmdir --ignore-fail-on-non-empty -- "$root$folder"; fi
            done
            echo "removed $launcher $desktop $sddm $key $payload $apple. The users' files, with their prefixes, are still there" ;;
        *) usage ;;
    esac
}
main "$@"
exit
