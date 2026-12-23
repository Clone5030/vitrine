// See SGKeychain.h.
#import "SGKeychain.h"
#import <os/lock.h>

static os_unfair_lock sg_lock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, id> *> *sg_cache;   // service -> account -> value or NSNull

static NSDictionary *query(NSString *service, NSString *account) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: service, (__bridge id)kSecAttrAccount: account};
}

// A nil `value` drops what is kept, so the next read asks the Keychain again.
static void cache(NSString *service, NSString *account, id value) {
    os_unfair_lock_lock(&sg_lock);
    if (!sg_cache) sg_cache = [NSMutableDictionary dictionary];
    if (!sg_cache[service]) sg_cache[service] = [NSMutableDictionary dictionary];
    sg_cache[service][account] = value;
    os_unfair_lock_unlock(&sg_lock);
}

NSString *SGKeychainRead(NSString *service, NSString *account) {
    os_unfair_lock_lock(&sg_lock);
    id cached = sg_cache[service][account];
    os_unfair_lock_unlock(&sg_lock);
    if (cached) return cached == NSNull.null ? nil : cached;

    NSMutableDictionary *asked = [query(service, account) mutableCopy];
    asked[(__bridge id)kSecReturnData] = @YES;
    asked[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef data = NULL;
    NSString *value = nil;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)asked, &data);
    if (status == errSecSuccess && data) {
        NSString *read = [[NSString alloc] initWithData:(__bridge_transfer NSData *)data encoding:NSUTF8StringEncoding];
        if (read.length) value = read;
    } else if (data) {
        CFRelease(data);
    }
    if (status == errSecSuccess || status == errSecItemNotFound) cache(service, account, value ? [value copy] : NSNull.null);
    return value;
}

OSStatus SGKeychainStore(NSString *service, NSString *account, NSString *value) {
    NSDictionary *item = query(service, account);
    if (!value.length) {
        OSStatus deleted = SecItemDelete((__bridge CFDictionaryRef)item);
        cache(service, account, NSNull.null);
        return deleted == errSecItemNotFound ? errSecSuccess : deleted;
    }
    NSDictionary *kept = @{(__bridge id)kSecValueData: [value dataUsingEncoding:NSUTF8StringEncoding],
                           (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)item, (__bridge CFDictionaryRef)kept);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *added = [item mutableCopy];
        [added addEntriesFromDictionary:kept];
        status = SecItemAdd((__bridge CFDictionaryRef)added, NULL);
    }
    cache(service, account, status == errSecSuccess ? [value copy] : nil);
    return status;
}

NSArray<NSString *> *SGKeychainAccounts(NSString *service) {
    NSDictionary *asked = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword, (__bridge id)kSecAttrService: service,
                            (__bridge id)kSecReturnAttributes: @YES, (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll};
    CFTypeRef found = NULL;
    NSMutableArray<NSString *> *accounts = [NSMutableArray array];
    if (SecItemCopyMatching((__bridge CFDictionaryRef)asked, &found) == errSecSuccess && found) {
        for (NSDictionary *attributes in (__bridge_transfer NSArray *)found) {
            NSString *account = attributes[(__bridge id)kSecAttrAccount];
            if (account) [accounts addObject:account];
        }
    }
    return accounts;
}

void SGKeychainForget(NSString *service) {
    SecItemDelete((__bridge CFDictionaryRef)@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                                              (__bridge id)kSecAttrService: service});
    os_unfair_lock_lock(&sg_lock);
    [sg_cache removeObjectForKey:service];
    os_unfair_lock_unlock(&sg_lock);
}
