#!/usr/bin/env python3
"""Adjusts Big Sur's shared cache once, so that all programs can share it.

cache.py adjust FILE
    adjusts FILE in place. Only for a copy that nobody uses yet: if this is cut short, the file is of no use
cache.py is-adjusted FILE
    exits 0 if nothing in FILE is left to adjust, and 3 if something is
cache.py --self-test

The data part of the cache has pointers in a packed form. dyld unpacks those of all pages when a program starts, which gives every
program about 200 MB of its own. Our dyld maps the cache at the address that it was made for, so the result is the same each time.
This writes that result into the file. Then it marks each page as one that has nothing to adjust, which is a mark of Apple's format
that dyld knows. So dyld writes to none of them, and Linux shares them until a program does.

At another address the pointers would be wrong now, and nothing would adjust them. dyld picks one at random unless Darling says that the
system is Apple's own (csr-active-config). So the header says now that the cache cannot be moved.

The marks are written last. The layout is in Apple's dyld, in dyld_cache_format.h: dyld_cache_mapping_and_slide_info and
dyld_cache_slide_info2.
"""
import mmap
import os
import struct
import sys
import tempfile
from collections.abc import Iterator

MAGIC = b"dyld_v1  x86_64\0"
# Where the header says where the list of the mappings is, and how many there are.
MAPPINGS = 0x138
# How far the cache can be moved.
MAX_SLIDE = 0xF0
MAPPING = struct.Struct("<QQQQQQII")
SLIDE_INFO = struct.Struct("<IIIIIIQQ")
POINTER = struct.Struct("<Q")
PAGE = 4096
# What the table has for a page: nothing to adjust, or a list in the second table, whose last entry has the END.
NO_REBASE, EXTRA, END, INDEX = 0x4000, 0x8000, 0x8000, 0x3FFF


class Wrong(Exception):
    """The file is no such cache, or a damaged one."""


class Part:
    """A mapping whose pages have pointers to adjust."""

    def __init__(self, cache: mmap.mmap, offset: int, size: int, info: int) -> None:
        version, page, starts, count, extras, extra_count, self.delta_mask, self.add = SLIDE_INFO.unpack_from(cache, info)
        if version != 2 or page != PAGE or count * PAGE > size or not self.delta_mask:
            raise Wrong("it has a table that this does not know")
        self.cache, self.offset, self.table = cache, offset, info + starts
        self.starts = struct.unpack_from(f"<{count}H", cache, self.table)
        self.extras = struct.unpack_from(f"<{extra_count}H", cache, info + extras)

    def is_adjusted(self) -> bool:
        return all(start == NO_REBASE for start in self.starts)

    def chains(self, start: int) -> Iterator[int]:
        """Where in the page each of its chains of pointers begins."""
        if start == NO_REBASE:
            return
        if not start & EXTRA:
            yield start * 4
            return
        index = start & INDEX
        while True:
            extra = self.extras[index]
            yield (extra & INDEX) * 4
            if extra & END:
                return
            index += 1

    def adjust(self) -> None:
        mask, values, add = self.delta_mask, ~self.delta_mask & (1 << 64) - 1, self.add
        # A pointer says in these bits how many times four bytes further on the next one is.
        shift = (mask & -mask).bit_length() - 3
        read, write = POINTER.unpack_from, POINTER.pack_into
        for number, start in enumerate(self.starts):
            if start == NO_REBASE:
                continue
            begin = self.offset + number * PAGE
            # The last pointer can reach into the next page.
            page = bytearray(self.cache[begin : begin + PAGE + 4])
            for place in self.chains(start):
                step = 1
                while step:
                    packed = read(page, place)[0]
                    step = (packed & mask) >> shift
                    value = packed & values
                    write(page, place, value + add if value else 0)
                    place += step
            self.cache[begin : begin + len(page)] = bytes(page)

    def mark(self) -> None:
        marks = struct.pack("<H", NO_REBASE) * len(self.starts)
        self.cache[self.table : self.table + len(marks)] = marks


def parts(cache: mmap.mmap) -> list[Part]:
    if cache[: len(MAGIC)] != MAGIC:
        raise Wrong("it is not a shared cache for Intel")
    begin, count = struct.unpack_from("<II", cache, MAPPINGS)
    found = []
    for index in range(count):
        _, size, offset, info, info_size, *_ = MAPPING.unpack_from(cache, begin + index * MAPPING.size)
        if info_size:
            found.append(Part(cache, offset, size, info))
    if not found:
        raise Wrong("it does not say where its pointers are")
    return found


def run(command: str, path: str) -> int:
    writes = command == "adjust"
    with open(path, "r+b" if writes else "rb") as file:
        with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_WRITE if writes else mmap.ACCESS_READ) as cache:
            left = [part for part in parts(cache) if not part.is_adjusted()]
            if not writes:
                return 3 if left or POINTER.unpack_from(cache, MAX_SLIDE)[0] else 0
            for part in left:
                part.adjust()
            cache.flush()
            for part in left:
                part.mark()
            POINTER.pack_into(cache, MAX_SLIDE, 0)
            cache.flush()
            os.fsync(file.fileno())
    return 0


def made_up() -> bytes:
    """A cache with four pages: a chain that reaches into the next page, nothing, two chains, and a pointer that is null."""
    mask, add, data, info = 0xFFFF << 48, 0x7FFF20000000, 2 * PAGE, PAGE
    cache = bytearray(6 * PAGE)
    cache[: len(MAGIC)] = MAGIC
    POINTER.pack_into(cache, MAX_SLIDE, 0x360000)
    struct.pack_into("<II", cache, MAPPINGS, 0x200, 2)
    MAPPING.pack_into(cache, 0x200, add, PAGE, 0, 0, 0, 0, 5, 5)
    MAPPING.pack_into(cache, 0x200 + MAPPING.size, add + PAGE, 4 * PAGE, data, info, 0x100, 0, 3, 3)
    SLIDE_INFO.pack_into(cache, info, 2, PAGE, 0x40, 4, 0x80, 2, mask, add)
    struct.pack_into("<4H", cache, info + 0x40, 2, NO_REBASE, EXTRA, 0)
    struct.pack_into("<2H", cache, info + 0x80, 1, 4 | END)
    # The step to the next pointer is in the top bits, in units of four bytes.
    for place, value, step in ((8, 0x1000, 4084), (4092, 0x2000, 0), (2 * PAGE + 4, 0x3000, 0), (2 * PAGE + 16, 0x4000, 8),
                               (2 * PAGE + 24, 0x5000, 0), (3 * PAGE, 0, 0)):
        POINTER.pack_into(cache, data + place, value | step // 4 << 48)
    POINTER.pack_into(cache, data + PAGE + 64, 0x0123456789ABCDEF)
    return bytes(cache)


def self_test() -> None:
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "cache")

        def give(content: bytes) -> None:
            with open(path, "wb") as file:
                file.write(content)

        def content() -> bytes:
            with open(path, "rb") as file:
                return file.read()

        before = made_up()
        give(before)
        assert run("is-adjusted", path) == 3 and content() == before
        assert run("adjust", path) == 0 and run("is-adjusted", path) == 0
        after = content()
        expected = bytearray(before)
        for place, value in ((8, 0x1000), (4092, 0x2000), (2 * PAGE + 4, 0x3000), (2 * PAGE + 16, 0x4000), (2 * PAGE + 24, 0x5000)):
            POINTER.pack_into(expected, 2 * PAGE + place, 0x7FFF20000000 + value)
        struct.pack_into("<4H", expected, PAGE + 0x40, *[NO_REBASE] * 4)
        POINTER.pack_into(expected, MAX_SLIDE, 0)
        assert after == expected
        assert run("adjust", path) == 0 and content() == after
        # One whose pages are adjusted, but that can still be moved.
        POINTER.pack_into(expected, MAX_SLIDE, 0x360000)
        give(bytes(expected))
        assert run("is-adjusted", path) == 3 and run("adjust", path) == 0 and content() == after
        # A table of another version, no table, another file, and a chain that leads out of its page.
        for offset, change in ((PAGE, b"\3"), (MAPPINGS + 4, b"\1"), (0, b"x"), (2 * PAGE + 14, b"\xff\xff")):
            damaged = bytearray(before)
            damaged[offset : offset + len(change)] = change
            give(bytes(damaged))
            assert main(["adjust", path]) == 1, offset
    print("cache self-test ok")


def main(arguments: list[str]) -> int:
    if arguments == ["--self-test"]:
        self_test()
        return 0
    if len(arguments) != 2 or arguments[0] not in ("adjust", "is-adjusted"):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        return run(*arguments)
    except (OSError, ValueError, IndexError, struct.error, Wrong) as error:
        print(f"cache.py: {arguments[1]}: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
