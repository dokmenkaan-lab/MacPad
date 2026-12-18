#include "QEMURuntimeBridge.h"
#include "../JIT/EntitlementChecker.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef int (*macpad_qemu_run_fn)(int argc, char **argv);
typedef bool (*macpad_jit_acquire_fn)(size_t, void **, void **, size_t *);
typedef void (*macpad_qemu_set_jit_acquire_fn_t)(macpad_jit_acquire_fn);

typedef struct {
    int argc;
    char **argv;
    macpad_qemu_run_fn entryPoint;
    MacPadQEMULogCallback logCallback;
    MacPadQEMUExitCallback exitCallback;
    void *context;
} MacPadQEMULaunchArgs;

typedef struct {
    int readFD;
    MacPadQEMULogCallback logCallback;
    void *context;
} MacPadLogReaderArgs;

static pthread_mutex_t g_qemu_dl_lock = PTHREAD_MUTEX_INITIALIZER;
static void *g_qemu_handle = NULL;
static macpad_qemu_run_fn g_qemu_entry = NULL;

static bool resolve_qemu_binary_path(char *outBuf, size_t bufLen) {
    CFBundleRef mainBundle = CFBundleGetMainBundle();
    if (mainBundle == NULL) {
        return false;
    }
    CFURLRef fwURL = CFBundleCopyPrivateFrameworksURL(mainBundle);
    if (fwURL == NULL) {
        return false;
    }
    CFURLRef binURL = CFURLCreateCopyAppendingPathComponent(
        kCFAllocatorDefault,
        fwURL,
        CFSTR("MacPadQEMU.framework/MacPadQEMU"),
        false
    );
    CFRelease(fwURL);
    if (binURL == NULL) {
        return false;
    }
    Boolean ok = CFURLGetFileSystemRepresentation(binURL, true, (UInt8 *)outBuf, (CFIndex)bufLen);
    CFRelease(binURL);
    return ok == TRUE;
}

static macpad_qemu_run_fn load_qemu_entry(void) {
    pthread_mutex_lock(&g_qemu_dl_lock);
    if (g_qemu_entry != NULL) {
        macpad_qemu_run_fn cached = g_qemu_entry;
        pthread_mutex_unlock(&g_qemu_dl_lock);
        return cached;
    }

    char path[PATH_MAX];
    if (!resolve_qemu_binary_path(path, sizeof(path))) {
        pthread_mutex_unlock(&g_qemu_dl_lock);
        return NULL;
    }

    void *handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL);
    if (handle == NULL) {
        pthread_mutex_unlock(&g_qemu_dl_lock);
        return NULL;
    }

    macpad_qemu_run_fn fn = (macpad_qemu_run_fn)dlsym(handle, "macpad_qemu_run");
    if (fn == NULL) {
        pthread_mutex_unlock(&g_qemu_dl_lock);
        return NULL;
    }

    macpad_qemu_set_jit_acquire_fn_t setJitFn =
        (macpad_qemu_set_jit_acquire_fn_t)dlsym(handle, "macpad_qemu_set_jit_acquire_fn");
    if (setJitFn != NULL) {
        setJitFn(macpad_jit_acquire_region);
    }

    g_qemu_handle = handle;
    g_qemu_entry = fn;
    pthread_mutex_unlock(&g_qemu_dl_lock);
    return fn;
}

bool MacPadIsQEMUFrameworkAvailable(void) {
    char path[PATH_MAX];
    if (!resolve_qemu_binary_path(path, sizeof(path))) {
        return false;
    }
    return access(path, R_OK) == 0;
}

static void *macpad_log_reader_thread(void *arg) {
    MacPadLogReaderArgs *reader = (MacPadLogReaderArgs *)arg;
    char buffer[2048];
    char lineBuf[2048];
    size_t lineLen = 0;

    while (1) {
        ssize_t n = read(reader->readFD, buffer, sizeof(buffer));
        if (n <= 0) {
            break;
        }
        for (ssize_t i = 0; i < n; i++) {
            char ch = buffer[i];
            if (ch == '\n' || lineLen >= sizeof(lineBuf) - 2) {
                lineBuf[lineLen] = '\0';
                if (lineLen > 0 && reader->logCallback != NULL) {
                    reader->logCallback(lineBuf, reader->context);
                }
                lineLen = 0;
            } else if (ch != '\r') {
                lineBuf[lineLen++] = ch;
            }
        }
    }

    if (lineLen > 0 && reader->logCallback != NULL) {
        lineBuf[lineLen] = '\0';
        reader->logCallback(lineBuf, reader->context);
    }

    close(reader->readFD);
    free(reader);
    return NULL;
}

static void *macpad_qemu_runner_thread(void *arg) {
    MacPadQEMULaunchArgs *launch = (MacPadQEMULaunchArgs *)arg;

    int pipeFDs[2] = { -1, -1 };
    int savedStderr = -1;
    pthread_t logThread;
    bool hasLogThread = false;

    if (launch->logCallback != NULL && pipe(pipeFDs) == 0) {
        savedStderr = dup(STDERR_FILENO);
        if (savedStderr >= 0) {
            fflush(stderr);
            dup2(pipeFDs[1], STDERR_FILENO);
            close(pipeFDs[1]);
            pipeFDs[1] = -1;

            MacPadLogReaderArgs *readerArgs = calloc(1, sizeof(MacPadLogReaderArgs));
            if (readerArgs != NULL) {
                readerArgs->readFD = pipeFDs[0];
                readerArgs->logCallback = launch->logCallback;
                readerArgs->context = launch->context;
                if (pthread_create(&logThread, NULL, macpad_log_reader_thread, readerArgs) == 0) {
                    hasLogThread = true;
                } else {
                    free(readerArgs);
                    close(pipeFDs[0]);
                }
            } else {
                close(pipeFDs[0]);
            }
        } else {
            close(pipeFDs[0]);
            close(pipeFDs[1]);
        }
    }

    int rc = launch->entryPoint(launch->argc, launch->argv);

    if (savedStderr >= 0) {
        fflush(stderr);
        dup2(savedStderr, STDERR_FILENO);
        close(savedStderr);
    }
    if (hasLogThread) {
        pthread_join(logThread, NULL);
    }

    if (launch->exitCallback != NULL) {
        launch->exitCallback(rc, launch->context);
    }

    for (int i = 0; i < launch->argc; i++) {
        free(launch->argv[i]);
    }
    free(launch->argv);
    free(launch);
    return NULL;
}

bool MacPadStartQEMU(
    int argc,
    const char * const *argv,
    MacPadQEMULogCallback logCallback,
    MacPadQEMUExitCallback exitCallback,
    void *context
) {
    if (argc <= 0 || argv == NULL) {
        return false;
    }

    macpad_qemu_run_fn entry = load_qemu_entry();
    if (entry == NULL) {
        return false;
    }

    MacPadQEMULaunchArgs *launch = calloc(1, sizeof(MacPadQEMULaunchArgs));
    if (launch == NULL) {
        return false;
    }

    launch->argc = argc;
    launch->argv = calloc((size_t)argc + 1, sizeof(char *));
    if (launch->argv == NULL) {
        free(launch);
        return false;
    }

    for (int i = 0; i < argc; i++) {
        launch->argv[i] = strdup(argv[i] != NULL ? argv[i] : "");
        if (launch->argv[i] == NULL) {
            for (int j = 0; j < i; j++) {
                free(launch->argv[j]);
            }
            free(launch->argv);
            free(launch);
            return false;
        }
    }
    launch->argv[argc] = NULL;
    launch->entryPoint = entry;
    launch->logCallback = logCallback;
    launch->exitCallback = exitCallback;
    launch->context = context;

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 8 * 1024 * 1024);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);

    pthread_t qemuThread;
    int rc = pthread_create(&qemuThread, &attr, macpad_qemu_runner_thread, launch);
    pthread_attr_destroy(&attr);

    if (rc != 0) {
        for (int i = 0; i < argc; i++) {
            free(launch->argv[i]);
        }
        free(launch->argv);
        free(launch);
        return false;
    }

    return true;
}
