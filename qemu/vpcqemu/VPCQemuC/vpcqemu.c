/*
 * vpcqemu.c - see vpcqemu.h for the contract and the one-VM-per-process
 * limitation. Mirrors UTM's Services/UTMProcess.m + UTMQemuSystem.m
 * (dlopen, qemu_init/qemu_main_loop/qemu_cleanup on a QoS-interactive
 * pthread, atexit() trap for exit() on the QEMU thread).
 *
 * Plain C11 + POSIX, no Foundation, so it builds as part of the app target.
 */
#include "vpcqemu.h"

#include <crt_externs.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <sys/mman.h>
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

/* ------------------------------------------------------------------------ */
/* QEMU entry points                                                         */
/* ------------------------------------------------------------------------ */

/*
 * UTM's QEMU fork (github.com/utmapp/qemu, the tarball build_dependencies.sh
 * downloads) exports:   int  qemu_init(int argc, const char *argv[], const char *envp[]);
 *                       int  qemu_main_loop(void);
 *                       void qemu_cleanup(int status);
 * Upstream QEMU has `void qemu_init(int, char **)`. Passing an extra envp
 * argument is harmless under the arm64 ABI, but the return value would be
 * garbage, so build with -DVPC_QEMU_INIT_RETURNS_VOID=1 for upstream QEMU.
 * UTM declares qemu_cleanup as void(void); passing the status is harmless.
 */
typedef int  (*qemu_init_fn)(int argc, const char **argv, const char **envp);
typedef int  (*qemu_main_loop_fn)(void);
typedef void (*qemu_cleanup_fn)(int status);
/* system/runstate.c, async-signal-safe: what QEMU's SIGTERM handler calls. */
typedef void (*qemu_system_killed_fn)(int signal, pid_t pid);
/* OPTIONAL, only in VirtualPC's patched QEMU: hand TCG a ready RX/RW pair. */
typedef void (*qemu_ios_set_jit_region_fn)(void *rx, void *rw, size_t size);

/* ------------------------------------------------------------------------ */
/* Error reporting                                                           */
/* ------------------------------------------------------------------------ */

static _Thread_local char t_error[512];

static void set_error(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void set_error(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(t_error, sizeof(t_error), fmt, ap);
    va_end(ap);
}

const char *vpc_last_error(void)
{
    return t_error;
}

/* ------------------------------------------------------------------------ */
/* VM state                                                                  */
/* ------------------------------------------------------------------------ */

typedef enum {
    VM_IDLE = 0,   /* nothing ever ran in this process */
    VM_RUNNING,    /* QEMU thread alive                */
    VM_SPENT       /* QEMU ran and exited: no restart  */
} vm_state_t;

static struct {
    pthread_mutex_t lock;
    pthread_cond_t  cond;
    vm_state_t      state;
    int             finished;      /* on_exit already delivered */
    void           *handle;        /* never dlclose()d, see header */
    qemu_init_fn      qemu_init;
    qemu_main_loop_fn qemu_main_loop;
    qemu_cleanup_fn   qemu_cleanup;
    qemu_system_killed_fn qemu_system_killed;
    qemu_ios_set_jit_region_fn qemu_ios_set_jit_region;
    void           *jit_rx;
    void           *jit_rw;
    size_t          jit_size;
    int             argc;
    char          **argv;          /* deep copy, NULL-terminated */
    vpc_exit_cb     on_exit;
    void           *ctx;
    char            qmp_path[VPC_UNIX_PATH_MAX];
} g_vm = {
    .lock  = PTHREAD_MUTEX_INITIALIZER,
    .cond  = PTHREAD_COND_INITIALIZER,
    .state = VM_IDLE,
};

/* Set on the QEMU thread only; lets the atexit() trap recognise it. */
static _Thread_local int t_is_qemu_thread;

static pthread_once_t g_atexit_once = PTHREAD_ONCE_INIT;
static int g_atexit_ok;

static void free_argv(char **argv)
{
    if (!argv) {
        return;
    }
    for (char **p = argv; *p; p++) {
        free(*p);
    }
    free(argv);
}

/* Deliver on_exit exactly once and mark the process as spent. */
static void vm_finish(int code)
{
    vpc_exit_cb cb;
    void *ctx;

    pthread_mutex_lock(&g_vm.lock);
    if (g_vm.finished) {
        pthread_mutex_unlock(&g_vm.lock);
        return;
    }
    g_vm.finished = 1;
    g_vm.state = VM_SPENT;
    cb = g_vm.on_exit;
    ctx = g_vm.ctx;
    pthread_cond_broadcast(&g_vm.cond);
    pthread_mutex_unlock(&g_vm.lock);

    if (cb) {
        cb(code, ctx);
    }
}

/*
 * QEMU calls exit() on fatal errors. exit() runs atexit handlers in reverse
 * registration order; ours was registered before QEMU was loaded, so QEMU's
 * own handlers (registered during qemu_init) run first. If exit() came from
 * the QEMU thread we end just that thread instead of the whole app, exactly
 * like UTM's atexit_b() block in UTMProcess.m. exit() from any OTHER thread
 * (e.g. a vCPU thread) still terminates the app - unavoidable in-process.
 */
static void vpc_atexit_trap(void)
{
    if (t_is_qemu_thread) {
        vm_finish(VPC_EXIT_CALLED_EXIT);
        pthread_exit(NULL);
    }
}

static void register_atexit_once(void)
{
    g_atexit_ok = (atexit(vpc_atexit_trap) == 0);
}

static void *qemu_thread_main(void *unused)
{
    int code;

    (void)unused;
    t_is_qemu_thread = 1;
    pthread_setname_np("vpc.qemu.main");

    /*
     * qemu_init() returns with the BQL held by this thread; qemu_main_loop()
     * expects to run on the same thread with the BQL held (upstream main()
     * only drops it when it hands the loop to another thread). So both must
     * be called here, back to back, as UTM does.
     */
    if (g_vm.qemu_ios_set_jit_region && g_vm.jit_rx && g_vm.jit_rw &&
        g_vm.jit_size > 0) {
        g_vm.qemu_ios_set_jit_region(g_vm.jit_rx, g_vm.jit_rw, g_vm.jit_size);
    }

    const char **envp = (const char **)*_NSGetEnviron();
#if defined(VPC_QEMU_INIT_RETURNS_VOID) && VPC_QEMU_INIT_RETURNS_VOID
    ((void (*)(int, const char **, const char **))g_vm.qemu_init)(
        g_vm.argc, (const char **)g_vm.argv, envp);
    int ret = 0;
#else
    int ret = g_vm.qemu_init(g_vm.argc, (const char **)g_vm.argv, envp);
#endif
    if (ret != 0) {
        code = VPC_EXIT_INIT_FAILED;
    } else {
        code = g_vm.qemu_main_loop();
        if (g_vm.qemu_cleanup) {
            g_vm.qemu_cleanup(code);
        }
    }
    vm_finish(code);
    /*
     * QEMU may still reference argv strings from global option tables, and
     * the process is spent anyway, so argv is intentionally not freed.
     */
    return NULL;
}

/* Find "-qmp unix:<path>[,opts]" (or "--qmp") and remember <path>. */
static void detect_qmp_path(int argc, const char **argv)
{
    for (int i = 1; i + 1 < argc; i++) {
        if (strcmp(argv[i], "-qmp") != 0 && strcmp(argv[i], "--qmp") != 0) {
            continue;
        }
        const char *spec = argv[i + 1];
        if (strncmp(spec, "unix:", 5) != 0) {
            continue;
        }
        spec += 5;
        size_t len = strcspn(spec, ",");
        if (len > 0 && len < sizeof(g_vm.qmp_path)) {
            memcpy(g_vm.qmp_path, spec, len);
            g_vm.qmp_path[len] = '\0';
        }
        return;
    }
}

int vpc_vm_start(const char *dylib_path, int argc, const char **argv,
                 void (*on_exit)(int code, void *ctx), void *ctx)
{
    return vpc_vm_start_ex(dylib_path, argc, argv, on_exit, ctx,
                           NULL, NULL, 0);
}

int vpc_vm_start_ex(const char *dylib_path, int argc, const char **argv,
                    void (*on_exit)(int code, void *ctx), void *ctx,
                    void *jit_rx, void *jit_rw, size_t jit_size)
{
    pthread_attr_t attr;
    pthread_t thread;
    int err;

    if (!dylib_path || !*dylib_path || argc < 1 || !argv) {
        set_error("invalid arguments");
        return VPC_ERR_ARGS;
    }
    for (int i = 0; i < argc; i++) {
        if (!argv[i]) {
            set_error("argv[%d] is NULL", i);
            return VPC_ERR_ARGS;
        }
    }

    pthread_once(&g_atexit_once, register_atexit_once);
    if (!g_atexit_ok) {
        set_error("atexit() registration failed");
        return VPC_ERR_THREAD;
    }

    pthread_mutex_lock(&g_vm.lock);
    if (g_vm.state == VM_RUNNING) {
        pthread_mutex_unlock(&g_vm.lock);
        set_error("a VM is already running in this process");
        return VPC_ERR_BUSY;
    }
    if (g_vm.state == VM_SPENT) {
        pthread_mutex_unlock(&g_vm.lock);
        set_error("QEMU already ran in this process; relaunch the app");
        return VPC_ERR_SPENT;
    }

    /* RTLD_NOW: surface missing dependency frameworks here, not mid-run. */
    void *handle = dlopen(dylib_path, RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        const char *e = dlerror();
        pthread_mutex_unlock(&g_vm.lock);
        set_error("dlopen: %s", e ? e : "unknown error");
        return VPC_ERR_DLOPEN;
    }
    qemu_init_fn init = (qemu_init_fn)dlsym(handle, "qemu_init");
    qemu_main_loop_fn loop = (qemu_main_loop_fn)dlsym(handle, "qemu_main_loop");
    qemu_cleanup_fn cleanup = (qemu_cleanup_fn)dlsym(handle, "qemu_cleanup");
    qemu_system_killed_fn killed =
        (qemu_system_killed_fn)dlsym(handle, "qemu_system_killed");
    /* Optional: NULL with a stock UTM build, which is fine. */
    qemu_ios_set_jit_region_fn set_jit = (qemu_ios_set_jit_region_fn)dlsym(
        handle, "qemu_ios_set_jit_region");
    if (!init || !loop) {
        pthread_mutex_unlock(&g_vm.lock);
        set_error("dlsym: qemu_init/qemu_main_loop not exported by %s",
                  dylib_path);
        /* Nothing from QEMU ran yet, so unloading is still safe here. */
        dlclose(handle);
        return VPC_ERR_DLSYM;
    }

    char **copy = calloc((size_t)argc + 1, sizeof(char *));
    if (!copy) {
        pthread_mutex_unlock(&g_vm.lock);
        set_error("out of memory");
        return VPC_ERR_NOMEM;
    }
    for (int i = 0; i < argc; i++) {
        copy[i] = strdup(argv[i]);
        if (!copy[i]) {
            free_argv(copy);
            pthread_mutex_unlock(&g_vm.lock);
            set_error("out of memory");
            return VPC_ERR_NOMEM;
        }
    }

    g_vm.handle = handle;
    g_vm.qemu_init = init;
    g_vm.qemu_main_loop = loop;
    g_vm.qemu_cleanup = cleanup;
    g_vm.qemu_system_killed = killed;
    g_vm.qemu_ios_set_jit_region = set_jit;
    g_vm.jit_rx = jit_rx;
    g_vm.jit_rw = jit_rw;
    g_vm.jit_size = (jit_rx && jit_rw) ? jit_size : 0;
    g_vm.argc = argc;
    g_vm.argv = copy;
    g_vm.on_exit = on_exit;
    g_vm.ctx = ctx;
    g_vm.finished = 0;
    if (g_vm.qmp_path[0] == '\0') {
        detect_qmp_path(argc, argv);
    }

    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, VPC_QEMU_STACK_SIZE);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    g_vm.state = VM_RUNNING;
    err = pthread_create(&thread, &attr, qemu_thread_main, NULL);
    pthread_attr_destroy(&attr);
    if (err != 0) {
        g_vm.state = VM_IDLE;
        g_vm.argv = NULL;
        free_argv(copy);
        pthread_mutex_unlock(&g_vm.lock);
        set_error("pthread_create: %s", strerror(err));
        return VPC_ERR_THREAD;
    }
    pthread_mutex_unlock(&g_vm.lock);
    return VPC_OK;
}

int vpc_vm_is_running(void)
{
    pthread_mutex_lock(&g_vm.lock);
    int r = (g_vm.state == VM_RUNNING);
    pthread_mutex_unlock(&g_vm.lock);
    return r;
}

int vpc_vm_can_start(void)
{
    pthread_mutex_lock(&g_vm.lock);
    int r = (g_vm.state == VM_IDLE);
    pthread_mutex_unlock(&g_vm.lock);
    return r;
}

int vpc_vm_set_qmp_path(const char *path)
{
    if (!path || strlen(path) >= sizeof(g_vm.qmp_path)) {
        set_error("QMP path missing or longer than %d bytes",
                  VPC_UNIX_PATH_MAX - 1);
        return VPC_ERR_ARGS;
    }
    pthread_mutex_lock(&g_vm.lock);
    strcpy(g_vm.qmp_path, path);
    pthread_mutex_unlock(&g_vm.lock);
    return VPC_OK;
}

/* Wait until the QEMU thread is gone. Returns 1 if stopped. */
static int wait_stopped(int timeout_ms)
{
    struct timeval now;
    struct timespec deadline;

    gettimeofday(&now, NULL);
    long long ns = (long long)now.tv_usec * 1000LL +
                   (long long)timeout_ms * 1000000LL;
    deadline.tv_sec = now.tv_sec + (time_t)(ns / 1000000000LL);
    deadline.tv_nsec = (long)(ns % 1000000000LL);

    pthread_mutex_lock(&g_vm.lock);
    while (g_vm.state == VM_RUNNING) {
        if (pthread_cond_timedwait(&g_vm.cond, &g_vm.lock, &deadline) ==
            ETIMEDOUT) {
            break;
        }
    }
    int stopped = (g_vm.state != VM_RUNNING);
    pthread_mutex_unlock(&g_vm.lock);
    return stopped;
}

/* ------------------------------------------------------------------------ */
/* Unix sockets                                                              */
/* ------------------------------------------------------------------------ */

static int unix_connect(const char *path, int timeout_ms)
{
    struct sockaddr_un addr;
    size_t len = strlen(path);
    int one = 1;

    if (len == 0 || len >= sizeof(addr.sun_path)) {
        set_error("socket path empty or longer than %zu bytes: %s",
                  sizeof(addr.sun_path) - 1, path);
        errno = ENAMETOOLONG;
        return -1;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        set_error("socket: %s", strerror(errno));
        return -1;
    }
    /* Never let a dead peer raise SIGPIPE in the app. */
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    if (timeout_ms > 0) {
        struct timeval tv = { .tv_sec = timeout_ms / 1000,
                              .tv_usec = (timeout_ms % 1000) * 1000 };
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    }
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    memcpy(addr.sun_path, path, len + 1);
    if (connect(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) != 0) {
        int e = errno;
        set_error("connect(%s): %s", path, strerror(e));
        close(fd);
        errno = e;
        return -1;
    }
    return fd;
}

static int write_all(int fd, const void *data, size_t len)
{
    const char *p = data;
    while (len > 0) {
        ssize_t n = write(fd, p, len);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        p += n;
        len -= (size_t)n;
    }
    return 0;
}

/*
 * Read one '\n'-terminated line. Overlong lines are truncated but fully
 * consumed. Returns length (>= 0), -1 on error/timeout, -2 on EOF.
 */
static ssize_t read_line(int fd, char *buf, size_t size)
{
    size_t used = 0;
    for (;;) {
        char c;
        ssize_t n = read(fd, &c, 1);
        if (n == 0) {
            return -2;
        }
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (c == '\n') {
            break;
        }
        if (c != '\r' && used + 1 < size) {
            buf[used++] = c;
        }
    }
    buf[used] = '\0';
    return (ssize_t)used;
}

/* First key of a QMP JSON object: "return", "error", "event", "QMP"... */
static int qmp_first_key_is(const char *line, const char *key)
{
    const char *p = line;
    while (*p == ' ' || *p == '\t' || *p == '{') {
        p++;
    }
    size_t klen = strlen(key);
    return *p == '"' && strncmp(p + 1, key, klen) == 0 && p[1 + klen] == '"';
}

/* Read until a command reply ({"return"...} or {"error"...}), skip events. */
static int qmp_read_reply(int fd, char *buf, size_t size)
{
    for (;;) {
        ssize_t n = read_line(fd, buf, size);
        if (n == -2) {
            set_error("QMP: connection closed");
            return VPC_ERR_IO;
        }
        if (n < 0) {
            set_error("QMP: read failed: %s",
                      errno == EAGAIN ? "timeout" : strerror(errno));
            return errno == EAGAIN ? VPC_ERR_TIMEOUT : VPC_ERR_IO;
        }
        if (qmp_first_key_is(buf, "return")) {
            return VPC_OK;
        }
        if (qmp_first_key_is(buf, "error")) {
            set_error("QMP error: %s", buf);
            return VPC_ERR_PROTOCOL;
        }
        /* {"timestamp":..., "event":...} or blank: keep reading */
    }
}

/* Connect + greeting + qmp_capabilities. Returns fd or negative VPC_ERR. */
static int qmp_open(int timeout_ms)
{
    char path[VPC_UNIX_PATH_MAX];
    char line[1024];

    pthread_mutex_lock(&g_vm.lock);
    memcpy(path, g_vm.qmp_path, sizeof(path));
    pthread_mutex_unlock(&g_vm.lock);
    if (path[0] == '\0') {
        set_error("no QMP socket: pass -qmp unix:<path>,server=on,wait=off");
        return VPC_ERR_ARGS;
    }

    int fd = unix_connect(path, timeout_ms);
    if (fd < 0) {
        return VPC_ERR_CONNECT;
    }
    /* Greeting: {"QMP": {"version": ..., "capabilities": [...]}} */
    ssize_t n = read_line(fd, line, sizeof(line));
    if (n < 0 || !qmp_first_key_is(line, "QMP")) {
        set_error("QMP: no greeting");
        close(fd);
        return n == -1 ? VPC_ERR_TIMEOUT : VPC_ERR_PROTOCOL;
    }
    static const char caps[] = "{\"execute\":\"qmp_capabilities\"}\r\n";
    if (write_all(fd, caps, sizeof(caps) - 1) != 0) {
        set_error("QMP: write failed: %s", strerror(errno));
        close(fd);
        return VPC_ERR_IO;
    }
    int r = qmp_read_reply(fd, line, sizeof(line));
    if (r != VPC_OK) {
        close(fd);
        return r;
    }
    return fd;
}

int vpc_qmp_execute(const char *json, char *reply, size_t reply_size,
                    int timeout_ms)
{
    char local[1024];
    char *buf = (reply && reply_size > 0) ? reply : local;
    size_t size = (reply && reply_size > 0) ? reply_size : sizeof(local);

    if (!json || !*json) {
        set_error("empty QMP command");
        return VPC_ERR_ARGS;
    }
    if (timeout_ms <= 0) {
        timeout_ms = 5000;
    }
    int fd = qmp_open(timeout_ms);
    if (fd < 0) {
        return fd;
    }
    int r = VPC_OK;
    if (write_all(fd, json, strlen(json)) != 0 ||
        write_all(fd, "\r\n", 2) != 0) {
        set_error("QMP: write failed: %s", strerror(errno));
        r = VPC_ERR_IO;
    } else {
        r = qmp_read_reply(fd, buf, size);
    }
    close(fd);
    return r;
}

int vpc_vm_stop_timeout(int timeout_ms)
{
    if (!vpc_vm_is_running()) {
        set_error("no VM running");
        return VPC_ERR_NOT_RUNNING;
    }
    if (timeout_ms <= 0) {
        timeout_ms = 10000;
    }

    /* 1. graceful: QMP quit (QEMU replies, emits SHUTDOWN, closes). */
    int r = vpc_qmp_execute("{\"execute\":\"quit\"}", NULL, 0, 3000);
    /* Closing before the reply arrives is a successful quit as well. */
    if ((r == VPC_OK || r == VPC_ERR_IO) && wait_stopped(timeout_ms)) {
        return VPC_OK;
    }

    /*
     * 2. fallback: the same async-signal-safe request QEMU's SIGTERM
     *    handler makes (sets a flag + qemu_notify_event()). We must NOT
     *    raise(SIGTERM) - QEMU's handler is process-wide but if it is not
     *    installed yet the default action kills the whole app.
     */
    pthread_mutex_lock(&g_vm.lock);
    qemu_system_killed_fn killed = g_vm.qemu_system_killed;
    pthread_mutex_unlock(&g_vm.lock);
    if (killed && vpc_vm_is_running()) {
        killed(SIGTERM, getpid());
        if (wait_stopped(timeout_ms)) {
            return VPC_OK;
        }
    }
    if (!vpc_vm_is_running()) {
        return VPC_OK;
    }
    /*
     * 3. nothing left that is safe in-process: a QEMU thread cannot be
     *    cancelled. Caller should tell the user to force-quit the app.
     */
    set_error("QEMU did not stop within %d ms", timeout_ms);
    return VPC_ERR_TIMEOUT;
}

int vpc_vm_stop(void)
{
    return vpc_vm_stop_timeout(10000);
}

int vpc_vm_powerdown(void)
{
    if (!vpc_vm_is_running()) {
        set_error("no VM running");
        return VPC_ERR_NOT_RUNNING;
    }
    return vpc_qmp_execute("{\"execute\":\"system_powerdown\"}", NULL, 0,
                           3000);
}

/* ------------------------------------------------------------------------ */
/* Serial console                                                            */
/* ------------------------------------------------------------------------ */

static struct {
    pthread_mutex_t lock;        /* protects the fields below            */
    pthread_mutex_t write_lock;  /* serialises writes vs. close()        */
    int             active;
    int             fd;
    pthread_t       reader;
    atomic_int      reader_done;
    vpc_serial_read_cb   read_cb;
    vpc_serial_closed_cb closed_cb;
    void           *ctx;
} g_ser = {
    .lock = PTHREAD_MUTEX_INITIALIZER,
    .write_lock = PTHREAD_MUTEX_INITIALIZER,
    .fd = -1,
};

static void *serial_reader_main(void *arg)
{
    int fd = (int)(intptr_t)arg;
    char buf[4096];

    pthread_setname_np("vpc.qemu.serial");
    for (;;) {
        ssize_t n = read(fd, buf, sizeof(buf));
        if (n > 0) {
            if (g_ser.read_cb) {
                g_ser.read_cb(buf, (size_t)n, g_ser.ctx);
            }
            continue;
        }
        if (n < 0 && errno == EINTR) {
            continue;
        }
        break; /* EOF, error, or shutdown() from vpc_serial_disconnect */
    }
    atomic_store(&g_ser.reader_done, 1);
    if (g_ser.closed_cb) {
        g_ser.closed_cb(g_ser.ctx);
    }
    return NULL;
}

/* Tear down the connection. Caller must NOT hold g_ser.lock. */
static void serial_teardown(void)
{
    pthread_mutex_lock(&g_ser.lock);
    if (!g_ser.active) {
        pthread_mutex_unlock(&g_ser.lock);
        return;
    }
    int fd = g_ser.fd;
    pthread_t reader = g_ser.reader;
    g_ser.active = 0;
    pthread_mutex_unlock(&g_ser.lock);

    shutdown(fd, SHUT_RDWR); /* wakes the reader and any blocked writer */
    if (pthread_equal(reader, pthread_self())) {
        pthread_detach(reader); /* disconnect called from read callback */
    } else {
        pthread_join(reader, NULL);
    }
    pthread_mutex_lock(&g_ser.write_lock);
    pthread_mutex_lock(&g_ser.lock);
    close(fd);
    g_ser.fd = -1;
    pthread_mutex_unlock(&g_ser.lock);
    pthread_mutex_unlock(&g_ser.write_lock);
}

int vpc_serial_connect(const char *socket_path, int retry_ms,
                       vpc_serial_read_cb read_cb,
                       vpc_serial_closed_cb closed_cb, void *ctx)
{
    if (!socket_path || !read_cb) {
        set_error("invalid arguments");
        return VPC_ERR_ARGS;
    }
    /* A previous connection whose peer went away: reap it first. */
    pthread_mutex_lock(&g_ser.lock);
    int stale = g_ser.active && atomic_load(&g_ser.reader_done);
    int busy = g_ser.active && !stale;
    pthread_mutex_unlock(&g_ser.lock);
    if (busy) {
        set_error("serial console already connected");
        return VPC_ERR_BUSY;
    }
    if (stale) {
        serial_teardown();
    }

    int fd = -1;
    int waited = 0;
    for (;;) {
        fd = unix_connect(socket_path, 0);
        if (fd >= 0) {
            break;
        }
        if (errno == ENAMETOOLONG) {
            return VPC_ERR_ARGS;
        }
        if ((errno != ENOENT && errno != ECONNREFUSED) || waited >= retry_ms) {
            return VPC_ERR_CONNECT;
        }
        usleep(100 * 1000);
        waited += 100;
    }

    pthread_mutex_lock(&g_ser.lock);
    if (g_ser.active) { /* lost a race with another connect */
        pthread_mutex_unlock(&g_ser.lock);
        close(fd);
        set_error("serial console already connected");
        return VPC_ERR_BUSY;
    }
    g_ser.fd = fd;
    g_ser.read_cb = read_cb;
    g_ser.closed_cb = closed_cb;
    g_ser.ctx = ctx;
    atomic_store(&g_ser.reader_done, 0);
    int err = pthread_create(&g_ser.reader, NULL, serial_reader_main,
                             (void *)(intptr_t)fd);
    if (err != 0) {
        g_ser.fd = -1;
        pthread_mutex_unlock(&g_ser.lock);
        close(fd);
        set_error("pthread_create: %s", strerror(err));
        return VPC_ERR_THREAD;
    }
    g_ser.active = 1;
    pthread_mutex_unlock(&g_ser.lock);
    return VPC_OK;
}

ssize_t vpc_serial_write(const void *data, size_t len)
{
    if (!data && len > 0) {
        set_error("invalid arguments");
        return VPC_ERR_ARGS;
    }
    pthread_mutex_lock(&g_ser.write_lock);
    pthread_mutex_lock(&g_ser.lock);
    int fd = g_ser.active ? g_ser.fd : -1;
    pthread_mutex_unlock(&g_ser.lock);
    if (fd < 0) {
        pthread_mutex_unlock(&g_ser.write_lock);
        set_error("serial console not connected");
        return VPC_ERR_NOT_RUNNING;
    }
    int r = write_all(fd, data, len);
    int e = errno;
    pthread_mutex_unlock(&g_ser.write_lock);
    if (r != 0) {
        set_error("serial write: %s", strerror(e));
        return VPC_ERR_IO;
    }
    return (ssize_t)len;
}

void vpc_serial_disconnect(void)
{
    serial_teardown();
}

/* ------------------------------------------------------------------------ */
/* Dual-mapped JIT region (no MAP_JIT)                                       */
/* ------------------------------------------------------------------------ */

#define VPC_JIT_PAGE ((size_t)16384)

int vpc_jit_region_alloc(size_t size, void **out_rx, void **out_rw)
{
    if (!out_rx || !out_rw || size == 0) {
        set_error("invalid arguments");
        return VPC_ERR_ARGS;
    }
    *out_rx = *out_rw = NULL;
    size = (size + VPC_JIT_PAGE - 1) & ~(VPC_JIT_PAGE - 1);

    vm_address_t rw = 0;
    kern_return_t kr = vm_allocate(mach_task_self(), &rw, size,
                                   VM_FLAGS_ANYWHERE);
    if (kr != KERN_SUCCESS) {
        set_error("vm_allocate: %s", mach_error_string(kr));
        return VPC_ERR_NOMEM;
    }

    vm_address_t rx = 0;
    vm_prot_t cur = 0, max = 0;
    kr = vm_remap(mach_task_self(), &rx, size, 0,
                  VM_FLAGS_ANYWHERE | VM_FLAGS_RETURN_DATA_ADDR,
                  mach_task_self(), rw, FALSE /* share, don't copy */,
                  &cur, &max, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS) {
        set_error("vm_remap: %s", mach_error_string(kr));
        vm_deallocate(mach_task_self(), rw, size);
        return VPC_ERR_NOMEM;
    }

    /* Fails with EPERM/EACCES unless the process is CS_DEBUGGED. */
    if (mprotect((void *)rx, size, PROT_READ | PROT_EXEC) != 0) {
        int e = errno;
        set_error("mprotect(RX): %s (is a debugger / JIT enabler attached?)",
                  strerror(e));
        vm_deallocate(mach_task_self(), rx, size);
        vm_deallocate(mach_task_self(), rw, size);
        errno = e;
        return VPC_ERR_IO;
    }
    *out_rx = (void *)rx;
    *out_rw = (void *)rw;
    return VPC_OK;
}

void vpc_jit_region_free(void *rx, void *rw, size_t size)
{
    size = (size + VPC_JIT_PAGE - 1) & ~(VPC_JIT_PAGE - 1);
    if (rx) {
        vm_deallocate(mach_task_self(), (vm_address_t)rx, size);
    }
    if (rw) {
        vm_deallocate(mach_task_self(), (vm_address_t)rw, size);
    }
}
