#import "PowerUIBridge.h"

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>

static id shared_client(void) {
    static id client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) == NULL) {
            return;
        }
        Class type = NSClassFromString(@"PowerUISmartChargeClient");
        SEL initializer = NSSelectorFromString(@"initWithClientName:");
        if (type == Nil || ![type instancesRespondToSelector:initializer]) {
            return;
        }
        client = ((id (*)(id, SEL, NSString *))objc_msgSend)([type alloc], initializer, @"soglia");
    });
    return client;
}

PowerUIStatus powerui_status(void) {
    PowerUIStatus status = {false, false, 0};
    @autoreleasepool {
        id client = shared_client();
        SEL enabledSelector = NSSelectorFromString(@"isMCLCurrentlyEnabled:");
        SEL limitSelector = NSSelectorFromString(@"getMCLLimitWithError:");
        if (client == nil || ![client respondsToSelector:enabledSelector] || ![client respondsToSelector:limitSelector]) {
            return status;
        }
        NSError *error = nil;
        unsigned long long enabled = ((unsigned long long (*)(id, SEL, NSError **))objc_msgSend)(client, enabledSelector, &error);
        if (error != nil) {
            return status;
        }
        unsigned char limit = ((unsigned char (*)(id, SEL, NSError **))objc_msgSend)(client, limitSelector, &error);
        if (error != nil) {
            return status;
        }
        status.available = true;
        status.enabled = enabled != 0;
        status.limit = limit;
    }
    return status;
}
