#include "EntitlementChecker.h"

#include <arpa/inet.h>
#include <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <unistd.h>

#define MACPAD_CS_OPS_STATUS 0
#define MACPAD_CS_OPS_ENTITLEMENTS_BLOB 7
#define MACPAD_CSMAGIC_EMBEDDED_ENTITLEMENTS 0xfade7171U
#define MACPAD_CS_DEBUGGED 0x10000000U
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

static pthread_mutex_t g_jit_pool_mutex = PTHREAD_MUTEX_INITIALIZER;
static void *g_jit_pool_rw = NULL;
static void *g_jit_pool_rx = NULL;
static size_t g_jit_pool_size = 0;
static bool g_jit_pool_consumed = false;

static size_t macpad_clamp_align_jit_size(size_t requestedBytes) {
    const size_t minSize = 32ULL * 1024ULL * 1024ULL;
    const size_t maxSize = 512ULL * 1024ULL * 1024ULL;
    const size_t pageSize = 16384ULL;

    size_t clamped = requestedBytes;
    if (clamped < minSize) {
        clamped = minSize;
    } else if (clamped > maxSize) {
        clamped = maxSize;
    }
    return ((clamped + pageSize - 1ULL) / pageSize) * pageSize;
}

bool MacPadHasGetTaskAllow(void) {
    if (MacPadIsCSDebugged()) {
        return true;
    }

    uint8_t blob[16384];
    memset(blob, 0, sizeof(blob));
    if (csops(getpid(), MACPAD_CS_OPS_ENTITLEMENTS_BLOB, blob, sizeof(blob) - 1) != 0) {
        return false;
    }

    uint32_t rawMagic = 0;
    uint32_t rawLen = 0;
    memcpy(&rawMagic, blob, sizeof(rawMagic));
    memcpy(&rawLen, blob + 4, sizeof(rawLen));

    uint32_t magic = ntohl(rawMagic);
    uint32_t blobLen = ntohl(rawLen);
    if (magic != MACPAD_CSMAGIC_EMBEDDED_ENTITLEMENTS || blobLen <= 8) {
        return false;
    }
    if (blobLen > (uint32_t)(sizeof(blob) - 1)) {
        blobLen = (uint32_t)(sizeof(blob) - 1);
    }

    bool allowed = false;
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, blob + 8, (CFIndex)(blobLen - 8));
    if (data != NULL) {
        CFPropertyListRef plist = CFPropertyListCreateWithData(
            kCFAllocatorDefault,
            data,
            kCFPropertyListImmutable,
            NULL,
            NULL
        );
        CFRelease(data);
        if (plist != NULL) {
            if (CFGetTypeID(plist) == CFDictionaryGetTypeID()) {
                CFDictionaryRef dict = (CFDictionaryRef)plist;
                if (CFDictionaryGetValue(dict, CFSTR("get-task-allow")) == kCFBooleanTrue ||
                    CFDictionaryGetValue(dict, CFSTR("com.apple.private.security.no-container")) == kCFBooleanTrue) {
                    allowed = true;
                }
            }
            CFRelease(plist);
            return allowed;
        }
    }

    blob[blobLen] = '\0';
    const char *xml = (const char *)(blob + 8);
    const char *key = strstr(xml, "get-task-allow");
    if (key != NULL) {
        const char *trueTag = strstr(key, "<true/>");
        if (trueTag != NULL && (trueTag - key) < 128) {
            return true;
        }
    }
    return false;
}

bool MacPadIsCSDebugged(void) {
    uint32_t flags = 0;
    if (csops(getpid(), MACPAD_CS_OPS_STATUS, &flags, sizeof(flags)) != 0) {
        return false;
    }
    return (flags & MACPAD_CS_DEBUGGED) != 0;
}

bool MacPadIsDebuggerAttached(void) {
    struct kinfo_proc info;
    size_t size = sizeof(info);
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    info.kp_proc.p_flag = 0;
    if (sysctl(mib, 4, &info, &size, NULL, 0) != 0) {
        return false;
    }
    return (info.kp_proc.p_flag & P_TRACED) != 0;
}

#if defined(__aarch64__) && TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR
__attribute__((noinline, optnone, naked))
void JIT26Detach(void) {
    __asm__(
        "mov x16, #0\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}

__attribute__((noinline, optnone, naked))
void *JIT26PrepareRegion(void *address, size_t length) {
    __asm__(
        "mov x16, #1\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}
#else
void JIT26Detach(void) {
}

void *JIT26PrepareRegion(void *address, size_t length) {
    (void)address;
    (void)length;
    return NULL;
}
#endif

bool MacPadRunUniversalJITSelfTest(void) {
#if defined(__aarch64__) && TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR
    if (!MacPadIsCSDebugged() || !MacPadIsDebuggerAttached()) {
        return false;
    }
    void *region = JIT26PrepareRegion(NULL, 65536);
    JIT26Detach();
    return region != NULL;
#else
    return MacPadIsCSDebugged();
#endif
}

bool MacPadPrepareSplitWXJITPool(size_t requestedBytes, bool useTXMBreakpoint) {
    size_t targetSize = macpad_clamp_align_jit_size(requestedBytes);

    pthread_mutex_lock(&g_jit_pool_mutex);
    if (g_jit_pool_rw != NULL && g_jit_pool_rx != NULL && !g_jit_pool_consumed) {
        pthread_mutex_unlock(&g_jit_pool_mutex);
        return true;
    }

#if defined(__aarch64__) && TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR
    if (!MacPadIsCSDebugged()) {
        pthread_mutex_unlock(&g_jit_pool_mutex);
        return false;
    }

    if (useTXMBreakpoint) {
        if (!MacPadIsDebuggerAttached()) {
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }
        void *rxPtr = JIT26PrepareRegion(NULL, targetSize);
        if (rxPtr == NULL) {
            JIT26Detach();
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }

        vm_address_t rwAddr = 0;
        vm_prot_t curProt = VM_PROT_NONE;
        vm_prot_t maxProt = VM_PROT_NONE;
        kern_return_t kr = vm_remap(
            mach_task_self(),
            &rwAddr,
            targetSize,
            0,
            VM_FLAGS_ANYWHERE,
            mach_task_self(),
            (vm_address_t)rxPtr,
            FALSE,
            &curProt,
            &maxProt,
            VM_INHERIT_NONE
        );
        if (kr != KERN_SUCCESS) {
            JIT26Detach();
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }

        kr = vm_protect(mach_task_self(), rwAddr, targetSize, FALSE, VM_PROT_READ | VM_PROT_WRITE);
        if (kr != KERN_SUCCESS) {
            vm_deallocate(mach_task_self(), rwAddr, targetSize);
            JIT26Detach();
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }

        g_jit_pool_rw = (void *)rwAddr;
        g_jit_pool_rx = rxPtr;
        g_jit_pool_size = targetSize;
        g_jit_pool_consumed = false;
        JIT26Detach();
        pthread_mutex_unlock(&g_jit_pool_mutex);
        return true;
    } else {
        void *rwPtr = mmap(NULL, targetSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (rwPtr == MAP_FAILED) {
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }

        vm_address_t rxAddr = 0;
        vm_prot_t curProt = VM_PROT_NONE;
        vm_prot_t maxProt = VM_PROT_NONE;
        kern_return_t kr = vm_remap(
            mach_task_self(),
            &rxAddr,
            targetSize,
            0,
            VM_FLAGS_ANYWHERE,
            mach_task_self(),
            (vm_address_t)rwPtr,
            FALSE,
            &curProt,
            &maxProt,
            VM_INHERIT_NONE
        );
        if (kr != KERN_SUCCESS) {
            munmap(rwPtr, targetSize);
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }

        kr = vm_protect(mach_task_self(), rxAddr, targetSize, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
        if (kr != KERN_SUCCESS) {
            vm_deallocate(mach_task_self(), rxAddr, targetSize);
            munmap(rwPtr, targetSize);
            pthread_mutex_unlock(&g_jit_pool_mutex);
            return false;
        }

        g_jit_pool_rw = rwPtr;
        g_jit_pool_rx = (void *)rxAddr;
        g_jit_pool_size = targetSize;
        g_jit_pool_consumed = false;
        pthread_mutex_unlock(&g_jit_pool_mutex);
        return true;
    }
#else
    (void)useTXMBreakpoint;
    void *simBuf = mmap(NULL, targetSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (simBuf == MAP_FAILED) {
        pthread_mutex_unlock(&g_jit_pool_mutex);
        return false;
    }
    g_jit_pool_rw = simBuf;
    g_jit_pool_rx = simBuf;
    g_jit_pool_size = targetSize;
    g_jit_pool_consumed = false;
    pthread_mutex_unlock(&g_jit_pool_mutex);
    return true;
#endif
}

size_t MacPadGetPreparedJITPoolBytes(void) {
    pthread_mutex_lock(&g_jit_pool_mutex);
    size_t size = g_jit_pool_size;
    pthread_mutex_unlock(&g_jit_pool_mutex);
    return size;
}

__attribute__((used, visibility("default")))
bool macpad_jit_acquire_region(size_t requestedSize, void **outRW, void **outRX, size_t *outSize) {
    (void)requestedSize;
    if (outRW == NULL || outRX == NULL || outSize == NULL) {
        return false;
    }

    pthread_mutex_lock(&g_jit_pool_mutex);
    if (g_jit_pool_rw != NULL && g_jit_pool_rx != NULL && g_jit_pool_size > 0 && !g_jit_pool_consumed) {
        *outRW = g_jit_pool_rw;
        *outRX = g_jit_pool_rx;
        *outSize = g_jit_pool_size;
        g_jit_pool_consumed = true;
        pthread_mutex_unlock(&g_jit_pool_mutex);
        return true;
    }
    pthread_mutex_unlock(&g_jit_pool_mutex);
    return false;
}
