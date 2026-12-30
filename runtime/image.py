#!/usr/bin/env python3
"""Makes the system images that the Mac apps run from.

image.py id --payload DIR --apple DIR
    prints the ID of the image that these files give: the same files always have the same ID
image.py build --payload DIR --apple DIR --out NEW [--previous IMAGE]
    makes that image in the folder NEW, which has to be empty or missing. Nobody else may be able to enter it before it is done.
    What is the same in the image IMAGE becomes a hard link to the file there, and only what differs is written
image.py verify IMAGE [--progress]
    compares an image with what its image.json says. Names each difference, and exits 1 if there is one. With --progress it also prints
    `progress DONE TOTAL` now and then, in bytes

image.manifest, beside this file, says what is in an image. DIR are the folders of our files and of Apple's (paths.sh).
An image has two files beside Darling's folders. image.json says what the image was made from and what is in it. image-inputs.json
is for the next build alone: what was in the archive and in Apple's trees, so that it need not read them again if they are the same.

An existing file is never opened for writing here and never gets another mode or owner, because it can be a hard link into an
image that is in use. Everything is written to a new file, which then gets its name.
Without root the files belong to whoever runs this, and have neither the setuid bit nor capabilities. image.json says so.
"""
import argparse
import hashlib
import json
import os
import plistlib
import re
import shlex
import shutil
import stat
import struct
import subprocess
import sys
import tarfile
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from typing import Any, BinaryIO

FORMAT = 1
RECORD, INPUTS = "image.json", "image-inputs.json"
# Darling's system directory in an image.
SYSTEM = "libexec/darling"
# The bits in Linux's sets of capabilities.
CAPABILITIES = {"cap_sys_admin+ep": 21}
# The attribute that has those of a file.
CAPABILITY = "security.capability"


class Refused(Exception):
    """The image cannot be made, or is not what it says."""


@dataclass
class Entry:
    """A file, folder or link in an image or in one of its inputs."""

    type: str
    mode: int = 0o755
    sha256: str = ""
    size: int = 0
    target: str = ""
    capability: str = ""
    mtime: int = 0
    # The input that it came from, as the manifest names it.
    source: str = ""
    # The content, or the name in the archive or tree that has it.
    content: bytes | None = None
    name: str = ""

    def record(self) -> dict[str, Any]:
        if self.type == "link":
            return {"type": "link", "target": self.target, "from": self.source}
        kept: dict[str, Any] = {"type": self.type, "mode": f"{self.mode:04o}"}
        if self.type == "file":
            kept |= {"sha256": self.sha256, "size": self.size}
        if self.capability:
            kept["capability"] = self.capability
        return kept | {"from": self.source}


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def hash_file(path: str) -> str:
    with open(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def file_mode(mode: int) -> int:
    """Files differ only in whether they can be run. Everything else, such as a setuid bit, has to be in the manifest."""
    return 0o755 if mode & 0o100 else 0o644


# ---------------------------------------------------------------- the manifest

@dataclass
class Line:
    number: int
    kind: str
    words: list[str]
    options: dict[str, str]

    @property
    def text(self) -> str:
        return " ".join([self.kind, *self.words, *(f"{name}={value}" for name, value in self.options.items())])


# How many words each kind of line has, and the options that it can have.
KINDS: dict[str, tuple[int, set[str]]] = {
    "archive": (2, set()),
    "tree": (2, set()),
    "overlay": (2, set()),
    "file": (3, {"thin", "sha256"}),
    "job": (2, {"label", "was", "run", "log", "remove"}),
    "link": (2, set()),
    "folder": (1, set()),
    "frameworks": (0, set()),
    "mode": (2, set()),
    "capability": (2, set()),
    "require": (1, {"sha256", "from"}),
}


def read_manifest(path: str) -> list[Line]:
    lines = []
    with open(path, encoding="utf-8") as stream:
        for number, text in enumerate(stream, 1):
            words = shlex.split(text, comments=True)
            if not words:
                continue
            kind, *rest = words
            if kind not in KINDS:
                raise Refused(f"{path}:{number}: there is no kind of line named {kind}")
            count, known = KINDS[kind]
            options = {name: value for name, _, value in (word.partition("=") for word in rest[count:])}
            if len(rest) < count or not options.keys() <= known:
                raise Refused(f"{path}:{number}: a line of the kind {kind} is not written like this")
            lines.append(Line(number, kind, rest[:count], options))
    return lines


def image_path(path: str) -> str:
    """Where PATH of the manifest is in the image. It is one that the apps see if it starts with a slash."""
    inside = f"{SYSTEM}{path}" if path.startswith("/") else path
    return safe_name(inside)


def safe_name(name: str) -> str:
    """NAME without a trailing slash, or "" for the folder itself."""
    parts = [part for part in name.split("/") if part != "."]
    if parts and parts[-1] == "":
        parts.pop()
    if name.startswith("/") or ".." in parts or "" in parts:
        raise Refused(f"{name!r} is not a name inside a folder")
    return "/".join(parts)


# ---------------------------------------------------------------- the inputs

def walk_tree(top: str) -> Iterator[tuple[str, str, os.stat_result]]:
    """The folders, files and links in TOP, in the order that the signatures in the .sig files are made in."""

    def unreadable(error: OSError) -> None:
        raise error

    for folder, folders, files in os.walk(top, onerror=unreadable):
        folders.sort()
        yield os.path.relpath(folder, top), folder, os.lstat(folder)
        for name in sorted(files + [each for each in folders if os.path.islink(os.path.join(folder, each))]):
            if name != ".DS_Store":
                path = os.path.join(folder, name)
                yield os.path.relpath(path, top), path, os.lstat(path)


def read_tree(top: str, keep: Callable[[str, BinaryIO], tuple[str, int]] | None = None) -> tuple[str, dict[str, Entry]]:
    """The signature of the tree TOP, and what is in it. KEEP gets each file's name and content, and returns its hash and size."""
    if not os.path.isdir(top):
        raise Refused(f"{top} is not a folder")
    signature, listing = hashlib.sha256(), {}
    for name, path, status in walk_tree(top):
        if stat.S_ISDIR(status.st_mode):
            signature.update(f"D {name}\0".encode())
            if name != ".":
                listing[name] = Entry("folder")
        elif stat.S_ISLNK(status.st_mode):
            target = os.readlink(path)
            signature.update(f"L {name}\0{target}\0".encode())
            listing[name] = Entry("link", target=target)
        elif stat.S_ISREG(status.st_mode):
            if keep:
                with open(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as stream:
                    digest, size = keep(name, stream)
            else:
                digest, size = hash_file(path), status.st_size
            signature.update(f"F {name}\0{int(bool(status.st_mode & 0o100))}\0{digest}\0".encode())
            listing[name] = Entry("file", file_mode(status.st_mode), digest, size, mtime=int(status.st_mtime))
        else:
            raise Refused(f"{path} is neither a file, a folder nor a link")
    return signature.hexdigest(), listing


def read_archive(path: str, prefix: str, keep: Callable[[str, BinaryIO], tuple[str, int]]) -> dict[str, Entry]:
    """What is in the archive PATH, whose names all start with PREFIX. KEEP is as for read_tree."""
    listing = {}
    try:
        unpacker = subprocess.Popen(["zstd", "-dc", "--", path], stdout=subprocess.PIPE)
    except FileNotFoundError:
        raise Refused("zstd is not installed, which unpacks Darling") from None
    try:
        with unpacker, tarfile.open(fileobj=unpacker.stdout, mode="r|", encoding="utf-8") as archive:
            for member in archive:
                name = safe_name(member.name)
                if name + "/" == prefix and member.isdir():
                    continue
                if not name.startswith(prefix):
                    raise Refused(f"{path}: {member.name} is not in {prefix}")
                name = name.removeprefix(prefix)
                if member.isdir():
                    listing[name] = Entry("folder")
                elif member.issym():
                    listing[name] = Entry("link", target=member.linkname)
                elif member.isreg():
                    stream = archive.extractfile(member)
                    assert stream
                    digest, size = keep(name, stream)
                    listing[name] = Entry("file", file_mode(member.mode), digest, size, mtime=int(member.mtime))
                else:
                    raise Refused(f"{path}: {member.name} is neither a file, a folder nor a link")
            # What is behind the last file, or zstd would fail as it cannot write it.
            while unpacker.stdout and unpacker.stdout.read(1 << 20):
                pass
    except tarfile.TarError as error:
        raise Refused(f"could not unpack {path}: {error}") from None
    if unpacker.returncode:
        raise Refused(f"zstd could not unpack {path}")
    return listing


class Inputs:
    """The files that the manifest names, by the names it has for them."""

    def __init__(self, payload: str, apple: str) -> None:
        self.folders = {"payload": payload, "apple": apple}
        self.contents: dict[str, bytes] = {}

    def path(self, source: str) -> str:
        folder, colon, name = source.partition(":")
        if not colon or folder not in self.folders:
            raise Refused(f"{source} is not in one of {', '.join(self.folders)}")
        return os.path.join(self.folders[folder], safe_name(name))

    def content(self, source: str) -> bytes:
        """A single file. None of those that the manifest names may be empty."""
        if source not in self.contents:
            path = self.path(source)
            try:
                with open(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as stream:
                    self.contents[source] = stream.read()
            except OSError as error:
                raise Refused(f"cannot read {path}: {error.strerror}") from None
            if not self.contents[source]:
                raise Refused(f"{path} is empty")
        return self.contents[source]

    def tree_signature(self, source: str) -> str:
        path = self.path(source)
        if not os.path.exists(path + ".sig"):
            return read_tree(path)[0]
        signature = self.content(source + ".sig").decode().strip()
        if not re.fullmatch("[0-9a-f]{64}", signature):
            raise Refused(f"{path}.sig is not the signature of a tree")
        return signature

    def overlay(self, source: str) -> dict[str, int]:
        """The files of ours in a folder, with their modes. There must be nothing else in it."""
        files = {}
        for name, path, status in walk_tree(self.path(source)):
            if stat.S_ISREG(status.st_mode):
                files[name] = file_mode(status.st_mode)
            elif not stat.S_ISDIR(status.st_mode):
                raise Refused(f"{path} is neither a file nor a folder")
        if not files:
            raise Refused(f"{self.path(source)} has no files")
        return files

    def hashes(self, lines: list[Line]) -> tuple[dict[str, str], str]:
        """The hash of each input, and the ID of the image."""
        found: dict[str, str] = {}
        modes = []
        for line in lines:
            source = line.words[0] if line.words else ""
            if line.kind == "archive":
                found[source] = hash_file(self.path(source))
            elif line.kind == "tree":
                found[source] = self.tree_signature(source)
            elif line.kind == "overlay":
                for name, mode in self.overlay(source).items():
                    found[f"{source}/{name}"] = sha256(self.content(f"{source}/{name}"))
                    modes.append(f"{mode:o} {source}/{name}")
            elif line.kind == "file" or (line.kind == "job" and not source.startswith("darling:")):
                found[source] = sha256(self.content(source))
        here = os.path.abspath(__file__)
        parts = [f"format {FORMAT}", f"manifest {hash_file(manifest_path())}", f"builder {hash_file(here)}"]
        parts += sorted(f"{digest} {name}" for name, digest in found.items()) + sorted(modes)
        return found, sha256("\n".join(parts).encode())[:16]


def manifest_path() -> str:
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "image.manifest")


def thin(data: bytes, source: str) -> bytes:
    """The Intel part of a universal file, as `lipo -thin x86_64` takes it, or DATA if it has no other."""
    intel = (0x01000007, 3)  # CPU_TYPE_X86_64, CPU_SUBTYPE_X86_64_ALL
    magic = data[:4]
    if magic == b"\xcf\xfa\xed\xfe":
        kind, subtype = struct.unpack_from("<2I", data, 4)
        if (kind, subtype & 0xFFFFFF) == intel:
            return data
    elif magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        layout = ">5I" if magic == b"\xca\xfe\xba\xbe" else ">2I2Q2I"
        (count,) = struct.unpack_from(">I", data, 4)
        for index in range(count):
            kind, subtype, offset, size, *_ = struct.unpack_from(layout, data, 8 + index * struct.calcsize(layout))
            if (kind, subtype & 0xFFFFFF) == intel:
                if offset + size > len(data):
                    break
                return data[offset:offset + size]
    raise Refused(f"{source} has no Intel part")


def change_job(line: Line, source: bytes) -> bytes:
    """The launchd job that LINE makes of the one in SOURCE."""

    def check(condition: bool, what: str) -> None:
        if not condition:
            raise Refused(f"{line.words[0]} is not the job that the manifest expects: {what}")

    job, options = plistlib.loads(source), line.options
    check(job.get("Label") == options["label"], f"its label is {job.get('Label')}")
    if "was" in options:
        program = [job["Program"]] if "Program" in job else job.get("ProgramArguments")
        both = "Program" in job and "ProgramArguments" in job
        check(program == options["was"].split(",") and not both, f"it runs {program}")
    for removed in filter(None, options.get("remove", "").split(",")):
        key, equals, value = removed.partition("=")
        *folders, name = key.split("/")
        place = job
        for folder in folders:
            check(isinstance(place.get(folder), dict), f"it has no {folder}")
            place = place[folder]
        check(name in place and (not equals or place[name] == value), f"it has no {removed}")
        del place[name]
    job.pop("Program", None)
    job["ProgramArguments"] = options["run"].split(",")
    job["StandardOutPath"] = job["StandardErrorPath"] = options["log"]
    return plistlib.dumps(job)


# ---------------------------------------------------------------- building

class Layout:
    """What is in an image, by path. What is put there later takes the place of what was there."""

    def __init__(self) -> None:
        self.entries: dict[str, Entry] = {}

    def put(self, path: str, entry: Entry) -> None:
        parent = path
        while parent := parent.rpartition("/")[0]:
            above = self.entries.get(parent)
            if above and above.type == "folder":
                break
            if above:
                raise Refused(f"{path} leads through {parent}, which is a {above.type}")
        # The folders that are not there yet.
        missing = path.rpartition("/")[0]
        while missing and missing not in self.entries:
            self.entries[missing] = Entry("folder", source=entry.source)
            missing = missing.rpartition("/")[0]
        old = self.entries.get(path)
        if old and old.type == "folder" and entry.type != "folder":
            # As in an overlay: a file hides the whole folder below it.
            for below in [each for each in self.entries if each.startswith(path + "/")]:
                del self.entries[below]
        self.entries[path] = entry


class Previous:
    """The image that files are taken from, if there is one."""

    def __init__(self, image: str | None) -> None:
        self.image = image
        self.paths: dict[str, dict[str, Any]] = {}
        self.inputs: dict[str, Any] = {}
        if not image:
            return
        # What was found out about its files: they are read once, not each time that the image is composed.
        self.intact: dict[str, bool] = {}
        try:
            record = read_record(image)
            self.paths = record["paths"]
        except (Refused, KeyError) as error:
            # That image is broken, but nothing of it is needed.
            print(f"image.py: taking nothing from the image before: {error}", file=sys.stderr)
            return
        try:
            with open(os.path.join(image, INPUTS), "rb") as stream:
                content = stream.read()
            # The folders, links and modes that it names are taken from it as they are.
            if sha256(content) != record.get(INPUTS):
                return
            inputs = json.loads(content)
        except (OSError, ValueError):
            return
        # Another version of this file can read an archive in another way.
        if inputs.get("builder") == hash_file(os.path.abspath(__file__)):
            self.inputs = inputs

    def listing(self, source: str, digest: str) -> dict[str, Entry] | None:
        known = self.inputs.get("listings", {}).get(source)
        if not known or known["hash"] != digest:
            return None
        return {name: Entry(**entry) for name, entry in known["entries"].items()}

    def has(self, path: str, entry: Entry) -> bool:
        """Whether PATH in the image is this file, and still is as its record says. A link to one that was damaged would pass the
        damage on to every later image."""
        record = self.paths.get(path)
        if not record or {**record, "from": entry.source} != entry.record():
            return False
        if path not in self.intact:
            self.intact[path] = self.is_intact(os.path.join(self.image or "", path), entry)
        return self.intact[path]

    @staticmethod
    def is_intact(path: str, entry: Entry) -> bool:
        try:
            status = os.lstat(path)
            return (stat.S_ISREG(status.st_mode) and stat.S_IMODE(status.st_mode) == entry.mode
                    and status.st_size == entry.size and status.st_uid == os.geteuid() and (status.st_uid or not status.st_gid)
                    and capability_of(path) == capability_bytes(entry.capability) and hash_file(path) == entry.sha256)
        except OSError:
            return False


class Build:
    def __init__(self, inputs: Inputs, lines: list[Line], out: str, previous: Previous) -> None:
        self.inputs, self.lines, self.out, self.previous = inputs, lines, out, previous
        self.hashes, self.id = inputs.hashes(lines)
        self.root = os.geteuid() == 0
        self.staging = os.path.join(out, ".staging")
        # What was in each archive and tree, and the files of those that were read: they wait in the staging folder.
        self.listings: dict[str, dict[str, Entry]] = {}
        self.staged: dict[tuple[str, str], str] = {}
        self.count = 0
        # How many times an archive or a tree was read.
        self.reads = 0
        # The result of each job that is made from one of Darling's, which is not in an image itself, and what it was made from.
        self.jobs: dict[str, dict[str, Any]] = {}

    def stage(self, stream: BinaryIO | None, data: bytes = b"") -> tuple[str, str, int]:
        """Writes a new file in the staging folder. Returns its path, hash and size."""
        self.count += 1
        path, digest, size = os.path.join(self.staging, str(self.count)), hashlib.sha256(), 0
        with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as file:
            while block := stream.read(1 << 20) if stream else data:
                file.write(block)
                digest.update(block)
                size += len(block)
                if not stream:
                    break
        return path, digest.hexdigest(), size

    def read(self, line: Line) -> None:
        """Reads an archive or a tree, and stages all its files."""
        source = line.words[0]
        self.reads += 1

        def keep(name: str, stream: BinaryIO) -> tuple[str, int]:
            self.staged[source, name], digest, size = self.stage(stream)
            return digest, size

        if line.kind == "archive":
            self.listings[source] = read_archive(self.inputs.path(source), safe_name(line.words[1]) + "/", keep)
        else:
            signature, self.listings[source] = read_tree(self.inputs.path(source), keep)
            if signature != self.hashes[source]:
                raise Refused(f"{self.inputs.path(source)} is not the tree that its .sig file is the signature of")

    def listing(self, line: Line) -> dict[str, Entry]:
        source = line.words[0]
        if source not in self.listings:
            known = self.previous.listing(source, self.hashes[source])
            if known is None:
                self.read(line)
            else:
                self.listings[source] = known
        return self.listings[source]

    def job(self, line: Line, archive: Line | None) -> Entry:
        source = line.words[0]
        if not source.startswith("darling:"):
            return self.file(change_job(line, self.inputs.content(source)), 0o644, source)
        # One of Darling's jobs, as it is in the archive.
        if not archive:
            raise Refused(f"{source} comes before the archive that it is in")
        name = image_path(source.removeprefix("darling:"))
        original = self.listing(archive).get(name)
        if not original or original.type != "file":
            raise Refused(f"Darling has no {name}")
        known = self.previous.inputs.get("jobs", {}).get(line.text)
        if known and known["original"] == original.sha256 and (archive.words[0], name) not in self.staged:
            entry = Entry("file", 0o644, known["sha256"], known["size"], source=archive.words[0], name=name)
        else:
            if (archive.words[0], name) not in self.staged:
                self.read(archive)
            with open(self.staged[archive.words[0], name], "rb") as stream:
                entry = self.file(change_job(line, stream.read()), 0o644, archive.words[0])
        self.jobs[line.text] = {"original": original.sha256, "sha256": entry.sha256, "size": entry.size}
        return entry

    @staticmethod
    def file(content: bytes, mode: int, source: str) -> Entry:
        return Entry("file", mode, sha256(content), len(content), source=source, content=content)

    def compose(self) -> dict[str, Entry]:
        """Goes through the manifest, and returns what is in the image."""
        layout, archive, checks = Layout(), None, []
        for line in self.lines:
            words, options = line.words, line.options
            if line.kind in ("archive", "tree"):
                into = image_path(words[1]) if line.kind == "tree" else ""
                if line.kind == "archive":
                    archive = line
                for name, entry in self.listing(line).items():
                    placed = Entry(**{**vars(entry), "source": words[0], "name": name})
                    layout.put(f"{into}/{name}" if into else name, placed)
            elif line.kind == "overlay":
                into = image_path(words[1])
                for name, mode in self.inputs.overlay(words[0]).items():
                    source = f"{words[0]}/{name}"
                    layout.put(f"{into}/{name}", self.file(self.inputs.content(source), mode, source))
            elif line.kind == "file":
                content = self.inputs.content(words[0])
                if "thin" in options:
                    content = thin(content, words[0])
                if options.get("sha256", sha256(content)) != sha256(content):
                    raise Refused(f"{words[0]} is another file than the manifest expects, with the hash {sha256(content)}")
                layout.put(image_path(words[1]), self.file(content, int(words[2], 8), words[0]))
            elif line.kind == "job":
                layout.put(image_path(words[1]), self.job(line, archive))
            elif line.kind == "link":
                layout.put(image_path(words[1]), Entry("link", target=words[0], source="link"))
            elif line.kind == "folder":
                layout.put(image_path(words[0]), Entry("folder", source="folder"))
            elif line.kind == "frameworks":
                link_frameworks(layout, archive.words[0] if archive else "")
            elif line.kind in ("mode", "capability"):
                entry = layout.entries.get(image_path(words[1]))
                if not entry or entry.type == "link":
                    raise Refused(f"there is no {words[1]} that could get {words[0]}")
                if line.kind == "mode":
                    entry.mode = int(words[0], 8)
                elif words[0] in CAPABILITIES:
                    entry.capability = words[0]
                else:
                    raise Refused(f"{words[0]} is not one of the known capabilities")
            elif line.kind == "require":
                checks.append(line)
        for line in checks:
            check_requirement(layout, line)
        if not self.root:
            for entry in layout.entries.values():
                entry.mode, entry.capability = entry.mode & 0o1777, ""
        return layout.entries

    def write(self, path: str, entry: Entry) -> None:
        """Puts a new file in the image."""
        if entry.content is not None:
            staged, *_ = self.stage(None, entry.content)
        else:
            staged = self.staged.pop((entry.source, entry.name))
        os.chmod(staged, entry.mode)
        # Last, as another owner or a change of the content takes it away.
        if entry.capability:
            os.setxattr(staged, CAPABILITY, capability_bytes(entry.capability))
        if entry.mtime:
            os.utime(staged, (entry.mtime, entry.mtime))
        os.rename(staged, os.path.join(self.out, path))

    def run(self) -> None:
        os.makedirs(self.out, 0o700, exist_ok=True)
        if os.listdir(self.out):
            raise Refused(f"{self.out} is not empty")
        os.mkdir(self.staging, 0o700)
        archives = {line.words[0]: line for line in self.lines if line.kind in ("archive", "tree")}
        while True:
            reads = self.reads
            entries = self.compose()
            if self.reads != reads:
                # Again, now that the archive's files are here. A job that came before the reading was taken as known, and only its
                # original is staged, under the job's name: write() would put that in the image.
                continue
            files = {path: entry for path, entry in entries.items() if entry.type == "file"}
            linked = {path for path, entry in files.items() if self.previous.has(path, entry)}
            # The archives and trees that were not read, as they are the same, but that have a file which the image lacks.
            unread = {entry.source for path, entry in files.items()
                      if path not in linked and entry.content is None and (entry.source, entry.name) not in self.staged}
            if not unread:
                break
            for source in unread:
                self.read(archives[source])
        for path, entry in sorted(entries.items()):
            place = os.path.join(self.out, path)
            if entry.type == "folder":
                os.mkdir(place)
                os.chmod(place, entry.mode)
            elif entry.type == "link":
                os.symlink(entry.target, place)
            elif path in linked:
                os.link(os.path.join(self.previous.image or "", path), place, follow_symlinks=False)
            else:
                self.write(path, entry)
        shutil.rmtree(self.staging)
        self.write_json(INPUTS, {
            "builder": hash_file(os.path.abspath(__file__)), "jobs": self.jobs,
            "listings": {source: {"hash": self.hashes[source], "entries": {name: listed(entry) for name, entry in listing.items()}}
                         for source, listing in self.listings.items()},
        })
        # The ID comes first, for prefix.sh, which looks only at the start of the file.
        self.write_json(RECORD, {
            "format": FORMAT, "id": self.id, "root": self.root,
            "left out": [] if self.root else ["owner", "setuid", "capabilities"],
            INPUTS: hash_file(os.path.join(self.out, INPUTS)),
            "inputs": self.hashes, "paths": {path: entry.record() for path, entry in sorted(entries.items())},
        })
        print(f"image {self.id}: {len(files)} files, {len(files) - len(linked)} of them new, {len(linked)} from the previous image")

    def write_json(self, name: str, content: dict[str, Any]) -> None:
        path = os.path.join(self.out, name)
        with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644), "w", encoding="utf-8") as stream:
            # Not json.dump, which takes several times as long for this much.
            stream.write(json.dumps(content))


def capability_bytes(name: str) -> bytes:
    """What a file with this capability has as its attribute, and nothing for none."""
    # struct vfs_cap_data, version 2, with the bit that makes it effective.
    return struct.pack("<5I", 0x02000001, 1 << CAPABILITIES[name], 0, 0, 0) if name else b""


def capability_of(path: str) -> bytes:
    # Python has these only on Linux.
    if not hasattr(os, "listxattr") or CAPABILITY not in os.listxattr(path, follow_symlinks=False):
        return b""
    return os.getxattr(path, CAPABILITY, follow_symlinks=False)


def listed(entry: Entry) -> dict[str, Any]:
    """An entry of an archive or a tree, with what is not the default."""
    default = Entry(entry.type)
    return {name: value for name, value in vars(entry).items() if name == "type" or value != getattr(default, name)}


def link_frameworks(layout: Layout, darling: str) -> None:
    """Gives the frameworks that got a Versions/X/Resources folder the links Versions/Current -> X and Resources ->
    Versions/Current/Resources, unless they came with links of their own. Those of Darling's do not count: they can lead to
    another version."""

    def ours(path: str) -> bool:
        entry = layout.entries.get(path)
        return bool(entry) and entry.source != darling

    for path in sorted(layout.entries):
        found = re.fullmatch(rf"({re.escape(SYSTEM)}/System/Library/.*\.framework)/Versions/([^/]+)/Resources", path)
        if found and ours(path) and layout.entries[path].type == "folder":
            framework, version = found.groups()
            if not ours(f"{framework}/Versions/Current"):
                layout.put(f"{framework}/Versions/Current", Entry("link", target=version, source="frameworks"))
            if not ours(f"{framework}/Resources"):
                layout.put(f"{framework}/Resources", Entry("link", target="Versions/Current/Resources", source="frameworks"))


def check_requirement(layout: Layout, line: Line) -> None:
    entry = layout.entries.get(image_path(line.words[0]))
    if not entry or entry.type != "file" or not entry.size:
        raise Refused(f"{line.words[0]} is missing or empty")
    if line.options.get("sha256", entry.sha256) != entry.sha256:
        raise Refused(f"{line.words[0]} is another file than the manifest expects, with the hash {entry.sha256}")
    if line.options.get("from", entry.source) != entry.source:
        raise Refused(f"{line.words[0]} is from {entry.source}, and has to be from {line.options['from']}")


# ---------------------------------------------------------------- an image that is there

def read_record(image: str) -> dict[str, Any]:
    path = os.path.join(image, RECORD)
    try:
        with open(path, encoding="utf-8") as stream:
            record = json.load(stream)
    except (OSError, ValueError) as error:
        raise Refused(f"{image} is not an image of ours: {error}") from None
    if record.get("format") != FORMAT:
        raise Refused(f"{path} has the format {record.get('format')}, and this knows only {FORMAT}")
    return record


def verify(image: str, progress: bool) -> int:
    """Prints what is not as image.json says, and returns how much that is."""
    record = read_record(image)
    left, differences = dict(record["paths"]), []
    done, shown, total = 0, 0, sum(expected.get("size", 0) for expected in left.values())

    def look(folder: str) -> None:
        nonlocal done, shown
        with os.scandir(os.path.join(image, folder)) as found:
            for each in sorted(found, key=lambda one: one.name):
                path = f"{folder}/{each.name}" if folder else each.name
                if path in (RECORD, INPUTS):
                    continue
                expected = left.pop(path, None)
                if expected is None:
                    differences.append(f"{path} is not in image.json")
                    continue
                differences.extend(f"{path}: {what}" for what in compare(each, expected, record["root"]))
                done += expected.get("size", 0)
                if progress and (done - shown) * 100 >= total > 0:
                    shown = done
                    print(f"progress {done} {total}", flush=True)
                if each.is_dir(follow_symlinks=False):
                    look(path)

    look("")
    differences += [f"{path} is missing" for path in left]
    # Images from before this was in the record have none to compare it with.
    try:
        if INPUTS in record and hash_file(os.path.join(image, INPUTS)) != record[INPUTS]:
            differences.append(f"{INPUTS}: has another content")
    except OSError as error:
        differences.append(f"{INPUTS}: {error.strerror}")
    for difference in differences:
        print(difference)
    return len(differences)


def compare(found: "os.DirEntry[str]", expected: dict[str, Any], root: bool) -> Iterator[str]:
    status = found.stat(follow_symlinks=False)
    kinds = {stat.S_IFDIR: "folder", stat.S_IFREG: "file", stat.S_IFLNK: "link"}
    kind = kinds.get(stat.S_IFMT(status.st_mode), "special file")
    if kind != expected["type"]:
        yield f"is a {kind}, not a {expected['type']}"
        return
    if root and (status.st_uid or status.st_gid):
        yield f"belongs to {status.st_uid}:{status.st_gid}, not to root"
    if kind == "link":
        if (target := os.readlink(found.path)) != expected["target"]:
            yield f"leads to {target}, not to {expected['target']}"
        return
    if (mode := f"{stat.S_IMODE(status.st_mode):04o}") != expected["mode"]:
        yield f"has the mode {mode}, not {expected['mode']}"
    if kind == "file":
        if hash_file(found.path) != expected["sha256"]:
            yield "has another content"
        if hasattr(os, "listxattr"):
            has, wanted = capability_of(found.path), expected.get("capability", "")
            if has != capability_bytes(wanted):
                yield f"lacks {wanted}" if wanted else "has a capability"


def main() -> int:
    parser = argparse.ArgumentParser(description="Makes the system images that the Mac apps run from.")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("id", "build"):
        command = commands.add_parser(name)
        command.add_argument("--payload", required=True)
        command.add_argument("--apple", required=True)
    command.add_argument("--out", required=True)
    command.add_argument("--previous")
    command = commands.add_parser("verify")
    command.add_argument("image")
    command.add_argument("--progress", action="store_true")
    arguments = parser.parse_args()
    os.umask(0o022)
    try:
        if arguments.command == "verify":
            return 1 if verify(arguments.image, arguments.progress) else 0
        inputs, lines = Inputs(arguments.payload, arguments.apple), read_manifest(manifest_path())
        if arguments.command == "id":
            print(inputs.hashes(lines)[1])
        else:
            Build(inputs, lines, arguments.out, Previous(arguments.previous)).run()
    except (Refused, OSError) as error:
        print(f"image.py: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
