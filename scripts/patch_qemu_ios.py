#!/usr/bin/env python3
"""
Applies minimal, idempotent patches to official upstream QEMU 9.2.2 so
x86_64-softmmu compiles cleanly for arm64 iOS as an embeddable shared library
(libmacpad-qemu-system-x86_64.dylib) with libucontext coroutines and a
host-provided split-W^X TXM JIT region hook.
"""

import sys
from pathlib import Path


def patch_file(path: Path, transform_name: str, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    if new in text:
        print(f"[patch_qemu_ios] Already applied: {transform_name} ({path.name})")
        return
    if old not in text:
        raise RuntimeError(f"Anchor not found for {transform_name} in {path}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    print(f"[patch_qemu_ios] Applied: {transform_name} ({path.name})")


def patch_osdep(qemu_dir: Path) -> None:
    osdep = qemu_dir / "include" / "qemu" / "osdep.h"
    old_darwin = """#ifdef __APPLE__
#define daemon qemu_fake_daemon_function
#include <stdlib.h>
#undef daemon
QEMU_EXTERN_C int daemon(int, int);
#endif"""
    new_darwin = old_darwin + "\n\n#ifdef __APPLE__\n#include <TargetConditionals.h>\n#endif"
    patch_file(osdep, "osdep TargetConditionals include", old_darwin, new_darwin)

    old_jit = """#ifdef __APPLE__
static inline void qemu_thread_jit_execute(void)
{
    pthread_jit_write_protect_np(true);
}

static inline void qemu_thread_jit_write(void)
{
    pthread_jit_write_protect_np(false);
}"""
    new_jit = """#if defined(__APPLE__) && !TARGET_OS_IPHONE
static inline void qemu_thread_jit_execute(void)
{
    pthread_jit_write_protect_np(true);
}

static inline void qemu_thread_jit_write(void)
{
    pthread_jit_write_protect_np(false);
}"""
    patch_file(osdep, "osdep iOS pthread_jit_write_protect_np guard", old_jit, new_jit)


def patch_coroutine_ucontext(qemu_dir: Path) -> None:
    coro = qemu_dir / "util" / "coroutine-ucontext.c"
    old = '#include "qemu/osdep.h"\n#include <ucontext.h>'
    new = """#include "qemu/osdep.h"
#if defined(__APPLE__) && TARGET_OS_IPHONE
#include <libucontext/libucontext.h>
#define ucontext_t libucontext_ucontext_t
#define getcontext libucontext_getcontext
#define setcontext libucontext_setcontext
#define makecontext libucontext_makecontext
#define swapcontext libucontext_swapcontext
#else
#include <ucontext.h>
#endif"""
    patch_file(coro, "libucontext for iOS coroutines", old, new)


def patch_char_pty(qemu_dir: Path) -> None:
    pty = qemu_dir / "chardev" / "char-pty.c"
    old_hdr = """#elif defined CONFIG_BSD
# include <termios.h>
# if defined(__FreeBSD__) || defined(__FreeBSD_kernel__) || defined(__DragonFly__)
#  include <libutil.h>
# else
#  include <util.h>
# endif"""
    new_hdr = """#elif defined CONFIG_BSD
# include <termios.h>
# if defined(__APPLE__) && TARGET_OS_IPHONE
  /* <util.h> openpty is unavailable on iOS */
# elif defined(__FreeBSD__) || defined(__FreeBSD_kernel__) || defined(__DragonFly__)
#  include <libutil.h>
# else
#  include <util.h>
# endif"""
    patch_file(pty, "char-pty iOS header guard", old_hdr, new_hdr)

    old_fn = """static int qemu_openpty_raw(int *aslave, char *pty_name)
{
    int amaster;"""
    new_fn = """static int qemu_openpty_raw(int *aslave, char *pty_name)
{
#if defined(__APPLE__) && TARGET_OS_IPHONE
    (void)aslave;
    (void)pty_name;
    errno = ENOSYS;
    return -1;
#else
    int amaster;"""
    patch_file(pty, "char-pty iOS openpty stub start", old_fn, new_fn)

    old_end = """    if (pty_name) {
        strcpy(pty_name, q_ptsname(amaster));
    }

    return amaster;
}"""
    new_end = """    if (pty_name) {
        strcpy(pty_name, q_ptsname(amaster));
    }

    return amaster;
#endif
}"""
    patch_file(pty, "char-pty iOS openpty stub end", old_end, new_end)


def patch_os_posix(qemu_dir: Path) -> None:
    os_posix = qemu_dir / "os-posix.c"
    old_start = """void os_daemonize(void)
{
    if (daemonize) {
        pid_t pid;"""
    new_start = """void os_daemonize(void)
{
#if defined(__APPLE__) && TARGET_OS_IPHONE
    if (daemonize) {
        fprintf(stderr, "daemonize is not supported on iOS\\n");
        exit(1);
    }
#else
    if (daemonize) {
        pid_t pid;"""
    patch_file(os_posix, "os_daemonize iOS fork guard start", old_start, new_start)

    old_end = """        signal(SIGTSTP, SIG_IGN);
        signal(SIGTTOU, SIG_IGN);
        signal(SIGTTIN, SIG_IGN);
    }
}"""
    new_end = """        signal(SIGTSTP, SIG_IGN);
        signal(SIGTTOU, SIG_IGN);
        signal(SIGTTIN, SIG_IGN);
    }
#endif
}"""
    patch_file(os_posix, "os_daemonize iOS fork guard end", old_end, new_end)


def patch_file_posix(qemu_dir: Path) -> None:
    file_posix = qemu_dir / "block" / "file-posix.c"
    old_hdr = """#if defined(__APPLE__) && (__MACH__)
#include <sys/ioctl.h>
#if defined(HAVE_HOST_BLOCK_DEVICE)
#include <paths.h>
#include <sys/param.h>
#include <sys/mount.h>"""
    new_hdr = """#if defined(__APPLE__) && (__MACH__)
#include <sys/ioctl.h>
#include <sys/param.h>
#include <sys/mount.h>
#if defined(HAVE_HOST_BLOCK_DEVICE)
#include <paths.h>"""
    patch_file(file_posix, "file-posix iOS sys/mount.h include", old_hdr, new_hdr)


def patch_rcu(qemu_dir: Path) -> None:
    rcu = qemu_dir / "util" / "rcu.c"
    old = """static void __attribute__((__constructor__)) rcu_init(void)
{
    smp_mb_global_init();
#ifdef CONFIG_POSIX
    pthread_atfork(rcu_init_lock, rcu_init_unlock, rcu_init_child);
#endif
    rcu_init_complete();
}"""
    new = """static void __attribute__((__constructor__)) rcu_init(void)
{
    smp_mb_global_init();
#if defined(CONFIG_POSIX) && (!defined(__APPLE__) || !TARGET_OS_IPHONE)
    pthread_atfork(rcu_init_lock, rcu_init_unlock, rcu_init_child);
#endif
    rcu_init_complete();
}"""
    patch_file(rcu, "rcu iOS pthread_atfork guard", old, new)


def patch_cpuinfo_aarch64(qemu_dir: Path) -> None:
    cpuinfo = qemu_dir / "util" / "cpuinfo-aarch64.c"
    old = """    assert(errno == ENOENT);
    return false;"""
    new = """    /* iPadOS sandbox may return EPERM or EINVAL for hw.optional.arm.FEAT_* sysctls */
    return false;"""
    patch_file(cpuinfo, "cpuinfo-aarch64 iOS sysctl errno guard", old, new)


def patch_cacheflush(qemu_dir: Path) -> None:
    cacheflush = qemu_dir / "util" / "cacheflush.c"
    old = """#elif defined(CONFIG_DARWIN)
# include <sys/sysctl.h>
static void sys_cache_info(int *isize, int *dsize)
{
    /* There's only a single sysctl for both I/D cache line sizes.  */
    long size;
    size_t len = sizeof(size);
    if (!sysctlbyname("hw.cachelinesize", &size, &len, NULL, 0)) {
        *isize = *dsize = size;
    }
}"""
    new = """#elif defined(CONFIG_DARWIN)
# include <sys/sysctl.h>
static void sys_cache_info(int *isize, int *dsize)
{
    /* Zero-init 64-bit buffer and validate power-of-two before assigning on arm64 iOS. */
    uint64_t size = 0;
    size_t len = sizeof(size);
    if (sysctlbyname("hw.cachelinesize", &size, &len, NULL, 0) == 0 &&
        size > 0 && size <= 4096 && (size & (size - 1)) == 0) {
        *isize = *dsize = (int)size;
    }
}"""
    patch_file(cacheflush, "cacheflush iOS hw.cachelinesize guard", old, new)


def patch_main(qemu_dir: Path) -> None:
    main_c = qemu_dir / "system" / "main.c"
    old = """int main(int argc, char **argv)
{
    qemu_init(argc, argv);
    return qemu_main();
}"""
    new = """#include <unistd.h>
extern int optind;
#ifdef __APPLE__
extern int optreset;
#endif

__attribute__((visibility("default")))
int macpad_qemu_run(int argc, char **argv)
{
    optind = 1;
#ifdef __APPLE__
    optreset = 1;
#endif
    qemu_init(argc, argv);
    return qemu_main();
}"""
    patch_file(main_c, "macpad_qemu_run shared entry point", old, new)


def patch_tcg_region(qemu_dir: Path) -> None:
    region_c = qemu_dir / "tcg" / "region.c"
    old_darwin = """#ifdef CONFIG_DARWIN
#include <mach/mach.h>

extern kern_return_t mach_vm_remap(vm_map_t target_task,
                                   mach_vm_address_t *target_address,
                                   mach_vm_size_t size,
                                   mach_vm_offset_t mask,
                                   int flags,
                                   vm_map_t src_task,
                                   mach_vm_address_t src_address,
                                   boolean_t copy,
                                   vm_prot_t *cur_protection,
                                   vm_prot_t *max_protection,
                                   vm_inherit_t inheritance);

static int alloc_code_gen_buffer_splitwx_vmremap(size_t size, Error **errp)
{
    kern_return_t ret;
    mach_vm_address_t buf_rw, buf_rx;
    vm_prot_t cur_prot, max_prot;

    /* Map the read-write portion via normal anon memory. */
    if (!alloc_code_gen_buffer_anon(size, PROT_READ | PROT_WRITE,
                                    MAP_PRIVATE | MAP_ANONYMOUS, errp)) {
        return -1;
    }

    buf_rw = (mach_vm_address_t)region.start_aligned;
    buf_rx = 0;
    ret = mach_vm_remap(mach_task_self(),
                        &buf_rx,
                        size,
                        0,
                        VM_FLAGS_ANYWHERE,
                        mach_task_self(),
                        buf_rw,
                        false,
                        &cur_prot,
                        &max_prot,
                        VM_INHERIT_NONE);
    if (ret != KERN_SUCCESS) {
        /* TODO: Convert "ret" to a human readable error message. */
        error_setg(errp, "vm_remap for jit splitwx failed");
        munmap((void *)buf_rw, size);
        return -1;
    }

    if (mprotect((void *)buf_rx, size, host_prot_read_exec()) != 0) {
        error_setg_errno(errp, errno, "mprotect for jit splitwx");
        munmap((void *)buf_rx, size);
        munmap((void *)buf_rw, size);
        return -1;
    }

    tcg_splitwx_diff = buf_rx - buf_rw;
    return PROT_READ | PROT_WRITE;
}
#endif /* CONFIG_DARWIN */"""

    new_darwin = """#ifdef CONFIG_DARWIN
#include <mach/mach.h>
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <dlfcn.h>
#include <mach/vm_map.h>

typedef bool (*macpad_jit_acquire_fn)(size_t, void **, void **, size_t *);
static macpad_jit_acquire_fn g_macpad_jit_acquire_fn = NULL;

void macpad_qemu_set_jit_acquire_fn(macpad_jit_acquire_fn fn);

__attribute__((visibility("default")))
void macpad_qemu_set_jit_acquire_fn(macpad_jit_acquire_fn fn)
{
    g_macpad_jit_acquire_fn = fn;
}
#else
extern kern_return_t mach_vm_remap(vm_map_t target_task,
                                   mach_vm_address_t *target_address,
                                   mach_vm_size_t size,
                                   mach_vm_offset_t mask,
                                   int flags,
                                   vm_map_t src_task,
                                   mach_vm_address_t src_address,
                                   boolean_t copy,
                                   vm_prot_t *cur_protection,
                                   vm_prot_t *max_protection,
                                   vm_inherit_t inheritance);
#endif

static int alloc_code_gen_buffer_splitwx_vmremap(size_t size, Error **errp)
{
#if TARGET_OS_IPHONE
    macpad_jit_acquire_fn acquire_fn = g_macpad_jit_acquire_fn;
    if (acquire_fn == NULL) {
        acquire_fn = (macpad_jit_acquire_fn)dlsym(RTLD_MAIN_ONLY, "macpad_jit_acquire_region");
    }
    if (acquire_fn != NULL) {
        void *pool_rw = NULL;
        void *pool_rx = NULL;
        size_t actual_size = 0;
        if (acquire_fn(size, &pool_rw, &pool_rx, &actual_size) &&
            pool_rw != NULL && pool_rx != NULL && actual_size > 0) {
            region.start_aligned = pool_rw;
            region.total_size = actual_size;
            tcg_splitwx_diff = (uintptr_t)pool_rx - (uintptr_t)pool_rw;
            return PROT_READ | PROT_WRITE;
        }
    }

    kern_return_t ret;
    vm_address_t buf_rw, buf_rx;
    vm_prot_t cur_prot, max_prot;

    if (alloc_code_gen_buffer_anon(size, PROT_READ | PROT_WRITE,
                                   MAP_PRIVATE | MAP_ANONYMOUS, errp) < 0) {
        return -1;
    }

    buf_rw = (vm_address_t)region.start_aligned;
    buf_rx = 0;
    ret = vm_remap(mach_task_self(),
                   &buf_rx,
                   size,
                   0,
                   VM_FLAGS_ANYWHERE,
                   mach_task_self(),
                   buf_rw,
                   FALSE,
                   &cur_prot,
                   &max_prot,
                   VM_INHERIT_NONE);
    if (ret != KERN_SUCCESS) {
        error_setg(errp, "vm_remap for jit splitwx failed (%d)", ret);
        munmap((void *)buf_rw, size);
        return -1;
    }

    if (vm_protect(mach_task_self(), buf_rx, size, FALSE,
                   VM_PROT_READ | VM_PROT_EXECUTE) != KERN_SUCCESS) {
        error_setg(errp, "vm_protect RX for jit splitwx failed");
        munmap((void *)buf_rx, size);
        munmap((void *)buf_rw, size);
        return -1;
    }

    tcg_splitwx_diff = (uintptr_t)buf_rx - (uintptr_t)buf_rw;
    return PROT_READ | PROT_WRITE;
#else
    kern_return_t ret;
    mach_vm_address_t buf_rw, buf_rx;
    vm_prot_t cur_prot, max_prot;

    /* Map the read-write portion via normal anon memory. */
    if (!alloc_code_gen_buffer_anon(size, PROT_READ | PROT_WRITE,
                                    MAP_PRIVATE | MAP_ANONYMOUS, errp)) {
        return -1;
    }

    buf_rw = (mach_vm_address_t)region.start_aligned;
    buf_rx = 0;
    ret = mach_vm_remap(mach_task_self(),
                        &buf_rx,
                        size,
                        0,
                        VM_FLAGS_ANYWHERE,
                        mach_task_self(),
                        buf_rw,
                        false,
                        &cur_prot,
                        &max_prot,
                        VM_INHERIT_NONE);
    if (ret != KERN_SUCCESS) {
        /* TODO: Convert "ret" to a human readable error message. */
        error_setg(errp, "vm_remap for jit splitwx failed");
        munmap((void *)buf_rw, size);
        return -1;
    }

    if (mprotect((void *)buf_rx, size, host_prot_read_exec()) != 0) {
        error_setg_errno(errp, errno, "mprotect for jit splitwx");
        munmap((void *)buf_rx, size);
        munmap((void *)buf_rw, size);
        return -1;
    }

    tcg_splitwx_diff = buf_rx - buf_rw;
    return PROT_READ | PROT_WRITE;
#endif
}
#endif /* CONFIG_DARWIN */"""
    patch_file(region_c, "iOS TXM split-W^X hook in tcg/region.c", old_darwin, new_darwin)

    old_init = """    have_prot = alloc_code_gen_buffer(tb_size, splitwx, &error_fatal);
    assert(have_prot >= 0);"""
    new_init = """    have_prot = alloc_code_gen_buffer(tb_size, splitwx, &error_fatal);
    assert(have_prot >= 0);
    if (region.total_size > 0 && tb_size > region.total_size) {
        tb_size = region.total_size;
    }"""
    patch_file(region_c, "tcg_region_init clamp to TXM pool size", old_init, new_init)


def patch_meson(qemu_dir: Path) -> None:
    meson_build = qemu_dir / "meson.build"

    old_coro = """if host_os == 'windows'
  supported_backends += ['windows']
else
  if host_os != 'darwin' and cc.links(ucontext_probe)
    supported_backends += ['ucontext']
  endif
  supported_backends += ['sigaltstack']
endif"""
    new_coro = """if host_os == 'windows'
  supported_backends += ['windows']
else
  if host_os == 'darwin'
    supported_backends += ['ucontext']
  elif cc.links(ucontext_probe)
    supported_backends += ['ucontext']
  endif
  supported_backends += ['sigaltstack']
endif"""
    patch_file(meson_build, "enable ucontext coroutine backend on darwin/iOS", old_coro, new_coro)

    old_exe = """  foreach exe: execs
    exe_name = exe['name']
    if host_os == 'darwin'
      exe_name += '-unsigned'
    endif

    emulator = executable(exe_name, exe['sources'],
               install: true,
               c_args: c_args,
               dependencies: arch_deps + exe['dependencies'],
               objects: lib.extract_all_objects(recursive: true),
               link_depends: [block_syms, qemu_syms],
               link_args: link_args,
               win_subsystem: exe['win_subsystem'])

    if host_os == 'darwin'
      icon = 'pc-bios/qemu.rsrc'
      build_input = [emulator, files(icon)]
      install_input = [
        get_option('bindir') / exe_name,
        meson.current_source_dir() / icon
      ]
      if 'CONFIG_HVF' in config_target
        entitlements = 'accel/hvf/entitlements.plist'
        build_input += files(entitlements)
        install_input += meson.current_source_dir() / entitlements
      endif

      emulators += {exe['name'] : custom_target(exe['name'],
                   input: build_input,
                   output: exe['name'],
                   command: [entitlement, '@OUTPUT@', '@INPUT@'])
      }

      meson.add_install_script(entitlement, '--install',
                               get_option('bindir') / exe['name'],
                               install_input)
    else
      emulators += {exe['name']: emulator}
    endif"""

    new_exe = """  foreach exe: execs
    exe_name = exe['name']
    emulator = shared_library('macpad-' + exe_name, exe['sources'],
               install: true,
               c_args: c_args,
               dependencies: arch_deps + exe['dependencies'],
               objects: lib.extract_all_objects(recursive: true),
               link_depends: [block_syms, qemu_syms],
               link_args: link_args + ['-Wl,-install_name,@rpath/MacPadQEMU.framework/MacPadQEMU'])
    emulators += {exe['name']: emulator}"""
    patch_file(meson_build, "build MacPadQEMU as shared_library instead of executable", old_exe, new_exe)

    old_strchrnul = "config_host_data.set('HAVE_STRCHRNUL', cc.has_function('strchrnul'))"
    new_strchrnul = "config_host_data.set('HAVE_STRCHRNUL', host_os != 'darwin' and cc.has_function('strchrnul'))"
    patch_file(meson_build, "disable weak iOS 18.4 strchrnul on darwin", old_strchrnul, new_strchrnul)


def main() -> None:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <qemu_source_dir>", file=sys.stderr)
        sys.exit(2)

    qemu_dir = Path(sys.argv[1]).resolve()
    if not (qemu_dir / "meson.build").is_file():
        print(f"ERROR: Not a QEMU source tree: {qemu_dir}", file=sys.stderr)
        sys.exit(1)

    patch_osdep(qemu_dir)
    patch_coroutine_ucontext(qemu_dir)
    patch_char_pty(qemu_dir)
    patch_os_posix(qemu_dir)
    patch_file_posix(qemu_dir)
    patch_rcu(qemu_dir)
    patch_cpuinfo_aarch64(qemu_dir)
    patch_cacheflush(qemu_dir)
    patch_main(qemu_dir)
    patch_tcg_region(qemu_dir)
    patch_meson(qemu_dir)
    print("[patch_qemu_ios] All upstream QEMU 9.2.2 iOS patches verified.")


if __name__ == "__main__":
    main()
