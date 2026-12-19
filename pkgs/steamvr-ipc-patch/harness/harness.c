// Drives SteamVR's IPC mutex lock/unlock inside a copy of vrclient.so and
// reproduces SteamVR-for-Linux#1106: a held mutex is zeroed while it is still
// on the thread's robust list. Unpatched, the next lock aborts and the unlock
// of the zeroed mutex segfaults; patched, both survive.
//
// usage: harness <vrclient.so> <lock vaddr hex> <unlock vaddr hex>
#define _GNU_SOURCE
#include <dlfcn.h>
#include <link.h>
#include <linux/futex.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

typedef int (*lock_fn)(void *mutex, void *timeout);
typedef int (*unlock_fn)(void *mutex);

static lock_fn ipc_lock;
static unlock_fn ipc_unlock;

struct ipc_mutex {
    _Alignas(64) unsigned char bytes[0x40];
};

static struct robust_list_head *thread_head(void) {
    struct robust_list_head *head;
    size_t len;
    if (syscall(SYS_get_robust_list, 0, &head, &len) != 0) {
        perror("get_robust_list");
        exit(3);
    }
    return head;
}

static void head_is_sane(const char *when) {
    struct robust_list_head *head = thread_head();
    struct robust_list *n = head->list.next;
    int steps = 0;
    while (n != &head->list) {
        n = (struct robust_list *)((uintptr_t)n->next & ~(uintptr_t)1);
        if (!n || ++steps > 64) {
            fprintf(stderr, "robust list broken %s\n", when);
            exit(4);
        }
    }
}

// Lock A, zero it the way the slot destructor does, then lock B.
static int case_zeroed_head(void) {
    static struct ipc_mutex a, b, c;
    if (ipc_lock(&a, NULL) != 0) return 10;
    memset(&a, 0, sizeof a);
    if (ipc_lock(&b, NULL) != 0) return 11;
    if (ipc_unlock(&a) != 0) return 12;
    if (ipc_unlock(&b) != 0) return 13;
    if (ipc_lock(&c, NULL) != 0) return 14;
    if (ipc_unlock(&c) != 0) return 15;
    head_is_sane("after zeroed head");
    return 0;
}

// Lock B then A, zero A (now first), unlock B, then lock C.
static int case_zeroed_middle(void) {
    static struct ipc_mutex a, b, c;
    if (ipc_lock(&b, NULL) != 0) return 20;
    if (ipc_lock(&a, NULL) != 0) return 21;
    memset(&a, 0, sizeof a);
    if (ipc_unlock(&b) != 0) return 22;
    if (ipc_lock(&c, NULL) != 0) return 23;
    if (ipc_unlock(&c) != 0) return 24;
    if (ipc_unlock(&a) != 0) return 25;
    head_is_sane("after zeroed middle");
    return 0;
}

// Ordinary nested use must keep working.
static int case_normal(void) {
    static struct ipc_mutex a, b;
    for (int i = 0; i < 1000; i++) {
        if (ipc_lock(&a, NULL) != 0) return 30;
        if (ipc_lock(&b, NULL) != 0) return 31;
        if (ipc_unlock(&b) != 0) return 32;
        if (ipc_unlock(&a) != 0) return 33;
    }
    head_is_sane("after normal use");
    return 0;
}

static const char *run(const char *name, int (*fn)(void)) {
    fflush(stdout);
    pid_t pid = fork();
    if (pid == 0)
        _exit(fn());
    int st;
    waitpid(pid, &st, 0);
    static char buf[64];
    if (WIFSIGNALED(st))
        snprintf(buf, sizeof buf, "signal %s", strsignal(WTERMSIG(st)));
    else if (WEXITSTATUS(st))
        snprintf(buf, sizeof buf, "fail %d", WEXITSTATUS(st));
    else
        snprintf(buf, sizeof buf, "ok");
    printf("%-14s %s\n", name, buf);
    return buf;
}

int main(int argc, char **argv) {
    if (argc != 4 && argc != 5) {
        fprintf(stderr, "usage: %s <vrclient.so> <lock> <unlock> [case]\n",
                argv[0]);
        return 2;
    }
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return 2;
    }
    struct link_map *lm;
    if (dlinfo(h, RTLD_DI_LINKMAP, &lm) != 0) {
        fprintf(stderr, "dlinfo: %s\n", dlerror());
        return 2;
    }
    uintptr_t base = lm->l_addr;
    ipc_lock = (lock_fn)(base + strtoull(argv[2], NULL, 16));
    ipc_unlock = (unlock_fn)(base + strtoull(argv[3], NULL, 16));

    if (argc == 5) {
        // One case in-process, for a debugger.
        if (!strcmp(argv[4], "zeroed-head")) return case_zeroed_head();
        if (!strcmp(argv[4], "zeroed-middle")) return case_zeroed_middle();
        return case_normal();
    }

    int bad = 0;
    bad |= strcmp(run("normal", case_normal), "ok") != 0;
    bad |= strcmp(run("zeroed-head", case_zeroed_head), "ok") != 0;
    bad |= strcmp(run("zeroed-middle", case_zeroed_middle), "ok") != 0;
    return bad;
}
