// Shares memory between two processes with xpc_shmem_create and xpc_shmem_map (SugarplumProject/sugarplum#70). Run by
// `just vm-test memory-entry`: launchd starts it with --serve for the service NAME, and the runner starts the client.
//
// Usage: xpc-shmem-probe --serve NAME | --client NAME | --local
//   --local  both sides in one process, over an anonymous listener: the control on a Mac, which needs no launchd job
//
// Cases:
//   shared         the server's page shows in the client, and what either side writes later shows in the other
//   readonly       the same for a read-only view of a writable page, shared with xpc_shmem_create_readonly. The client sees later
//                  writes and cannot write. compat/shims/apple-lsd-shim.c shares launchservicesd's information page like this.
// `INFO readonly-create` says whether xpc_shmem_create itself takes such a view, as macOS's does. Darling's returned NULL in
// December 2026. Once it says `shared`, the fallback in the shim can go.
//
// Prints `CASE <name> PASS|FAIL <detail>` lines and `RESULT pass=<n> fail=<n>`. Exit status 0 only if both cases passed.
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <xpc/xpc.h>

// Not in the SDK's headers, but libxpc exports it.
extern xpc_object_t xpc_shmem_create_readonly(const void *region, size_t length);

enum { LENGTH = 5 * 4096, OFFSET_A = 0, OFFSET_B = 4096 + 64, OFFSET_C = 3 * 4096 + 128 };
static const char pattern_a[] = "SUGARPLUM-SHMEM-A", pattern_b[] = "SUGARPLUM-SHMEM-B", pattern_c[] = "SUGARPLUM-SHMEM-C";

static bool has(const char *page, size_t offset, const char *pattern) { return strcmp(page + offset, pattern) == 0; }

// ---------------------------------------------------------------- server

// The page of the case that is running. The client runs one after the other.
static char *server_page;

// A second mapping of the page that can only be read, now and later: what launchservicesd makes of its own.
static void *readonly_view(void) {
    vm_address_t view = 0;
    vm_prot_t current = 0, maximum = 0;
    if (vm_remap(mach_task_self(), &view, LENGTH, 0, VM_FLAGS_ANYWHERE, mach_task_self(), (vm_address_t)server_page, FALSE,
                 &current, &maximum, VM_INHERIT_NONE) != KERN_SUCCESS ||
        vm_protect(mach_task_self(), view, LENGTH, TRUE, VM_PROT_READ) != KERN_SUCCESS)
        return NULL;
    return (void *)view;
}

static void serve_request(xpc_connection_t client, xpc_object_t request) {
    xpc_object_t reply = xpc_dictionary_create_reply(request);
    if (!reply) return;
    const char *what = xpc_dictionary_get_string(request, "what");
    if (!what) what = "";
    if (strcmp(what, "look") == 0) {
        xpc_dictionary_set_bool(reply, "b", server_page && has(server_page, OFFSET_B, pattern_b));
        if (server_page) strcpy(server_page + OFFSET_C, pattern_c);
    } else {
        vm_address_t page = 0;
        vm_allocate(mach_task_self(), &page, LENGTH, VM_FLAGS_ANYWHERE);
        server_page = (char *)page;
        xpc_object_t shared = NULL;
        if (server_page) {
            strcpy(server_page + OFFSET_A, pattern_a);
            void *view = strcmp(what, "shared") == 0 ? server_page : readonly_view();
            if (view) shared = strcmp(what, "readonly") == 0 ? xpc_shmem_create_readonly(view, LENGTH) : xpc_shmem_create(view, LENGTH);
            xpc_dictionary_set_bool(reply, "view", view != NULL);
        }
        if (shared) {
            xpc_dictionary_set_value(reply, "page", shared);
            xpc_release(shared);
        }
    }
    xpc_connection_send_message(client, reply);
    xpc_release(reply);
}

static void serve(xpc_connection_t listener) {
    xpc_connection_set_event_handler(listener, ^(xpc_object_t client) {
        if (xpc_get_type(client) != XPC_TYPE_CONNECTION) return;
        xpc_connection_set_event_handler(client, ^(xpc_object_t event) {
            if (xpc_get_type(event) == XPC_TYPE_DICTIONARY) serve_request(client, event);
        });
        xpc_connection_resume(client);
    });
    xpc_connection_resume(listener);
}

// ---------------------------------------------------------------- client

static int passed, failed;

static void report(const char *name, bool ok, const char *detail) {
    printf("CASE %s %s %s\n", name, ok ? "PASS" : "FAIL", detail);
    if (ok) passed++; else failed++;
}

static xpc_object_t ask(xpc_connection_t server, const char *what) {
    xpc_object_t request = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(request, "what", what);
    xpc_object_t reply = xpc_connection_send_message_with_reply_sync(server, request);
    xpc_release(request);
    return reply;
}

// Maps the page of the server's answer to WHAT. NULL, with *why set, if there is none.
static char *map_page(xpc_connection_t server, const char *what, const char **why) {
    xpc_object_t reply = ask(server, what);
    void *page = NULL;
    if (xpc_get_type(reply) != XPC_TYPE_DICTIONARY) {
        *why = "no answer from the server";
    } else if (!xpc_dictionary_get_bool(reply, "view")) {
        *why = "the server could not make its page";
    } else {
        xpc_object_t shared = xpc_dictionary_get_value(reply, "page");
        if (!shared) *why = "the server could not share its page";
        else if (xpc_get_type(shared) != XPC_TYPE_SHMEM) *why = "the answer has something else than a page";
        else if (xpc_shmem_map(shared, &page) < LENGTH) *why = "xpc_shmem_map failed";
    }
    xpc_release(reply);
    return *why ? NULL : page;
}

static bool writable(const char *page) {
    mach_vm_address_t address = (mach_vm_address_t)page;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    return mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &object) !=
               KERN_SUCCESS || (info.protection & VM_PROT_WRITE);
}

static void run_case(xpc_connection_t server, const char *name) {
    const bool shared = strcmp(name, "shared") == 0;
    const char *why = NULL;
    char *page = map_page(server, name, &why);
    if (!page) { report(name, false, why); return; }
    if (!has(page, OFFSET_A, pattern_a)) { report(name, false, "the client does not see the page's content"); return; }
    if (writable(page) != shared) { report(name, false, shared ? "the page is read-only" : "the read-only page is writable"); return; }
    if (shared) strcpy(page + OFFSET_B, pattern_b);
    xpc_object_t reply = ask(server, "look");
    const bool server_saw = xpc_get_type(reply) == XPC_TYPE_DICTIONARY && xpc_dictionary_get_bool(reply, "b");
    xpc_release(reply);
    if (shared && !server_saw) { report(name, false, "the server does not see what the client wrote"); return; }
    if (!has(page, OFFSET_C, pattern_c)) { report(name, false, "the client does not see what the server wrote later"); return; }
    report(name, true, shared ? "each side sees what the other wrote" : "the client sees later writes and cannot write");
}

static int run_client(xpc_connection_t server) {
    alarm(40); // a server that does not answer fails the run
    setvbuf(stdout, NULL, _IOLBF, 0);
    xpc_connection_set_event_handler(server, ^(xpc_object_t event) { (void)event; });
    xpc_connection_resume(server);
    run_case(server, "shared");
    run_case(server, "readonly");
    const char *why = NULL;
    printf("INFO readonly-create %s\n", map_page(server, "readonly-create", &why) ? "shared" : why);
    printf("RESULT pass=%d fail=%d\n", passed, failed);
    return failed == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    if (argc == 3 && strcmp(argv[1], "--serve") == 0) {
        serve(xpc_connection_create_mach_service(argv[2], NULL, XPC_CONNECTION_MACH_SERVICE_LISTENER));
        dispatch_main();
    }
    if (argc == 3 && strcmp(argv[1], "--client") == 0) return run_client(xpc_connection_create_mach_service(argv[2], NULL, 0));
    if (argc == 2 && strcmp(argv[1], "--local") == 0) {
        xpc_connection_t listener = xpc_connection_create(NULL, NULL);
        serve(listener);
        return run_client(xpc_connection_create_from_endpoint(xpc_endpoint_create(listener)));
    }
    fprintf(stderr, "Usage: %s --serve NAME | --client NAME | --local\n", argv[0]);
    return 64;
}
