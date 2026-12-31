// What a Mach message costs, next to a system call and a Unix socket. Plain C against libSystem, so that the same program
// runs on Darling (`just vm-test mach-latency`) and on real macOS.
//
// Usage: mach-latency-probe [ROUNDS]         (default 5000)
//        mach-latency-probe --pause US ...   sleeps this long before each round, which is not measured: an app does not ask without
//                                            a break, and processors that have nothing to do go to sleep
//        mach-latency-probe --ask [ROUNDS]   only `ask`: WindowServer's version (GetCoreGraphicsServerVersion), a question that
//                                            the server answers without looking anything up
//
// Prints `LATENCY <case> n= p50= p90= p99= mean=`, in microseconds, for each of
//   getppid     a BSD system call, which Darling answers without its server
//   task-self   the cheapest Mach trap
//   self        a message that a thread sends to its own port and receives, in one call: no other thread has to wake up
//   rpc         a request to another process and its reply; the server replies and receives in one call, as MIG servers do
//   rpc-split   the same, but the server receives from a port set and replies in calls of their own, as our Mach relay does
//   rpc-1k      `rpc` with 1 KiB in each direction
//   socket      one byte to another process and back over a Unix socket: what waking the other process costs by itself
// and `RESULT ok`. Exits 1 on an error, and an alarm ends it after 60 s.
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <servers/bootstrap.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

enum { ID_REQUEST = 0x5350, ID_STOP, ID_REPLY, BODY = 1024, WARM_UP = 200 };

typedef struct {
    mach_msg_header_t head;
    char body[BODY];
    char trailer[128];
} message;

static void die(const char *what, int code) {
    fprintf(stderr, "mach-latency-probe: %s failed: 0x%x\n", what, code);
    exit(1);
}

static void must(kern_return_t kr, const char *what) {
    if (kr != KERN_SUCCESS) {
        die(what, kr);
    }
}

static int by_size(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static void report(const char *name, uint64_t *t, int n) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    double us = (double)base.numer / base.denom / 1000, sum = 0;
    for (int i = 0; i < n; ++i) {
        sum += t[i];
    }
    qsort(t, n, sizeof *t, by_size);
    printf("LATENCY %-9s n=%d p50=%.2f p90=%.2f p99=%.2f mean=%.2f\n", name, n, t[n / 2] * us, t[n * 9 / 10] * us,
           t[n * 99 / 100] * us, sum / n * us);
    fflush(stdout);
}

// What `--pause` says, in microseconds.
static int pause_us = 0;

#define MEASURE(name, n, t, ...)                                                                                       \
    do {                                                                                                               \
        for (int i = -WARM_UP; i < (n); ++i) {                                                                         \
            if (pause_us) {                                                                                            \
                usleep(pause_us);                                                                                      \
            }                                                                                                          \
            uint64_t start = mach_absolute_time();                                                                     \
            __VA_ARGS__;                                                                                               \
            if (i >= 0) {                                                                                              \
                (t)[i] = mach_absolute_time() - start;                                                                 \
            }                                                                                                          \
        }                                                                                                              \
        report(name, t, n);                                                                                            \
    } while (0)

static mach_port_t new_port(void) {
    mach_port_t port;
    must(mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port), "mach_port_allocate");
    return port;
}

// Sends an empty or a full request and receives the answer on `reply`.
static void call(mach_port_t to, mach_port_t reply, int id, mach_msg_size_t size) {
    static message m;
    m.head = (mach_msg_header_t){.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE),
                                 .msgh_size = size, .msgh_remote_port = to, .msgh_local_port = reply, .msgh_id = id};
    must(mach_msg(&m.head, MACH_SEND_MSG | MACH_RCV_MSG, size, sizeof m, reply, 0, MACH_PORT_NULL), "request");
    if (m.head.msgh_id != ID_REPLY) {
        die("reply id", m.head.msgh_id);
    }
}

// Answers requests until ID_STOP, which it answers too.
static void serve(mach_port_t port, bool split) {
    static message m;
    mach_port_t from = port;
    if (split) {
        must(mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_PORT_SET, &from), "port set");
        must(mach_port_move_member(mach_task_self(), port, from), "mach_port_move_member");
    }
    must(mach_msg(&m.head, MACH_RCV_MSG, 0, sizeof m, from, 0, MACH_PORT_NULL), "first receive");
    for (;;) {
        bool stop = m.head.msgh_id == ID_STOP;
        mach_msg_size_t size = m.head.msgh_size;
        m.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0);
        m.head.msgh_local_port = MACH_PORT_NULL;
        m.head.msgh_id = ID_REPLY;
        if (stop || split) {
            must(mach_msg(&m.head, MACH_SEND_MSG, size, 0, MACH_PORT_NULL, 0, MACH_PORT_NULL), "reply");
            if (stop) {
                return;
            }
            must(mach_msg(&m.head, MACH_RCV_MSG, 0, sizeof m, from, 0, MACH_PORT_NULL), "receive");
        } else {
            must(mach_msg(&m.head, MACH_SEND_MSG | MACH_RCV_MSG, size, sizeof m, from, 0, MACH_PORT_NULL), "reply and receive");
        }
    }
}

static void reap(pid_t child) {
    int status;
    if (waitpid(child, &status, 0) != child || status != 0) {
        die("the other process", status);
    }
}

// The parent serves. The child, which measures, finds the server's port where its bootstrap port would be.
static void rpc(const char *name, bool split, mach_msg_size_t size, int n, uint64_t *t) {
    mach_port_t port = new_port(), saved;
    must(mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND), "mach_port_insert_right");
    must(task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &saved), "task_get_special_port");
    must(task_set_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, port), "task_set_special_port");
    pid_t child = fork();
    if (child == 0) {
        alarm(60);
        mach_port_t server, reply = new_port();
        must(task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &server), "the server's port");
        MEASURE(name, n, t, call(server, reply, ID_REQUEST, size));
        call(server, reply, ID_STOP, sizeof(mach_msg_header_t));
        _exit(0);
    }
    must(task_set_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, saved), "restoring the bootstrap port");
    if (child < 0) {
        die("fork", child);
    }
    serve(port, split);
    reap(child);
}

static void echo_byte(int fd) {
    char c = 1;
    if (write(fd, &c, 1) != 1 || read(fd, &c, 1) != 1) {
        die("socket", fd);
    }
}

static void over_socket(int n, uint64_t *t) {
    int fd[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fd) != 0) {
        die("socketpair", 0);
    }
    pid_t child = fork();
    if (child == 0) {
        alarm(60);
        close(fd[0]);
        for (char c; read(fd[1], &c, 1) == 1;) {
            if (write(fd[1], &c, 1) != 1) {
                _exit(1);
            }
        }
        _exit(0);
    }
    if (child < 0) {
        die("fork", child);
    }
    close(fd[1]);
    MEASURE("socket", n, t, echo_byte(fd[0]));
    close(fd[0]);
    reap(child);
}

// Each answer has a send right to the session port. They all are one name, whose count of rights ends at 65,535.
static void ask(int n, uint64_t *t) {
    enum { VERSION = 29000 };
    mach_port_t server, reply = new_port();
    must(bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &server), "looking up WindowServer");
    static message m;
    MEASURE("ask", n, t, {
        m.head = (mach_msg_header_t){.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE),
                                     .msgh_size = sizeof m.head, .msgh_remote_port = server, .msgh_local_port = reply,
                                     .msgh_id = VERSION};
        must(mach_msg(&m.head, MACH_SEND_MSG | MACH_RCV_MSG, sizeof m.head, sizeof m, reply, 0, MACH_PORT_NULL), "ask");
        if (m.head.msgh_id != VERSION + 100 || !(m.head.msgh_bits & MACH_MSGH_BITS_COMPLEX)) {
            die("the answer of WindowServer", m.head.msgh_id);
        }
    });
}

int main(int argc, char **argv) {
    const char *program = argv[0];
    if (argc > 2 && strcmp(argv[1], "--pause") == 0) {
        pause_us = atoi(argv[2]);
        argc -= 2;
        argv += 2;
    }
    bool asks = argc > 1 && strcmp(argv[1], "--ask") == 0;
    argc -= asks;
    argv += asks;
    int n = argc > 1 ? atoi(argv[1]) : 5000;
    uint64_t *t = n > 0 ? calloc(n, sizeof *t) : NULL;
    if (!t) {
        fprintf(stderr, "Usage: %s [--pause US] [--ask] [ROUNDS]\n", program);
        return 2;
    }
    alarm(60);
    if (asks) {
        ask(n, t);
        printf("RESULT ok\n");
        return 0;
    }
    MEASURE("getppid", n, t, getppid());
    // The function, not the macro, which reads a variable.
    extern mach_port_t task_self_trap(void);
    MEASURE("task-self", n, t, task_self_trap());
    mach_port_t own = new_port();
    message m;
    MEASURE("self", n, t, {
        m.head = (mach_msg_header_t){.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MAKE_SEND_ONCE, 0),
                                     .msgh_size = sizeof m.head, .msgh_remote_port = own, .msgh_id = ID_REQUEST};
        must(mach_msg(&m.head, MACH_SEND_MSG | MACH_RCV_MSG, sizeof m.head, sizeof m, own, 0, MACH_PORT_NULL), "self");
    });
    rpc("rpc", false, sizeof(mach_msg_header_t), n, t);
    rpc("rpc-split", true, sizeof(mach_msg_header_t), n, t);
    rpc("rpc-1k", false, sizeof(mach_msg_header_t) + BODY, n, t);
    over_socket(n, t);
    printf("RESULT ok\n");
    return 0;
}
