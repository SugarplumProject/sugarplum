#!/usr/bin/env python3
"""Moves and copies files of a prefix, for prefix.sh. Darling has to be down.

SYSTEM is the folder of the image that Darling lays the prefix over.
prefix-files.py set-aside PREFIX FOLDER SYSTEM PATTERN...
    moves every file of PREFIX that hides one of SYSTEM to the same path in FOLDER, but for those that match a PATTERN. The same for
    what an overlay has in the place of a deleted file. Exits 3 if something could not be looked at or moved, after all the rest was.
    If there is nothing to move, it writes and prints nothing.
    It does not see a folder that hides what the image has in it because the overlay marks it as opaque. That is a folder that was
    deleted and made again
prefix-files.py carry-over OLD NEW SYSTEM USER
    copies what the user has in the prefix OLD, which had the whole system in it, to the new prefix NEW. OLD is only read. If a file of
    it cannot be read, this fails: a file of the user must not be left out without them knowing
"""
import errno
import fcntl
import fnmatch
import os
import shutil
import stat
import sys
from collections.abc import Iterator

# These are the prefix's own, whatever is in there.
NEVER_HIDING = ("Users", "private/var")
FICLONE = 0x40049409
# The exit status if something could not be looked at or moved.
STAYED = 3


def say(text: str) -> None:
    print(f"prefix: {text}", file=sys.stderr)


def is_whiteout(status: os.stat_result) -> bool:
    """What an overlay has in the place of a file that was deleted."""
    return stat.S_ISCHR(status.st_mode) and status.st_rdev == 0


# ---------------------------------------------------------------- set-aside

def kind(root: str, path: str) -> str:
    """What PATH is in ROOT: folder, link or file, and nothing if it is not there."""
    try:
        mode = os.lstat(os.path.join(root, path)).st_mode
    except FileNotFoundError:
        return ""
    return "folder" if stat.S_ISDIR(mode) else "link" if stat.S_ISLNK(mode) else "file"


def hiding(prefix: str, system: str, own: list[str], unknown: list[str]) -> Iterator[str]:
    """The paths in the prefix that hide a file or link of the image, or a whole folder of it. What could not be looked at goes to
    UNKNOWN: one such folder must not keep the rest from being found."""

    def look(folder: str) -> Iterator[str]:
        try:
            names = sorted(os.listdir(os.path.join(prefix, folder)))
        except OSError as error:
            unknown.append(f"{folder or prefix}: {error.strerror}")
            return
        for name in names:
            path = f"{folder}/{name}" if folder else name
            if path in NEVER_HIDING or any(fnmatch.fnmatchcase(path, pattern) for pattern in own):
                continue
            try:
                here, in_image = kind(prefix, path), kind(system, path)
            except OSError as error:
                unknown.append(f"{path}: {error.strerror}")
                continue
            if here == "folder" and in_image == "folder":
                yield from look(path)
            elif here and in_image:
                yield path
            # What is in a folder that the image lacks hides nothing.

    yield from look("")


def set_aside(prefix: str, folder: str, system: str, own: list[str]) -> int:
    unknown: list[str] = []
    paths = list(hiding(prefix, system, own, unknown))
    for each in unknown:
        say(f"could not look at {each}. It may hide a file of the image")
    failed = STAYED if unknown else 0
    for path in paths:
        # From an earlier time with this image.
        target, number = os.path.join(folder, path), 1
        while os.path.lexists(target):
            number += 1
            target = os.path.join(f"{folder}-{number}", path)
        try:
            os.makedirs(os.path.dirname(target), 0o700, exist_ok=True)
            os.rename(os.path.join(prefix, path), target)
        except OSError as error:
            say(f"could not move {path}, which hides the one of the image: {error.strerror}")
            failed = STAYED
        else:
            say(f"moved {path}, which hid the one of the image, to {target}")
    return failed


# ---------------------------------------------------------------- carry-over

class Copier:
    """Copies files with their modes, times, links and extended attributes. No link is followed."""

    def __init__(self, old: str, new: str) -> None:
        self.old, self.new = old, new
        # The files with more than one name, by device and inode.
        self.names: dict[tuple[int, int], str] = {}

    def copy(self, path: str) -> None:
        """PATH, which must not be in the new prefix, with all that is in it."""
        source, target = os.path.join(self.old, path), os.path.join(self.new, path)
        status = os.lstat(source)
        if stat.S_ISDIR(status.st_mode):
            os.mkdir(target, 0o700)
            for name in sorted(os.listdir(source)):
                if not is_caches(f"{path}/{name}"):
                    self.copy(f"{path}/{name}")
        elif stat.S_ISLNK(status.st_mode):
            os.symlink(os.readlink(source), target)
        elif stat.S_ISREG(status.st_mode):
            known = self.names.get((status.st_dev, status.st_ino))
            if known:
                os.link(known, target)
                return
            if status.st_nlink > 1:
                self.names[status.st_dev, status.st_ino] = target
            try:
                copy_content(source, target)
            except OSError as error:
                # A broken disk. Python does not say the file then.
                if error.errno == errno.EIO:
                    error.filename = source
                raise
        else:
            if not is_whiteout(status):
                say(f"left {path} behind, which is neither a file, a folder nor a link")
            return
        # After the content, which changes a folder's time and needs its permissions.
        shutil.copystat(source, target, follow_symlinks=False)


def copy_content(source: str, target: str) -> None:
    with open(os.open(source, os.O_RDONLY | os.O_NOFOLLOW), "rb") as old, open(os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as new:
        try:
            # On some file systems the two can share their blocks, which takes neither time nor space.
            fcntl.ioctl(new.fileno(), FICLONE, old.fileno())
        except OSError as error:
            if error.errno in (errno.EIO, errno.ENOSPC, errno.EDQUOT):
                raise
            shutil.copyfileobj(old, new, 1 << 20)


def is_caches(path: str) -> bool:
    """Users/NAME/Library/Caches and Library/Caches. They can be of files that are different now."""
    parts = path.split("/")
    return parts[-2:] == ["Library", "Caches"] and (len(parts) == 2 or (len(parts) == 4 and parts[0] == "Users"))


def carry_over(old: str, new: str, system: str, user: str) -> None:
    copier = Copier(old, new)

    def remove(path: str) -> None:
        if kind(new, path) == "folder":
            shutil.rmtree(os.path.join(new, path))
        elif kind(new, path):
            os.unlink(os.path.join(new, path))

    def take(path: str) -> None:
        # The folder it is in can be only in the image. Then the prefix gets one of its own over that.
        os.makedirs(os.path.dirname(os.path.join(new, path)), 0o755, exist_ok=True)
        copier.copy(path)
        say(f"carried over {path}")

    def names(path: str) -> list[str]:
        # The two folders that a link could lead elsewhere from. The user's own is written to by scripts outside Darling, too.
        if kind(old, path) not in ("", "folder"):
            sys.exit(f"prefix: {os.path.join(old, path)} is not a folder")
        return sorted(os.listdir(os.path.join(old, path))) if kind(old, path) else []

    # The users' folders take the place of what Darling has just made. All that the user has is in there.
    names(f"Users/{user}")
    for name in names("Users"):
        remove(f"Users/{name}")
        take(f"Users/{name}")

    def merge(path: str, old_wins: bool) -> None:
        """What neither the new prefix nor the image has, or with OLD_WINS all of it. All folders above PATH are in both."""
        if is_caches(path) or is_whiteout(os.lstat(os.path.join(old, path))):
            return
        there = kind(new, path) or kind(system, path)
        if not there:
            take(path)
        elif there == "folder" and kind(old, path) == "folder":
            for name in names(path):
                merge(f"{path}/{name}", old_wins)
        elif old_wins:
            remove(path)
            take(path)

    for path, old_wins in (("Library/Preferences", True), ("Applications", False), ("Library", False), ("opt", False), ("usr/local", False)):
        if not kind(old, path):
            continue
        parent = os.path.dirname(path)
        if parent and kind(old, parent) != "folder":
            continue
        merge(path, old_wins)


if __name__ == "__main__":
    command, *arguments = sys.argv[1:]
    try:
        if command == "set-aside":
            sys.exit(set_aside(arguments[0], arguments[1], arguments[2], arguments[3:]))
        else:
            carry_over(*arguments)
    except OSError as error:
        if command == "carry-over" and str(error.filename or "").startswith(arguments[0] + "/"):
            sys.exit(f"prefix: cannot read {error.filename}: {error.strerror}. Make it readable, or move it out of {arguments[0]}, and log in again")
        sys.exit(f"prefix: {error}")
