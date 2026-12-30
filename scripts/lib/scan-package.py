#!/usr/bin/env python3
"""scan-package.py DEB --files LIST --allowed LIST --apple MEDIA [--libraries OUT]: what check-package.sh looks for in our package.

It reads the package and the Darling archive in it as streams, so nothing is unpacked, and prints a line for each thing that must not
be there. It exits 1 if there was one.

  --files      `mode path` lines: the files that the package has, and no others. The folders follow from them
  --allowed    `sha256 reason` lines: files that may be in it although they look like Apple's
  --capabilities  `capability path` lines: the Linux capabilities that files of the Darling archive have
  --apple      the folder with the files of the installer (media/20G1443)
  --libraries  where to write `name file` lines: the Linux libraries that a program links or has the name of

What is allowed but not there is an error too, or the lists would grow old. Standard input has lines of `what<TAB>text`: texts that no file may have. They are not printed.

What makes a file Apple's: it equals one from the installer, a certificate signs its code, it is a program or library that has the UUID
of one from the installer or from its shared cache (which signing it again or cutting it down leaves as it is), or it is a shared cache.
"""

import argparse
import hashlib
import importlib.util
import os
import re
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile

FAT = {0xCAFEBABE: ">5I", 0xCAFEBABF: ">2I2Q2I"}
THIN = {b"\xce\xfa\xed\xfe": ("<", 28), b"\xcf\xfa\xed\xfe": ("<", 32), b"\xfe\xed\xfa\xce": (">", 28), b"\xfe\xed\xfa\xcf": (">", 32)}
LC_UUID, LC_CODE_SIGNATURE = 0x1B, 0x1D
SUPERBLOB, CMS_SLOT = 0xFADE0CC0, 0x10000
CACHE_MAGIC = b"dyld_v1"
DARLING_ROOT = "opt/sugarplum/current/libexec/darling"
LIBRARY = re.compile(rb"(?<![\w.+-])(?:/[\w./+-]*/)?(lib[\w+-]+(?:-\d[\d.]*)?\.so(?:\.\d+)*)(?!\w)")


def slices(data):
    """The Mach-O files in a file, which has more than one if it is a universal one or a static library."""
    if len(data) >= 8:
        magic, count = struct.unpack_from(">2I", data)
        # Java's classes begin in the same way, but with a version that is higher than any number of architectures.
        if magic in FAT and count < 30:
            size = struct.calcsize(FAT[magic])
            for i in range(count):
                if 8 + (i + 1) * size <= len(data):
                    _, _, offset, length, *_ = struct.unpack_from(FAT[magic], data, 8 + i * size)
                    yield from slices(data[offset : offset + length])
            return
    if data[:8] == b"!<arch>\n":
        at = 8
        while at + 60 <= len(data):
            head = data[at : at + 60]
            try:
                length = int(head[48:58])
            except ValueError:
                return
            skip = int(head[3:16]) if head[:3] == b"#1/" else 0
            yield from slices(data[at + 60 + skip : at + 60 + length])
            at += 60 + length + length % 2
        return
    if data[:4] in THIN:
        yield data


def look_at(data):
    """The UUID of a Mach-O file, and the certificates' part of its signature."""
    order, at = THIN[data[:4]]
    uuid, signature = None, b""
    try:
        for _ in range(struct.unpack_from(order + "I", data, 16)[0]):
            command, size = struct.unpack_from(order + "2I", data, at)
            if command == LC_UUID:
                uuid = data[at + 8 : at + 24]
            elif command == LC_CODE_SIGNATURE:
                offset, length = struct.unpack_from(order + "2I", data, at + 8)
                signature = certificates(data[offset : offset + length])
            if size < 8:
                break
            at += size
    except struct.error:
        pass  # Cut short, or not one after all.
    return uuid, signature


def certificates(blob):
    if len(blob) < 12:
        return b""
    magic, _, count = struct.unpack_from(">3I", blob)
    if magic != SUPERBLOB:
        return b""
    for i in range(count):
        slot, offset = struct.unpack_from(">2I", blob, 12 + 8 * i)
        if slot == CMS_SLOT:
            _, length = struct.unpack_from(">2I", blob, offset)
            return blob[offset + 8 : offset + length]
    return b""


def cache_uuids(path):
    """Those of the libraries in a shared cache, from the list of them that its header points to."""
    with open(path, "rb") as file:
        head = file.read(0x200)
        if not head.startswith(CACHE_MAGIC):
            return
        offset, count = struct.unpack_from("<2Q", head, 0x88)
        file.seek(offset)
        table = file.read(32 * count)
    for i in range(count):
        yield table[32 * i : 32 * i + 16]


class Apple:
    def __init__(self, folder):
        self.hashes, self.uuids = {}, {}
        for top, _, names in os.walk(folder):
            for name in names:
                path = os.path.join(top, name)
                shown = os.path.relpath(path, folder)
                if os.path.islink(path):
                    continue
                uuids = list(cache_uuids(path))
                if uuids:
                    self.uuids.update((uuid, "a library in " + shown) for uuid in uuids)
                    continue  # Its first bytes are enough to know another one.
                with open(path, "rb") as file:
                    data = file.read()
                self.hashes[hashlib.sha256(data).hexdigest()] = shown
                for each in slices(data):
                    if uuid := look_at(each)[0]:
                        self.uuids[uuid] = shown
        if not self.hashes or len(self.uuids) < 1000:
            sys.exit(f"scan-package.py: {folder} does not have the files of the installer")


class Scan:
    def __init__(self, apple, allowed, private):
        self.apple, self.allowed, self.private = apple, allowed, private
        self.found, self.used, self.libraries, self.files, self.programs = [], {}, {}, 0, 0

    def say(self, name, what):
        self.found.append(f"{name}: {what}")

    def content(self, name, data):
        self.files += 1
        digest = hashlib.sha256(data).hexdigest()
        is_allowed = digest in self.allowed
        if is_allowed:
            self.used.setdefault(digest, []).append(name)
        elif digest in self.apple.hashes:
            self.say(name, f"is {self.apple.hashes[digest]} from Apple's installer (sha256 {digest})")
        if data.startswith(CACHE_MAGIC):
            self.say(name, "is a shared cache")
        for each in slices(data):
            self.programs += 1
            uuid, signature = look_at(each)
            if signature and not is_allowed:
                who = "Apple" if b"Apple Root CA" in signature else "somebody other than Apple"
                self.say(name, f"is signed with a certificate of {who} (sha256 {digest})")
            if uuid in self.apple.uuids and not is_allowed and digest not in self.apple.hashes:
                self.say(name, f"has the UUID of {self.apple.uuids[uuid]} from Apple's installer")
        if data.startswith(b"\x7fELF") or data[:4] in THIN:
            for library in LIBRARY.findall(data):
                self.libraries.setdefault(library.decode(), []).append(name)
        for what, pattern in self.private:
            if pattern.search(data):
                self.say(name, f"has {what}")

    def member(self, name, member, attributes=()):
        """What the header of any file or folder may not have. It has to have these extended attributes, and no others."""
        base = name.rsplit("/", 1)[-1]
        if base == ".DS_Store" or base.startswith("._"):
            self.say(name, "is a file that macOS leaves")
        found = {(key, os.fsencode(value)) for key, value in member.pax_headers.items() if "xattr" in key.lower()}
        if found - set(attributes):
            self.say(name, "has extended attributes: " + ", ".join(sorted(key for key, _ in found)))
        if set(attributes) - found:
            self.say(name, "lacks the capability that it should have")
        if (member.uid, member.gid) != (0, 0) or not {member.uname, member.gname} <= {"", "root"}:
            self.say(name, f"belongs to {member.uname or member.uid}:{member.gname or member.gid}")
        for what, pattern in self.private:
            if pattern.search(os.fsencode(name)) or pattern.search(os.fsencode(member.linkname)):
                self.say(name, f"has {what} in its name or target")


def members(command):
    """The members of the tar file that a command writes, each with the archive to read it from."""
    with subprocess.Popen(command, stdout=subprocess.PIPE) as process:
        with tarfile.open(fileobj=process.stdout, mode="r|") as archive:
            for member in archive:
                yield member, archive
        process.stdout.read()
    if process.returncode:
        sys.exit(f"scan-package.py: {command[0]} failed")


def capability_bytes(name):
    """As the image builder writes it."""
    path = os.path.join(os.path.dirname(__file__), "../../runtime/image.py")
    spec = importlib.util.spec_from_file_location("image", path)
    image = importlib.util.module_from_spec(spec)
    sys.modules["image"] = image
    spec.loader.exec_module(image)
    return image.capability_bytes(name)


def scan_archive(scan, path, name, capabilities):
    """The Darling archive. What it may have in it is not for us to say here, except for what this looks for everywhere."""
    missing = dict(capabilities)
    for member, archive in members(["zstd", "-dcq", "--", path]):
        shown = f"{name}: {member.name}"
        value = missing.pop(member.name.removeprefix(DARLING_ROOT), None)
        scan.member(shown, member, () if value is None else [("SCHILY.xattr.security.capability", value)])
        if member.isreg():
            scan.content(shown, archive.extractfile(member).read())
    for each in missing:
        scan.say(f"{name}: {each}", "is missing, but has a capability in runtime/image.manifest")


def pairs(path):
    with open(path, encoding="utf-8") as file:
        return [line.rstrip("\n").split(None, 1) for line in file if line.strip()]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("deb")
    for name in ("files", "allowed", "capabilities", "apple"):
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--libraries")
    options = parser.parse_args()
    wanted = {path: int(mode, 8) for mode, path in pairs(options.files)}
    folders = {path[:i] for path in wanted for i, char in enumerate(path) if char == "/"}
    private = []
    for line in sys.stdin:
        what, text = line.rstrip("\n").split("\t")
        private.append((what, re.compile(re.escape(os.fsencode(text)))))
    capabilities = {path: capability_bytes(name) for name, path in pairs(options.capabilities)}
    scan = Scan(Apple(options.apple), dict(pairs(options.allowed)), private)

    for member, archive in members(["dpkg-deb", "--ctrl-tarfile", options.deb]):
        name = "DEBIAN/" + member.name.removeprefix("./")
        scan.member(name, member)
        if member.isreg():
            scan.content(name, archive.extractfile(member).read())

    seen = set()
    for member, archive in members(["dpkg-deb", "--fsys-tarfile", options.deb]):
        name = member.name.removeprefix(".").strip("/")
        if not name:
            continue
        scan.member(name, member)
        mode = stat.S_IMODE(member.mode)
        if member.isdir():
            if name not in folders:
                scan.say(name, "is a folder that is not in the list")
            if mode != 0o755:
                scan.say(name, f"has the mode {mode:04o}")
            continue
        seen.add(name)
        if name not in wanted:
            scan.say(name, "is not in the list")
        elif mode != wanted[name]:
            scan.say(name, f"has the mode {mode:04o} and not {wanted[name]:04o}")
        if not member.isreg():
            scan.say(name, "is not a plain file")
        elif name.endswith(".tar.zst"):
            # zstd reads it from a file, as a pipe to it and one from it could wait for each other.
            with tempfile.NamedTemporaryFile() as copy:
                source = archive.extractfile(member)
                while part := source.read(1 << 20):
                    copy.write(part)
                copy.flush()
                scan_archive(scan, copy.name, name.rsplit("/", 1)[-1], capabilities)
        else:
            scan.content(name, archive.extractfile(member).read())
    for name in sorted(set(wanted) - seen):
        scan.say(name, "is missing")

    if options.libraries:
        with open(options.libraries, "w", encoding="utf-8") as file:
            file.writelines(f"{library} {name}\n" for library, names in sorted(scan.libraries.items()) for name in names)
    for digest, names in scan.used.items():
        print(f"allowed: {len(names)} x {scan.allowed[digest]}, like {names[0]}")
    for digest in scan.allowed.keys() - scan.used.keys():
        scan.say("the list of what is allowed", f"has sha256 {digest}, which is not there: {scan.allowed[digest]}")
    print(f"looked at {scan.files} files, with {scan.programs} Mach-O files in them, and {len(scan.apple.hashes)} files and "
          f"{len(scan.apple.uuids)} UUIDs of Apple's")
    for line in scan.found:
        print("NOT ALLOWED: " + line)
    sys.exit(1 if scan.found else 0)


main()
