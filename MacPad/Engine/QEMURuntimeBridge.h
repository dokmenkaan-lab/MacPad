#ifndef MACPAD_QEMU_RUNTIME_BRIDGE_H
#define MACPAD_QEMU_RUNTIME_BRIDGE_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*MacPadQEMULogCallback)(const char *line, void *context);
typedef void (*MacPadQEMUExitCallback)(int exitCode, void *context);

bool MacPadIsQEMUFrameworkAvailable(void);

bool MacPadStartQEMU(
    int argc,
    const char * const *argv,
    MacPadQEMULogCallback logCallback,
    MacPadQEMUExitCallback exitCallback,
    void *context
);

#ifdef __cplusplus
}
#endif

#endif
