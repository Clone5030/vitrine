// What Feeds.m and HomePreviews.m take from the tweak's core.
#import <Foundation/Foundation.h>
#define SGLog(...) NSLog(__VA_ARGS__)
BOOL SGHidden(NSString *key);
void SGSetEnabled(NSString *key, BOOL on);
void SGMigrateKey(NSString *from, NSString *to);
