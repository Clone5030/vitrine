#import "Localization.h"
#import <dlfcn.h>

NSString *SAPT(NSString *english) {
    static NSString *(*lookup)(NSString *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lookup = dlsym(RTLD_DEFAULT, "SGL"); });
    return lookup && english ? lookup(english) : english;
}

NSString *SAPL(NSString *russian,NSString *english) {
    (void)russian;
    return SAPT(english);
}
