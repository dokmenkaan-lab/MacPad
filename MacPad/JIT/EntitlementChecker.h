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

#ifdef __cplusplus
}
#endif

#endif
