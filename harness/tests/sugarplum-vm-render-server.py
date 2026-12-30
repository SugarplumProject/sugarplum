#!/usr/bin/env python3
"""The Linux end of render-server-probe, for sugarplum-vm-render-server.sh: render-server.py SOCKET.

Makes a sealed memfd for 2560x1600 pixels, as WindowServer does for a window's buffer, and sends it to the program that
connects. Then it answers `PIXEL NAME INDEX AARRGGBB` lines with 1 or 0: whether that pixel has that color, seen from Linux.
Prints a HOST line for each and exits with 0 only if all were right and the program said DONE.
"""

import fcntl
import mmap
import os
import socket
import struct
import sys

SIZE = 2560 * 1600 * 4
SEALS = fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SEAL
TOLERANCE = 4  # near() in render_server_probe.m

listener = socket.socket(socket.AF_UNIX)
listener.bind(sys.argv[1])
listener.listen(1)
listener.settimeout(60)
print("HOST listening", flush=True)
client, _ = listener.accept()
client.settimeout(60)

fd = os.memfd_create("sugarplum-window", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
os.ftruncate(fd, SIZE)
fcntl.fcntl(fd, fcntl.F_ADD_SEALS, SEALS)
memory = mmap.mmap(fd, SIZE)
socket.send_fds(client, [b"A"], [fd])

right = wrong = 0
done = False
for line in client.makefile("r"):
    if line == "DONE\n":
        done = True
        break
    _, name, index, want = line.split()
    found = struct.unpack_from("<I", memory, int(index) * 4)[0]
    pairs = zip(struct.pack("<I", found), struct.pack("<I", int(want, 16)))
    ok = all(abs(a - b) <= TOLERANCE for a, b in pairs)
    right += ok
    wrong += not ok
    print(f"HOST {name} {'PASS' if ok else 'FAIL'} pixel {index} found={found:08x} expected={want}", flush=True)
    client.sendall(b"1" if ok else b"0")
passed = done and right > 0 and not wrong
print(f"HOST {'PASS' if passed else 'FAIL'} right={right} wrong={wrong} finished={done}", flush=True)
sys.exit(not passed)
