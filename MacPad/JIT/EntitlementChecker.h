#ifndef MACPAD_ENTITLEMENT_CHECKER_H
#define MACPAD_ENTITLEMENT_CHECKER_H

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

bool MacPadHasGetTaskAllow(void);
bool MacPadIsCSDebugged(void);
bool MacPadIsDebuggerAttached(void);

void *JIT26PrepareRegion(void *address, size_t length);
void JIT26Detach(void);
bool MacPadRunUniversalJITSelfTest(void);

bool MacPadPrepareSplitWXJITPool(size_t requestedBytes, bool useTXMBreakpoint);
size_t MacPadGetPreparedJITPoolBytes(void);
bool macpad_jit_acquire_region(size_t requestedSize, void **outRW, void **outRX, size_t *outSize);

#ifdef __cplusplus
}
#endif

#endif
