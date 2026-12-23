// The mod's secrets (API keys, private IDs): generic passwords in the Keychain, which no settings export or
// diagnostics reads and Reset all leaves alone. They stay on this device. Values are read once and kept.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

NSString *SGKeychainRead(NSString *service, NSString *account);
// errSecSuccess once `value` is kept, or gone when it is nil. A stored value is changed in place, so a value that
// iOS turns down leaves the old one.
OSStatus SGKeychainStore(NSString *service, NSString *account, NSString *value);
NSArray<NSString *> *SGKeychainAccounts(NSString *service);
// Every account of one service, for About > Clear Keychain.
void SGKeychainForget(NSString *service);
