// Can a program in Darling use a sealed memfd that a Linux program made? Run by sugarplum-vm-window-buffer.sh.
//
// Usage: window-buffer-probe SOCKET. sugarplum-vm-window-buffer.py is at the other end. It sends one byte with two
// descriptors, each a memfd of the same size that is sealed against shrinking and growing and starts with pattern A.
// For each buffer the probe maps it, closes the descriptor, reads A, tries to resize it (that must fail), and fills it
// with pattern B. It then answers one byte, waits for one, and reads pattern C, which the other end wrote meanwhile.
// Prints `CASE NAME PASS|FAIL detail` lines and `RESULT PASS|FAIL`.
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

enum { BUFFERS = 2, PATTERN_A = 0xA1A1A1A1, PATTERN_B = 0xB2B2B2B2, PATTERN_C = 0xC3C3C3C3 };
static int failures;

static void report(const char *name, int buffer, int ok, const char *detail) {
    printf("CASE %s-%d %s %s\n", name, buffer, ok ? "PASS" : "FAIL", detail);
    fflush(stdout);
    failures += !ok;
}

// Whether every word is `want` plus the buffer's number, so that swapped buffers show.
static int holds(const volatile uint32_t *words, size_t count, uint32_t want) {
    for (size_t i = 0; i < count; i++) {
        if (words[i] != want) return 0;
    }
    return 1;
}

static int fail(const char *what) {
    printf("RESULT FAIL %s: %s\n", what, strerror(errno));
    return 1;
}

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: %s SOCKET\n", argv[0]); return 2; }
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (strlcpy(address.sun_path, argv[1], sizeof address.sun_path) >= sizeof address.sun_path) {
        errno = ENAMETOOLONG;
        return fail("socket path");
    }
    int sock = socket(AF_UNIX, SOCK_STREAM, 0);
    if (sock < 0 || connect(sock, (struct sockaddr *)&address, sizeof address) != 0) return fail("connect");
    struct timeval limit = { .tv_sec = 20 };
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit);

    char byte = 0;
    struct iovec data = { .iov_base = &byte, .iov_len = 1 };
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int) * BUFFERS)]; } control;
    struct msghdr message = { .msg_iov = &data, .msg_iovlen = 1, .msg_control = &control,
                              .msg_controllen = sizeof control };
    if (recvmsg(sock, &message, 0) != 1) return fail("recvmsg");
    struct cmsghdr *header = CMSG_FIRSTHDR(&message);
    if (!header || header->cmsg_level != SOL_SOCKET || header->cmsg_type != SCM_RIGHTS ||
        header->cmsg_len != CMSG_LEN(sizeof(int) * BUFFERS) || (message.msg_flags & MSG_CTRUNC)) {
        printf("RESULT FAIL no two descriptors: flags=0x%x controllen=%u\n", message.msg_flags, message.msg_controllen);
        return 1;
    }
    int fds[BUFFERS];
    memcpy(fds, CMSG_DATA(header), sizeof fds);

    volatile uint32_t *maps[BUFFERS];
    size_t sizes[BUFFERS];
    char detail[160];
    for (int i = 0; i < BUFFERS; i++) {
        struct stat info;
        if (fstat(fds[i], &info) != 0) return fail("fstat");
        sizes[i] = (size_t)info.st_size;
        void *map = mmap(NULL, sizes[i], PROT_READ | PROT_WRITE, MAP_SHARED, fds[i], 0);
        if (map == MAP_FAILED) return fail("mmap");
        maps[i] = map;
        snprintf(detail, sizeof detail, "fd=%d bytes=%zu", fds[i], sizes[i]);
        report("map", i, sizes[i] > 0, detail);

        errno = 0;
        int shrunk = ftruncate(fds[i], 0), shrink_errno = errno;
        errno = 0;
        int grown = ftruncate(fds[i], (off_t)sizes[i] * 2), grow_errno = errno;
        snprintf(detail, sizeof detail, "shrink=%d errno=%d grow=%d errno=%d", shrunk, shrink_errno, grown, grow_errno);
        report("resize-refused", i, shrunk == -1 && shrink_errno == EPERM && grown == -1 && grow_errno == EPERM, detail);

        // The mapping has to outlive the descriptor.
        close(fds[i]);
        report("reads-host", i, holds(maps[i], sizes[i] / 4, PATTERN_A + (uint32_t)i), "pattern A after close");
        struct timeval start, end;
        gettimeofday(&start, NULL);
        for (size_t word = 0; word < sizes[i] / 4; word++) maps[i][word] = PATTERN_B + (uint32_t)i;
        gettimeofday(&end, NULL);
        printf("INFO fill-%d us=%lld\n", i,
               (end.tv_sec - start.tv_sec) * 1000000LL + (end.tv_usec - start.tv_usec));
    }
    if (write(sock, "B", 1) != 1) return fail("write");
    if (read(sock, &byte, 1) != 1) return fail("read");
    for (int i = 0; i < BUFFERS; i++) {
        report("sees-later-write", i, holds(maps[i], sizes[i] / 4, PATTERN_C + (uint32_t)i), "pattern C");
        report("unmap", i, munmap((void *)maps[i], sizes[i]) == 0, "");
    }
    write(sock, "E", 1);
    printf("RESULT %s\n", failures ? "FAIL" : "PASS");
    return failures != 0;
}
