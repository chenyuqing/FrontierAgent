// Embedding glue for the pinned OpenMinis/ish-arm64 kernel. No UIKit/terminal UI,
// JIT, host process execution or runtime executable-memory entitlement.
#include "FAIsh.h"
#include <pthread.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <time.h>
#include <string.h>
#include <limits.h>
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <os/proc.h>
#endif
#include "kernel/init.h"
#include "kernel/calls.h"
#include "kernel/task.h"
#include "kernel/fs.h"
#include "kernel/mm.h"
#include "kernel/signal.h"
#include "fs/real.h"
#include "fs/path.h"
#include "fs/devices.h"
#include "fs/dev.h"

extern int do_wait(int, pid_t_, struct siginfo_ *, struct rusage_ *, int);
static pthread_mutex_t serial = PTHREAD_MUTEX_INITIALIZER;
static struct task *init_task;
static int poisoned;
static char mounted_root[PATH_MAX], mounted_work[PATH_MAX];
static dispatch_source_t memory_sampler;
static void sample_memory(void *unused) {
    task_vm_info_data_t info = {0}; mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return;
    uint64_t footprint = info.phys_footprint;
    uint64_t limit = 1024ULL * 1024 * 1024;
    #if TARGET_OS_IPHONE
    uint64_t available = os_proc_available_memory();
    if (available && footprint + available < limit) limit = footprint + available;
    #endif
    ish_set_memory_status(limit, footprint < limit ? limit - footprint : 0, footprint >= limit);
}
static void start_memory_sampler(void) {
    sample_memory(NULL);
    memory_sampler = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_event_handler_f(memory_sampler, sample_memory);
    dispatch_source_set_timer(memory_sampler, dispatch_time(DISPATCH_TIME_NOW, 0), 250 * NSEC_PER_MSEC, 25 * NSEC_PER_MSEC);
    dispatch_resume(memory_sampler);
}
static _Atomic uint64_t next_ticket = 1, cancelled_ticket;
static double monotonic_seconds(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}
int fa_ish_available(void) { return 1; }
uint64_t fa_ish_ticket(void) { return atomic_fetch_add(&next_ticket, 1); }
void fa_ish_cancel(uint64_t ticket) { atomic_store(&cancelled_ticket, ticket); }
int fa_ish_boot(const char *root, const char *work) {
    char resolved_root[PATH_MAX], resolved_work[PATH_MAX];
    if (!root || !work || !realpath(root, resolved_root) || !realpath(work, resolved_work)) return -1004;
    pthread_mutex_lock(&serial);
    if (poisoned) { pthread_mutex_unlock(&serial); return -1005; }
    if (init_task) {
        int result = strcmp(mounted_root, resolved_root) || strcmp(mounted_work, resolved_work) ? -1006 : 0;
        pthread_mutex_unlock(&serial); return result;
    }
    struct task *saved = current;
    int result = mount_root(&fakefs, root);
    if (result >= 0) result = become_first_process();
    if (result >= 0) {
        init_task = current; init_task->thread = pthread_self();
        // Feed actual process footprint: guest malloc reservations are not dirty RAM.
        // Upstream fails allocations closed if this sampler is stale for >2 seconds.
        start_memory_sampler();
        const char *names[] = {"null", "zero", "full", "random", "urandom"};
        int minors[] = {DEV_NULL_MINOR, DEV_ZERO_MINOR, DEV_FULL_MINOR, DEV_RANDOM_MINOR, DEV_URANDOM_MINOR};
        for (int i = 0; i < 5; i++) {
            char path[64]; snprintf(path, sizeof path, "/dev/%s", names[i]);
            generic_mknodat(AT_PWD, path, S_IFCHR | 0666, dev_make(MEM_MAJOR, minors[i]));
        }
        result = do_mount(&procfs, "proc", "/proc", "", 0);
        if (result >= 0) result = do_mount(&realfs, work, "/fa", "", 0);
    }
    if (result < 0) poisoned = 1;
    else { strcpy(mounted_root, resolved_root); strcpy(mounted_work, resolved_work); }
    current = saved; pthread_mutex_unlock(&serial);
    return result < 0 ? -1004 : 0;
}
static char *flatten(int count, const char *const *values) {
    size_t length = 1;
    for (int i = 0; i < count; i++) {
        if (!values[i]) return NULL;
        length += strlen(values[i]) + 1;
        if (length > 65536) return NULL;
    }
    char *data = calloc(1, length), *p = data;
    if (!data) return NULL;
    for (int i = 0; i < count; i++) { size_t n = strlen(values[i]) + 1; memcpy(p, values[i], n); p += n; }
    return data;
}
static struct fd *stdio_fd(int raw, int flags) {
    struct fd *fd = adhoc_fd_create(&realfs_fdops);
    if (!fd) return NULL;
    fd->real_fd = raw; fd->flags = flags; fd->dir = NULL;
    struct stat stat;
    if (fstat(raw, &stat) == 0) { fd->stat.mode = stat.st_mode; fd->stat.size = stat.st_size; fd->stat.inode = stat.st_ino; }
    return fd;
}
static int too_large(const char *path) {
    struct stat s; return stat(path, &s) == 0 && s.st_size > 2097152;
}
int fa_ish_run(uint64_t ticket, int argc, const char *const *argv, int envc, const char *const *env,
               const char *input, const char *output, const char *errors, unsigned timeout_seconds) {
    pthread_mutex_lock(&serial);
    int result = -1004, raw[3] = {-1, -1, -1};
    struct task *saved = current;
    char *args = NULL, *environment = NULL;
    if (poisoned) { result = -1005; goto done; }
    if (!init_task) { result = -1000; goto done; }
    if (atomic_load(&cancelled_ticket) == ticket) { result = -1001; goto done; }
    if (argc < 1 || argc > 128 || envc < 1 || envc > 64) goto done;
    args = flatten(argc, argv); environment = flatten(envc, env);
    if (!args || !environment) goto done;
    raw[0] = open(input, O_RDONLY | O_NOFOLLOW);
    raw[1] = open(output, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    raw[2] = open(errors, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    if (raw[0] < 0 || raw[1] < 0 || raw[2] < 0) goto done;
    current = init_task; init_task->thread = pthread_self();
    if (become_new_init_child() < 0) goto done;
    struct task *child = current;
    for (int i = 0; i < 3; i++) {
        child->files->files[i] = stdio_fd(raw[i], i ? O_WRONLY_ : O_RDONLY_);
        if (!child->files->files[i]) { poisoned = 1; goto done; }
        raw[i] = -1; // guest fd owns the host descriptor
    }
    // argv comes from app-owned typed values, never a shell command string.
    if (do_execve(argv[0], argc, args, environment) < 0) { poisoned = 1; goto done; }
    int pid = child->pid;
    if (task_start(child) < 0) { poisoned = 1; goto done; }
    current = init_task;
    double start = monotonic_seconds(), killed_at = 0;
    int stop_reason = 0;
    while (1) {
        struct siginfo_ info = {0};
        // Linux P_PID=1, WNOHANG=1, WEXITED=4 (private upstream wait API).
        int waited = do_wait(1, pid, &info, NULL, 1 | 4);
        if (waited < 0) { poisoned = 1; result = -1005; break; }
        if (info.child.pid == pid) {
            result = stop_reason ? stop_reason : ((info.child.status & 0x7f) ? 128 + (info.child.status & 0x7f) : info.child.status >> 8);
            // No tool subprocess should survive a model turn.
            sys_kill(-pid, SIGKILL_);
            break;
        }
        double now = monotonic_seconds();
        if (!stop_reason) {
            if (atomic_load(&cancelled_ticket) == ticket) stop_reason = -1001;
            else if (now - start > timeout_seconds) stop_reason = -1002;
            else if (too_large(output) || too_large(errors)) stop_reason = -1003;
            if (stop_reason) { sys_kill(-pid, SIGKILL_); sys_kill(pid, SIGKILL_); killed_at = now; }
        } else if (now - killed_at > 5) { poisoned = 1; result = -1005; break; }
        usleep(20000);
    }
    // Reap adopted, already-dead grandchildren without blocking.
    for (int i = 0; i < 64; i++) { struct siginfo_ info = {0}; if (do_wait(0, 0, &info, NULL, 1 | 4) < 0 || info.child.pid == 0) break; }
 done:
    for (int i = 0; i < 3; i++) if (raw[i] >= 0) close(raw[i]);
    free(args); free(environment); current = saved;
    pthread_mutex_unlock(&serial); return result;
}
