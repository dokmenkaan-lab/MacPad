#include "EntitlementChecker.h"

#include <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#include <stdint.h>
#include <sys/sysctl.h>
#include <unistd.h>

extern CFTypeRef SecTaskCopyValueForEntitlement(void *task, CFStringRef entitlement, CFErrorRef *error);
extern void *SecTaskCreateFromSelf(CFAllocatorRef allocator);

#define MACPAD_CS_OPS_STATUS 0
#define MACPAD_CS_DEBUGGED 0x10000000U
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

bool MacPadHasGetTaskAllow(void) {
    void *task = SecTaskCreateFromSelf(NULL);
    if (task == NULL) {
        return false;
    }
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("get-task-allow"), NULL);
    bool result = (value == kCFBooleanTrue);
    if (value != NULL) {
        CFRelease(value);
    }
    CFRelease(task);
    return result;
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
    // Never execute brk #0xf00d unless a debugger is actively traced and CS_DEBUGGED is set.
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
