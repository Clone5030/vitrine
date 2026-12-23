// Core/SGKeychain.h in memory: a command line check has no business in the Mac's own Keychain.
#import "Core/SGKeychain.h"

static NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *services(void) {
    static NSMutableDictionary *all;
    if (!all) all = [NSMutableDictionary dictionary];
    return all;
}

NSString *SGKeychainRead(NSString *service, NSString *account) {
    return services()[service][account];
}

OSStatus SGKeychainStore(NSString *service, NSString *account, NSString *value) {
    if (!services()[service]) services()[service] = [NSMutableDictionary dictionary];
    services()[service][account] = value;
    return errSecSuccess;
}

NSArray<NSString *> *SGKeychainAccounts(NSString *service) {
    return services()[service].allKeys ?: @[];
}

void SGKeychainForget(NSString *service) {
    [services() removeObjectForKey:service];
}
