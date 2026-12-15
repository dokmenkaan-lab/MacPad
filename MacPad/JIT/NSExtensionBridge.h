#ifndef MACPAD_NS_EXTENSION_BRIDGE_H
#define MACPAD_NS_EXTENSION_BRIDGE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * _Nullable MacPadDiscoverJITHelperIdentifier(void);

FOUNDATION_EXPORT void MacPadInvokeJITHelperExtension(
    NSString *extensionIdentifier,
    NSData *requestPayload,
    void (^completion)(NSData * _Nullable responsePayload, NSError * _Nullable error)
);

NS_ASSUME_NONNULL_END

#endif
