#import <CommonCrypto/CommonDigest.h>
#import "Core/SGCore.h"
#import "SGAccount.h"

static NSString *sAccount;

NSNotificationName const SGAccountChanged = @"SGAccountChanged";

NSString *SGAccount(void) { return sAccount; }

static void take(NSString *account) {
    dispatch_async(dispatch_get_main_queue(), ^{
        // The same account keeps its string: AutoMix reads it on another queue.
        if (sAccount == account || [sAccount isEqualToString:account]) return;
        sAccount = account;
        SGLog(account ? @"account: Spotify said which one is signed in" : @"account: signed out");
        [NSNotificationCenter.defaultCenter postNotificationName:SGAccountChanged object:nil];
    });
}

static void signedIn(NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length) return;
    NSData *data = [name dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hash = [NSMutableString string];
    for (int i = 0; i < 8; i++) [hash appendFormat:@"%02x", digest[i]];
    take(hash);
}

%hook SPTAuthSessionImplementation
- (void)setDelegate:(id)delegate on:(id)scheduler {
    %orig;
    signedIn([(id)self valueForKey:@"canonicalUsername"]);
}
- (void)productStateUpdated:(id)state {
    %orig;
    signedIn([(id)self valueForKey:@"canonicalUsername"]);
}
- (void)logoutWithReason:(NSInteger)reason {
    %orig;
    take(nil);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTAuthSessionImplementation"]);
}
