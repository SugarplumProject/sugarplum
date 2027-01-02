#!/usr/bin/env bash
# Offline test of what makes and checks the Debian package: its version, the list of its files, and scan-package.py with small packages that
# each have one thing that must not be in it. No build, no Docker and nothing of Apple's: the installer's files are made up here.
# test-package-install.sh tries the real package.
# shellcheck disable=SC2015 # `a && b || fail` is meant so
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
# shellcheck disable=SC2046 # a list of names
unset $(git rev-parse --local-env-vars) SUGARPLUM_HARNESS_WINDOWSERVER_BIN
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
touch "$T/out"
fail() { echo "FAIL: $*" >&2; tail -n 20 "$T/out" >&2; exit 1; }
die() { echo "$*" > "$T/out"; exit 1; }
log() { :; }
# shellcheck source=lib/builds.sh
. scripts/lib/builds.sh
# shellcheck source=lib/package.sh
. scripts/lib/package.sh

# --- the version ----------------------------------------------------------------------------------------------------
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
version_at() ( # DATE: that of a commit made then
    cd "$T/git"
    GIT_COMMITTER_DATE=$1 git -c commit.gpgsign=false commit -q --allow-empty -m "$1"
    package_version
)
git init -q "$T/git"
mkdir "$T/git/rust"
printf '[package]\nversion = "9"\n[workspace.package]\nversion = "0.1.0"\n[other]\nversion = "8"\n' > "$T/git/rust/Cargo.toml"
git -C "$T/git" add rust
# The zone of the commit does not count: the second is an hour after the first.
first=$(version_at '2026-12-29T23:30:00 +0800') second=$(version_at '2026-12-29T17:30:00 +0100') third=$(version_at '2026-12-30T00:00:00 +0000')
[[ $first =~ ^0\.1\.0~git20261229\.153000\.[0-9a-f]{8}$ ]] || fail "the version is $first"
last=''
for version in "$first" "$second" "$third" "$third+dirty" 0.1.0; do
    [[ -z $last ]] || dpkg --compare-versions "$last" lt "$version" || fail "$last is not before $version"
    last=$version
done
touch "$T/git/new"
[[ $(cd "$T/git" && package_version) == "$third+dirty" ]] || fail 'a file that is not committed does not show in the version'

# --- the list of files ----------------------------------------------------------------------------------------------
f=$T/files
mkdir -p "$f"/dist/{overlays/{System/a,usr/lib,finder},mach-o,sugarplum,windowserver,apple-lsd/{lsd,list,db,filecoordination,icons,fonts,appleevents,cvms}}
cp -R runtime config "$f/"
touch "$f"/dist/overlays/{System/a/b.plist,usr/lib/c.dylib,.DS_Store,usr/.DS_Store} "$f"/dist/apple-lsd/{lsd/{RunningBoard,libapple-lsd-shim.dylib},list/apple-lsd-list,db/libapple-db-shim.dylib,filecoordination/libapple-filecoordination-shim.dylib,icons/libapple-icons-shim.dylib,fonts/libapple-fonts-shim.dylib,appleevents/libapple-appleevents-shim.dylib,cvms/libapple-cvms-shim.dylib}
rows=$(cd "$f" && package_table) || fail 'there is no list'
[[ -z $(cut -d'|' -f2 <<< "$rows" | sort | uniq -d) ]] || fail 'two files have the same place'
if grep -vE '^[^|]+\|usr/(bin|lib|share)/[^|]+\|(644|755)$' <<< "$rows"; then fail 'a line is not as it should be'; fi
if grep -E '^(/|media/)|\.DS_Store|apple-lsd-list|image-id|payload/development|\.sha256|/etc/|/opt/' <<< "$rows"; then fail 'this does not belong in the package'; fi
for place in bin/sugarplum lib/sugarplum/payload/{runtime/install.sh,runtime/image.manifest,bin/sugarplum-windowserver,darling/darling.tar.zst,overlays/System/a/b.plist,shims/RunningBoard} \
    lib/systemd/system/sugarplum-setup.service lib/sysusers.d/sugarplum-setup.conf share/doc/sugarplum-desktop/copyright; do
    grep -qF "|usr/$place|" <<< "$rows" || fail "the list lacks usr/$place"
done
# An unknown file there may be Apple's, as it was once.
touch "$f/dist/apple-lsd/lsd/lsd"
if (cd "$f" && package_table) > /dev/null; then fail 'it takes a file of dist/apple-lsd that nobody named'; fi
grep -qF 'which shim_place' "$T/out" || fail 'it does not say what to do about that'
[[ $(package_depends) =~ ^[a-z0-9.+-]+(\ \([^\)]+\))?(,\ [a-z0-9.+-]+(\ \([^\)]+\))?)*$ ]] || fail "the dependencies are $(package_depends)"

# --- the scan -------------------------------------------------------------------------------------------------------
python3 -I - "$T" "$root" << 'PYTHON'
import hashlib, io, os, struct, subprocess, sys, tarfile
T, root = sys.argv[1:]
sys.dont_write_bytecode = True
FSEVENTSD = "opt/sugarplum/current/libexec/darling/usr/sbin/fseventsd"
CAPABILITY = {"SCHILY.xattr.security.capability": struct.pack("<5I", 0x02000001, 1 << 21, 0, 0, 0).decode("latin-1")}


def macho(uuid, certificate=b""):
    """A small Mach-O file with a UUID, and a signature with that in the place of the certificates."""
    cms = struct.pack(">2I", 0xFADE0B01, 8 + len(certificate)) + certificate
    blob = struct.pack(">3I", 0xFADE0CC0, 20 + len(cms), 1) + struct.pack(">2I", 0x10000, 20) + cms if certificate else b""
    commands = struct.pack("<2I", 0x1B, 24) + uuid + struct.pack("<4I", 0x1D, 16, 72, len(blob))
    return struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, 2, 2, len(commands), 0, 0) + commands + blob


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data)


apple = os.path.join(T, "apple")
write(apple + "/daemons/lsd", macho(b"A" * 16))
write(apple + "/apps/PkgInfo", b"APPL????")
uuids = [b"CACHE" + struct.pack(">Q", i) + b"xxx" for i in range(1000)]
head = bytearray(0x200)
head[:16] = b"dyld_v1  x86_64\0"
struct.pack_into("<2Q", head, 0x88, 0x200, len(uuids))
write(apple + "/dyld/cache", bytes(head) + b"".join(uuid + bytes(16) for uuid in uuids))


def tar(entries):
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w", format=tarfile.PAX_FORMAT) as archive:
        for name, data, changes in entries:
            info = tarfile.TarInfo(name)
            info.mode, info.uname, info.gname = 0o644, "root", "root"
            if data is None:
                info.type, info.mode, data = tarfile.DIRTYPE, 0o755, b""
            info.size = len(data)
            for key, value in changes.items():
                setattr(info, key, value)
            archive.addfile(info, io.BytesIO(data))
    return out.getvalue()


def deb(files, darling):
    """An ar archive with the three members of a package."""
    packed = subprocess.run(["zstd", "-qc"], input=tar(darling), stdout=subprocess.PIPE, check=True).stdout
    folders = [("./usr", None, {}), ("./usr/lib", None, {})]
    control = b"Package: a\nVersion: 1\nArchitecture: amd64\nMaintainer: t\nDescription: t\n"
    out = b"!<arch>\n"
    for name, data in (("debian-binary", b"2.0\n"), ("control.tar", tar([("./control", control, {})])),
                       ("data.tar", tar([*folders, *files, ("./usr/lib/darling.tar.zst", packed, {})]))):
        out += f"{name:<16}{0:<12}{0:<6}{0:<6}{100644:<8}{len(data):<10}`\n".encode() + data + b"\n" * (len(data) % 2)
    return out


sha = lambda data: hashlib.sha256(data).hexdigest()
swift = macho(b"S" * 16, b"Swift Open Source, Apple Root CA")
write(T + "/files.txt", b"644 usr/lib/a\n644 usr/lib/darling.tar.zst\n")
write(T + "/allowed.txt", f"{sha(swift)} from swift.org\n{sha(b'APPL????')} eight bytes\n".encode())
write(T + "/capabilities.txt", b"cap_sys_admin+ep /usr/sbin/fseventsd\n")
KEY = "k" * 64
A = ("./usr/lib/a", b"ours", {})
DARLING = [("x/libswiftCore.dylib", swift, {}), ("x/PkgInfo", b"APPL????", {}), (FSEVENTSD, macho(b"F" * 16), {"pax_headers": CAPABILITY})]


def scan(files, darling):
    write(T + "/a.deb", deb(files, darling))
    done = subprocess.run([sys.executable, "-I", "-B", root + "/scripts/lib/scan-package.py", T + "/a.deb", "--files", T + "/files.txt",
                           "--allowed", T + "/allowed.txt", "--capabilities", T + "/capabilities.txt", "--apple", apple],
                          input=f"the DSMOS key\t{KEY}\na path of this Mac\t/Users/me/\n", capture_output=True, text=True)
    return done.returncode, done.stdout + done.stderr


status, output = scan([A], DARLING)
assert status == 0, output


def refused(what, message, files=(A,), darling=DARLING):
    status, output = scan(files, darling)
    assert status == 1 and message in output and KEY not in output, (what, status, output)
    assert output.count("NOT ALLOWED") == 1, (what, output)


def ours(data=b"ours", **changes):
    return [("./usr/lib/a", data, changes)]


def theirs(data, name="x/new", **changes):
    return [*DARLING, (name, data, changes)]


lsd = macho(b"A" * 16)
fat = struct.pack(">2I5I", 0xCAFEBABE, 1, 0x01000007, 3, 28, len(lsd) + 1, 0) + lsd + b"!"
library = b"!<arch>\n" + f"{'a.o':<16}{0:<12}{0:<6}{0:<6}{100644:<8}{len(lsd) + 1:<10}`\n".encode() + lsd + b"!"
refused("Apple's file", "is daemons/lsd from Apple's installer", ours(lsd))
refused("the same in the Darling archive", "is daemons/lsd from Apple's installer", darling=theirs(lsd))
refused("Apple's program, signed again", "has the UUID of daemons/lsd", ours(macho(b"A" * 16) + b"another signature"))
refused("in a universal file", "has the UUID of daemons/lsd", ours(fat))
refused("in a static library", "has the UUID of daemons/lsd", ours(library))
refused("a library of the cache", "has the UUID of a library in dyld/cache", darling=theirs(macho(uuids[7])))
refused("a cache", "is a shared cache", ours(bytes(head)))
refused("a program that Apple signed", "is signed with a certificate of Apple", ours(macho(b"N" * 16, b"Apple Root CA")))
refused("a program that somebody signed", "is signed with a certificate of somebody", darling=theirs(macho(b"N" * 16, b"Me")))
refused("the key", "has the DSMOS key", ours(b"x" + KEY.encode()))
refused("a path", "has a path of this Mac", darling=theirs(b"\0/Users/me/a.rs"))
refused("a path in a link", "has a path of this Mac in its name", darling=theirs(b"", type=tarfile.SYMTYPE, linkname="/Users/me/a"))
refused("a file that is not in the list", "is not in the list", [A, ("./usr/lib/b", b"b", {})])
refused("a folder that is not in the list", "is a folder that is not in the list", [A, ("./opt", None, {})])
refused("a file that is missing", "is missing", [])
refused("another mode", "has the mode 4755", ours(mode=0o4755))
refused("another owner", "belongs to me", ours(uid=501, uname="me"))
refused("a link", "is not a plain file", ours(b"", type=tarfile.SYMTYPE, linkname="b"))
refused("what Finder leaves", "that macOS leaves", darling=theirs(b"", "x/.DS_Store"))
refused("what tar leaves", "that macOS leaves", darling=theirs(b"", "x/._a"))
refused("an attribute", "has extended attributes", ours(pax_headers={"SCHILY.xattr.com.apple.provenance": "x"}))
refused("the capability on another file", "has extended attributes", darling=theirs(b"", pax_headers=CAPABILITY))
refused("the capability in the package itself", "has extended attributes", ours(pax_headers=CAPABILITY))
for what, attributes, found in (("no capability", {}, 1), ("another capability", {"SCHILY.xattr.security.capability": "x"}, 2)):
    status, output = scan([A], [*DARLING[:2], (FSEVENTSD, macho(b"F" * 16), {"pax_headers": attributes})])
    assert status == 1 and "lacks the capability" in output and output.count("NOT ALLOWED") == found, (what, output)
refused("no file for the capability", "is missing, but has a capability", darling=DARLING[:2])
# What is allowed is so by its hash alone: changed, it is refused, and the hash is missing.
status, output = scan([A], [("x/libswiftCore.dylib", swift + b"!", {}), *DARLING[1:]])
assert status == 1 and "is signed with a certificate of Apple" in output and "which is not there: from swift.org" in output, output
refused("an allowed file that is gone", "which is not there: eight bytes", darling=[DARLING[0], DARLING[2]])
PYTHON

# --- what the scan compares with ------------------------------------------------------------------------------------
# With a part of Apple's files missing it would find none of those.
check=$T/check
mkdir -p "$check"/{harness/tools,media/20G1443/{dyld,daemons,ui,opencl,core,finder-icons,apps}}
cp -R scripts "$check/"
cp harness/tools/media.sh "$check/harness/tools/"
checks() { bash "$check/scripts/check-package.sh" "$T/a.deb" > "$T/out" 2>&1; }
if checks || ! grep -q 'media/20G1443 lacks extras' "$T/out"; then fail 'it compares with a part of the files'; fi
mkdir "$check/media/20G1443/extras"
if checks || grep -q media/20G1443 "$T/out"; then fail 'it does not go on with all the files'; fi
echo 'package: ok'
