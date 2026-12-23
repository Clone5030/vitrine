// Owner lock: this fork's builds are personal. On any phone but the owner's, Spotify quits at load,
// before its UI or the debug report starts. Two gates in the constructor below. A skilled person can
// edit the check out of the file; this is to keep a leaked build dead on a stranger's phone, not to
// stand against one.

#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonCrypto.h>
#import <Security/Security.h>
#import <dlfcn.h>
#import <unistd.h>
#import "SGDeviceLock.h"

// SHA256 of the owner's install id (the debug report's "install XXXXXXXX" line), so the raw id
// never sits in this public repo.
static NSString *const kInstallHash = @"9d6ab682191728a1ac1e54043d2e4f9c86d20360976bd402101fce9be9020562";
// The owner hardware id's SHA256 (first 16 hex chars), from the debug report's "device" line once a
// build carrying this file has run on his phone. Empty until then, and the hardware gate stays open:
// the install gate alone still locks every other phone.
static NSString *const kDeviceHash = @"";

static NSString *sha256(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

// The hardware id MobileGestalt keeps, the same value after reinstalls and updates; nil where this
// install method can't read it.
static NSString *hardwareID(void) {
    void *handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (!handle) return nil;
    CFPropertyListRef (*copyAnswer)(CFStringRef) = dlsym(handle, "MGCopyAnswer");
    if (!copyAnswer) return nil;
    id value = CFBridgingRelease(copyAnswer(CFSTR("UniqueDeviceID")));
    return [value isKindOfClass:NSString.class] ? value : nil;
}

NSString *SGDeviceHardwareHash(void) {
    NSString *hardware = hardwareID();
    return hardware ? [sha256(hardware) substringToIndex:16] : nil;
}

static NSString *keychainInstall(void) {
    NSDictionary *query = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                            (__bridge id)kSecAttrService: @"vitrine.owner",
                            (__bridge id)kSecReturnData: @YES};
    CFTypeRef data = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &data) != errSecSuccess || !data) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(data) encoding:NSUTF8StringEncoding];
}

static void keychainSave(NSString *install) {
    NSDictionary *query = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                            (__bridge id)kSecAttrService: @"vitrine.owner"};
    SecItemDelete((__bridge CFDictionaryRef)query);
    NSMutableDictionary *item = [query mutableCopy];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    item[(__bridge id)kSecValueData] = [install dataUsingEncoding:NSUTF8StringEncoding];
    SecItemAdd((__bridge CFDictionaryRef)item, NULL);
}

// The install id the debug report made on first run, mirrored into the keychain so a delete and
// reinstall of Spotify still finds it. The keychain survives app deletion; only an erase clears it.
static NSString *savedInstallID(void) {
    NSString *install = keychainInstall() ?: [NSUserDefaults.standardUserDefaults stringForKey:@"spotifyglass.sing.telemetryId"];
    // Only the owner's own id is ever mirrored; anything else found here leaves the keychain alone.
    if (install && [sha256(install) isEqualToString:kInstallHash]) keychainSave(install);
    return install;
}

__attribute__((constructor)) static void SGDeviceLockCheck(void) {
    NSString *hardware = hardwareID();
    if (hardware && kDeviceHash.length) {
        if (![[sha256(hardware) substringToIndex:16] isEqualToString:kDeviceHash]) _exit(0);
        return;
    }
    // The hardware gate unarmed (or unreadable on this install): the install id gates instead. A
    // The install id gates the app. A
    // fresh install on any other phone has no id at all and quits here; the owner's phone already
    // holds its own in his settings or the keychain.
    NSString *install = savedInstallID();
    if (!install || ![sha256(install) isEqualToString:kInstallHash]) _exit(0);
}
