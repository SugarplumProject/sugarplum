#!/usr/bin/env python3
"""The Linux end of window-buffer-probe, for sugarplum-vm-window-buffer.sh: window-buffer.py SOCKET.

Makes two sealed memfds the size of a 2560x1600 window, sends both in one message to the program that connects, and checks
what that writes. The patterns are those of harness/probes/window_buffer_probe.c. Prints HOST ... PASS|FAIL lines and exits
with 0 only if all passed.
"""

import fcntl
import mmap
import os
import socket
import struct
import sys

SIZE = 2560 * 1600 * 4
SEALS = fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SEAL
failed = False


def check(name, ok, detail=""):
    global failed
    failed |= not ok
    print("HOST", name, "PASS" if ok else "FAIL", detail, flush=True)


def pattern(word, buffer):
    return struct.pack("<I", word + buffer) * (SIZE // 4)


listener = socket.socket(socket.AF_UNIX)
listener.bind(sys.argv[1])
listener.listen(1)
listener.settimeout(60)
print("HOST listening", flush=True)
client, _ = listener.accept()
client.settimeout(30)

maps, fds = [], []
for i in range(2):
    fd = os.memfd_create("sugarplum-window", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
    os.ftruncate(fd, SIZE)
    fcntl.fcntl(fd, fcntl.F_ADD_SEALS, SEALS)
    memory = mmap.mmap(fd, SIZE)
    memory[:] = pattern(0xA1A1A1A1, i)
    maps.append(memory)
    fds.append(fd)
socket.send_fds(client, [b"A"], fds)
check("answered", client.recv(1) == b"B")
for i, memory in enumerate(maps):
    check(f"reads-guest-{i}", memory[:] == pattern(0xB2B2B2B2, i), "pattern B")
    check(f"size-kept-{i}", os.fstat(fds[i]).st_size == SIZE)
    memory[:] = pattern(0xC3C3C3C3, i)
client.sendall(b"C")
check("finished", client.recv(1) == b"E")
sys.exit(failed)
