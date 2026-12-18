#import "NSExtensionBridge.h"

@interface NSExtension : NSObject
+ (nullable instancetype)extensionWithIdentifier:(NSString *)identifier error:(NSError * _Nullable * _Nullable)error;
- (nullable id<NSCopying>)beginExtensionRequestWithInputItems:(NSArray *)inputItems error:(NSError * _Nullable * _Nullable)error;
- (void)cancelExtensionRequestWithIdentifier:(id<NSCopying>)requestIdentifier;
@property (nonatomic, copy, nullable) void (^requestCompletionBlock)(id<NSCopying> requestIdentifier, NSArray * _Nullable extensionItems);
@property (nonatomic, copy, nullable) void (^requestCancellationBlock)(id<NSCopying> requestIdentifier, NSError *error);
@property (nonatomic, copy, nullable) void (^requestInterruptionBlock)(id<NSCopying> requestIdentifier);
@end

NSString * _Nullable MacPadDiscoverJITHelperIdentifier(void) {
    @try {
        NSURL *pluginsURL = [NSBundle mainBundle].builtInPlugInsURL;
        if (pluginsURL == nil) {
            return nil;
        }
        NSURL *infoURL = [pluginsURL URLByAppendingPathComponent:@"MacPadJITHelper.appex/Info.plist"];
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfURL:infoURL];
        if (plist == nil) {
            return nil;
        }
        id bundleID = plist[@"CFBundleIdentifier"];
        if ([bundleID isKindOfClass:[NSString class]] && [(NSString *)bundleID length] > 0) {
            return (NSString *)bundleID;
        }
        return nil;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

void MacPadInvokeJITHelperExtension(
    NSString *extensionIdentifier,
    NSData *requestPayload,
    void (^completion)(NSData * _Nullable responsePayload, NSError * _Nullable error)
) {
    Class extensionClass = NSClassFromString(@"NSExtension");
    if (extensionClass == nil ||
        ![extensionClass respondsToSelector:@selector(extensionWithIdentifier:error:)]) {
        NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                           code:1001
                                       userInfo:@{NSLocalizedDescriptionKey: @"NSExtension runtime class is unavailable on this OS."}];
        completion(nil, err);
        return;
    }

    NSError *lookupError = nil;
    NSExtension *extension = nil;
    @try {
        extension = [extensionClass extensionWithIdentifier:extensionIdentifier error:&lookupError];
    } @catch (NSException *exception) {
        NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                           code:1006
                                       userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"JIT helper lookup raised %@: %@", exception.name ?: @"NSException", exception.reason ?: @"unknown"]}];
        completion(nil, err);
        return;
    }

    if (extension == nil) {
        NSError *err = lookupError ?: [NSError errorWithDomain:@"com.macpad.jit"
                                                          code:1002
                                                      userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"JIT helper extension (%@) could not be loaded.", extensionIdentifier]}];
        completion(nil, err);
        return;
    }

    NSLock *finishLock = [[NSLock alloc] init];
    __block BOOL didFinish = NO;
    __block NSExtension *retainedExtension = extension;

    void (^finishOnce)(NSData * _Nullable, NSError * _Nullable) = ^(NSData * _Nullable data, NSError * _Nullable err) {
        BOOL shouldComplete = NO;
        [finishLock lock];
        if (!didFinish) {
            didFinish = YES;
            shouldComplete = YES;
        }
        [finishLock unlock];
        if (shouldComplete) {
            @try {
                retainedExtension.requestCompletionBlock = nil;
                retainedExtension.requestCancellationBlock = nil;
                retainedExtension.requestInterruptionBlock = nil;
            } @catch (NSException *exception) {
                (void)exception;
            }
            retainedExtension = nil;
            completion(data, err);
        }
    };

    @try {
        extension.requestCompletionBlock = ^(id<NSCopying> requestIdentifier, NSArray * _Nullable extensionItems) {
            (void)requestIdentifier;
            NSExtensionItem *first = ([extensionItems.firstObject isKindOfClass:[NSExtensionItem class]])
                ? (NSExtensionItem *)extensionItems.firstObject
                : nil;
            NSData *responseData = ([first.userInfo[@"MacPadJITResponse"] isKindOfClass:[NSData class]])
                ? (NSData *)first.userInfo[@"MacPadJITResponse"]
                : nil;
            if (responseData != nil) {
                finishOnce(responseData, nil);
            } else {
                NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                                   code:1003
                                               userInfo:@{NSLocalizedDescriptionKey: @"JIT helper completed without a response payload."}];
                finishOnce(nil, err);
            }
        };

        extension.requestCancellationBlock = ^(id<NSCopying> requestIdentifier, NSError *error) {
            (void)requestIdentifier;
            finishOnce(nil, error);
        };

        extension.requestInterruptionBlock = ^(id<NSCopying> requestIdentifier) {
            (void)requestIdentifier;
            NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                               code:1004
                                           userInfo:@{NSLocalizedDescriptionKey: @"JIT helper extension was interrupted by iPadOS."}];
            finishOnce(nil, err);
        };
    } @catch (NSException *exception) {
        NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                           code:1006
                                       userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"JIT helper handler setup raised %@: %@", exception.name ?: @"NSException", exception.reason ?: @"unknown"]}];
        finishOnce(nil, err);
        return;
    }

    NSExtensionItem *item = [[NSExtensionItem alloc] init];
    item.userInfo = @{ @"MacPadJITRequest": requestPayload };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @try {
            if (![extension respondsToSelector:@selector(beginExtensionRequestWithInputItems:error:)]) {
                NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                                   code:1001
                                               userInfo:@{NSLocalizedDescriptionKey: @"NSExtension request selector is unavailable on this OS."}];
                finishOnce(nil, err);
                return;
            }
            NSError *beginError = nil;
            id<NSCopying> requestID = [extension beginExtensionRequestWithInputItems:@[item] error:&beginError];
            if (requestID == nil) {
                NSError *err = beginError ?: [NSError errorWithDomain:@"com.macpad.jit"
                                                                  code:1005
                                                              userInfo:@{NSLocalizedDescriptionKey: @"Failed to begin JIT helper extension request."}];
                finishOnce(nil, err);
            }
        } @catch (NSException *exception) {
            NSError *err = [NSError errorWithDomain:@"com.macpad.jit"
                                               code:1006
                                           userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"JIT helper request raised %@: %@", exception.name ?: @"NSException", exception.reason ?: @"unknown"]}];
            finishOnce(nil, err);
        }
    });
}
