/*
 * vpcqemu.h - tiny host-side C layer for running QEMU (built as a shared
 * library, UTM-style) inside the VirtualPC iOS app.
 *
 * This file is compiled into the APP, not into QEMU. It dlopen()s
 * qemu-aarch64-softmmu (JIT or TCI build, the caller picks the path), runs
 * qemu_init() + qemu_main_loop() + qemu_cleanup() on a dedicated pthread with
 * a large stack, talks QMP over a unix socket to stop the VM and bridges the
 * guest serial console (a unix-socket chardev) to a callback.
 *
 * ---------------------------------------------------------------------------
 * ONE VM PER PROCESS, ONE START PER PROCESS
 * ---------------------------------------------------------------------------
 * QEMU keeps its whole machine model, main loop, chardevs, option tables,
 * RCU thread, TCG region and glib main context in process-global state.
 * None of this is designed to be torn down and re-initialised:
 *   - only one VM can run in a process at a time, and
 *   - after a VM has exited, calling qemu_init() again in the same process is
 *     undefined behaviour (double QOM type registration, stale RCU / glib
 *     state, leaked TCG code buffer, atexit handlers registered twice ...).
 * UTM on macOS sidesteps this by running every VM in a separate XPC helper
 * process (QEMUHelper / QEMULauncher). iOS apps cannot spawn processes, so
 * UTM on iOS runs QEMU in-process exactly like this file does and lives with
 * the limitation.
 *
 * vpcqemu therefore enforces it: after the first VM has exited,
 * vpc_vm_start() returns VPC_ERR_SPENT. The app must then either
 *   (a) ask the user to relaunch the app (recommended; show a message), or
 *   (b) call exit(0) itself (e.g. from a "Restart engine" button) - iOS
 *       will not relaunch the app automatically, the user taps the icon again.
 * Do not try to dlclose() + dlopen() the library to "reset" it: QEMU's
 * dependencies (glib, pixman, ...) are separate frameworks that stay loaded
 * and keep their global state, and QEMU registers atexit()/pthread_atfork()
 * handlers that point into the unloaded image.
 *
 * ---------------------------------------------------------------------------
 * exit() inside QEMU
 * ---------------------------------------------------------------------------
 * QEMU calls exit() on many fatal paths (bad command line, missing file,
 * "-accel" error, guest triple-fault with -no-reboot, ...). Like UTM's
 * UTMProcess.m we register an atexit() handler which, when exit() is called
 * on the QEMU thread, reports the failure through on_exit() and terminates
 * only that thread with pthread_exit(), so the app survives. The process is
 * then "spent" (see above). QEMU's own atexit handlers registered after ours
 * have already run by then, which is the cleanup QEMU wanted anyway.
 *
 * ---------------------------------------------------------------------------
 * Threading
 * ---------------------------------------------------------------------------
 * All functions are thread-safe and non-blocking with respect to the QEMU
 * thread, except vpc_vm_stop() / vpc_qmp_execute(), which do blocking socket
 * I/O with timeouts. Call those off the main thread.
 * Callbacks (on_exit, serial read) are invoked on internal threads.
 */
#ifndef VPCQEMU_H
#define VPCQEMU_H

#include <stddef.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Error codes (all negative). */
enum {
    VPC_OK               =  0,
    VPC_ERR_ARGS         = -1,  /* NULL / empty / too long argument          */
    VPC_ERR_BUSY         = -2,  /* a VM is already running in this process   */
    VPC_ERR_SPENT        = -3,  /* a VM already ran here: relaunch the app   */
    VPC_ERR_DLOPEN       = -4,  /* dlopen failed: see vpc_last_error()       */
    VPC_ERR_DLSYM        = -5,  /* qemu_init / qemu_main_loop missing        */
    VPC_ERR_THREAD       = -6,  /* pthread_create failed                     */
    VPC_ERR_NOT_RUNNING  = -7,
    VPC_ERR_CONNECT      = -8,  /* cannot connect to unix socket             */
    VPC_ERR_PROTOCOL     = -9,  /* unexpected QMP traffic / QMP "error"      */
    VPC_ERR_TIMEOUT      = -10,
    VPC_ERR_IO           = -11,
    VPC_ERR_NOMEM        = -12
};

/* Exit codes passed to on_exit() besides QEMU's own status. */
enum {
    VPC_EXIT_INIT_FAILED = -100, /* qemu_init() returned non-zero            */
    VPC_EXIT_CALLED_EXIT = -101  /* QEMU called exit() on its thread         */
};

/* Stack size of the QEMU main thread (QEMU's main() normally gets 8 MB). */
#define VPC_QEMU_STACK_SIZE (16u * 1024u * 1024u)

/* sun_path is 104 bytes on Darwin, including the NUL. */
#define VPC_UNIX_PATH_MAX 104

typedef void (*vpc_exit_cb)(int code, void *ctx);
typedef void (*vpc_serial_read_cb)(const void *data, size_t len, void *ctx);
/* Called once when the serial connection ends (EOF, error or disconnect). */
typedef void (*vpc_serial_closed_cb)(void *ctx);

/*
 * Start a VM.
 *
 * dylib_path: absolute path to the QEMU image, e.g.
 *   <App>/Frameworks/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu
 *   (JIT build) or the TCI build's path; the caller decides which.
 * argc/argv:  full QEMU command line, argv[0] = "qemu-system-aarch64".
 *             The strings are deep-copied; the caller may free them after
 *             the call returns.
 * on_exit:    invoked exactly once, on the QEMU thread, when QEMU is done:
 *             code = qemu_main_loop() status (0 = normal quit/shutdown),
 *             or VPC_EXIT_INIT_FAILED / VPC_EXIT_CALLED_EXIT. May be NULL.
 *
 * If argv contains "-qmp unix:<path>,..." the QMP path is remembered for
 * vpc_vm_stop() (override with vpc_vm_set_qmp_path()).
 *
 * Returns VPC_OK once the thread has been started (QEMU's own init errors
 * arrive later through on_exit), or a negative VPC_ERR_*.
 */
int vpc_vm_start(const char *dylib_path, int argc, const char **argv,
                 void (*on_exit)(int code, void *ctx), void *ctx);

/*
 * Same as vpc_vm_start(), plus an optional pre-allocated, dual-mapped JIT
 * region for TCG (see vpc_jit_region_alloc()). If jit_rx/jit_rw/jit_size
 * are all non-NULL/non-zero AND the dylib exports the OPTIONAL symbol
 *     void qemu_ios_set_jit_region(void *rx, void *rw, size_t size);
 * it is called on the QEMU thread right before qemu_init(). If the symbol
 * is missing (stock UTM build) the region is ignored and TCG allocates its
 * own buffer (split-wx=on uses its own mirror mapping). Pass NULL/0 for the
 * TCI build. vpc_vm_start() == vpc_vm_start_ex(..., NULL, NULL, 0).
 */
int vpc_vm_start_ex(const char *dylib_path, int argc, const char **argv,
                    void (*on_exit)(int code, void *ctx), void *ctx,
                    void *jit_rx, void *jit_rw, size_t jit_size);

/*
 * Allocate a dual-mapped JIT region the UTM/"split-wx" way, without MAP_JIT:
 *   1. vm_allocate()  -> RW view (writable, never executable)
 *   2. vm_remap(copy=FALSE) of the same pages -> second view
 *   3. mprotect(second view, PROT_READ|PROT_EXEC) -> RX view
 * Step 3 only succeeds while the process is CS_DEBUGGED (a debugger such as
 * Xcode / StikDebug / SideStore's JIT enabler attached at least once);
 * otherwise VPC_ERR_IO with errno EPERM/EACCES and both views are released.
 * On iOS 26+ devices with TXM the kernel additionally requires the attached
 * debugger to approve executable mappings (StikDebug's JIT script /
 * "brk" handshake) - see INTEGRATION.md. size is rounded up to 16 KiB pages.
 * The region must outlive QEMU, i.e. never free it while QEMU may run.
 */
int vpc_jit_region_alloc(size_t size, void **out_rx, void **out_rw);

/* Release a region from vpc_jit_region_alloc() (only if QEMU never used it). */
void vpc_jit_region_free(void *rx, void *rw, size_t size);

/*
 * Stop the running VM: connect to QMP, consume the greeting, send
 * qmp_capabilities, then {"execute":"quit"}. If QMP is unreachable or
 * fails, fall back to qemu_system_killed(SIGTERM) inside the library (the
 * same async-signal-safe path QEMU's own SIGTERM handler uses).
 * Waits up to ~10 s for the QEMU thread to finish.
 * Returns VPC_OK if QEMU exited, VPC_ERR_TIMEOUT if it is still running,
 * VPC_ERR_NOT_RUNNING if nothing runs. Blocking: do not call on main thread.
 */
int vpc_vm_stop(void);

/* Same as vpc_vm_stop() but with an explicit wait in milliseconds. */
int vpc_vm_stop_timeout(int timeout_ms);

/*
 * Ask the guest to shut down (ACPI power button: {"execute":
 * "system_powerdown"}). Returns immediately after QMP acknowledged; the
 * guest OS decides when to power off, which then ends QEMU normally.
 */
int vpc_vm_powerdown(void);

/* Override the QMP unix socket path detected from argv. */
int vpc_vm_set_qmp_path(const char *path);

/*
 * Run one QMP command on a fresh connection (greeting + qmp_capabilities
 * handled). `json` is a full command object, e.g.
 *   {"execute":"query-status"}
 * The first reply line that is not an asynchronous event is copied to
 * `reply` (NUL-terminated, truncated to reply_size) if reply != NULL.
 * Returns VPC_OK, VPC_ERR_PROTOCOL if QMP answered {"error":...}, or another
 * VPC_ERR_*. Note: a "-qmp ...,server=on" socket accepts ONE client at a
 * time, so keep no other permanent QMP connection open.
 */
int vpc_qmp_execute(const char *json, char *reply, size_t reply_size,
                    int timeout_ms);

/* 1 while the QEMU thread is alive. */
int vpc_vm_is_running(void);

/* 1 if this process can still start a VM (nothing ran yet). */
int vpc_vm_can_start(void);

/*
 * Serial console. Connects (as a client) to the chardev socket created by
 *   -chardev socket,id=ser0,path=<path>,server=on,wait=off -serial chardev:ser0
 * Retries for up to `retry_ms` because QEMU creates the socket during
 * qemu_init(), slightly after vpc_vm_start() returned.
 * Bytes from the guest are delivered to read_cb on a dedicated reader
 * thread; closed_cb (may be NULL) fires once when the connection ends.
 * Only one serial connection at a time.
 */
int vpc_serial_connect(const char *socket_path, int retry_ms,
                       vpc_serial_read_cb read_cb,
                       vpc_serial_closed_cb closed_cb, void *ctx);

/* Write bytes to the guest's serial port (blocking until all written). */
ssize_t vpc_serial_write(const void *data, size_t len);

/* Disconnect the serial console (safe to call when not connected). */
void vpc_serial_disconnect(void);

/* Description of the last error on the CALLING thread (thread-local). */
const char *vpc_last_error(void);

#ifdef __cplusplus
}
#endif

#endif /* VPCQEMU_H */
