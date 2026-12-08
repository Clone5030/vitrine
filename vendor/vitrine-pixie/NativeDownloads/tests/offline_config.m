#include "Diagnostics.h"
#import "OfflineBackup.h"
#import <Foundation/Foundation.h>
#import "AccountAttributes.h"
#import "OfflineConfig.h"
#import "WireProto.h"
#include <assert.h>

static BOOL profileAdmitted = YES;
__attribute__((visibility("default"))) bool SAPRuntimeProfileAdmitted(void) { return profileAdmitted; }
NSData *SAPRewriteOfflineAccountAttributes(NSData *data);

@interface TestTask : NSObject
@property(nonatomic, strong) NSURLRequest *currentRequest;
@property(nonatomic, strong) NSURLRequest *originalRequest;
@property(nonatomic, strong) NSURLResponse *response;
@end
@implementation TestTask @end
@interface SPTCoreURLSessionDataDelegate : NSObject
@property(nonatomic, strong) NSMutableData *received;
@property(nonatomic) unsigned completions;
@property(nonatomic, strong) NSError *error;
- (void)URLSession:(id)session dataTask:(id)task didReceiveData:(NSData *)data;
- (void)URLSession:(id)session task:(id)task didCompleteWithError:(NSError *)error;
@end
@implementation SPTCoreURLSessionDataDelegate
- (instancetype)init { if ((self = [super init])) _received = [NSMutableData data]; return self; }
- (void)URLSession:(id)session dataTask:(id)task didReceiveData:(NSData *)data { [self.received appendData:data]; }
- (void)URLSession:(id)session task:(id)task didCompleteWithError:(NSError *)error { self.completions++; self.error = error; }
@end

// Vitrine holds the body, then delivers its full rewritten/cached response by
// calling the delegate selector again during completion or a 304 response.
@interface SPTDataLoaderService : NSObject
@property(nonatomic,strong) NSMutableData *received,*held;
@property(nonatomic,strong) NSData *cached;
@property(nonatomic) BOOL delivering,served;
@property(nonatomic) unsigned completions;
- (void)URLSession:(id)session dataTask:(id)task didReceiveData:(NSData *)data;
- (void)URLSession:(id)session task:(id)task didCompleteWithError:(NSError *)error;
- (void)URLSession:(id)session dataTask:(id)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSInteger))handler;
@end
@implementation SPTDataLoaderService
- (instancetype)init {if((self=[super init])){_received=[NSMutableData data];_held=[NSMutableData data];}return self;}
- (void)URLSession:(id)session dataTask:(id)task didReceiveData:(NSData *)data {
    [(self.delivering?self.received:self.held) appendData:data];
}
- (void)URLSession:(id)session task:(id)task didCompleteWithError:(NSError *)error {
    if(!self.served){self.delivering=YES;[self URLSession:session dataTask:task didReceiveData:[self.held copy]];self.delivering=NO;}
    self.completions++;
}
- (void)URLSession:(id)session dataTask:(id)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSInteger))handler {
    if([(NSHTTPURLResponse *)response statusCode]==304 && self.cached){
        self.served=YES;self.delivering=YES;
        [self URLSession:session dataTask:task didReceiveData:self.cached];self.delivering=NO;
    }
    if(handler)handler(1);
}
@end

static NSData *join(NSData *a, NSData *b) { NSMutableData *d = [a mutableCopy]; [d appendData:b]; return d; }
static NSData *entry(NSString *name, NSData *value) { return SAPProtoBytes(1, join(SAPProtoBytes(1, [name dataUsingEncoding:NSUTF8StringEncoding]), SAPProtoBytes(2, value))); }
static NSData *attributes(NSData *data, BOOL bootstrap) {
    unsigned path[] = {2, 1, 1, 1, 3};
    if (bootstrap) { for (unsigned i = 0; i < 5; i++) data = SAPProtoData(SAPProtoFields(data), path[i]); }
    else { data = SAPProtoData(SAPProtoFields(data), 1); data = SAPProtoData(SAPProtoFields(data), 3); }
    return data;
}
static NSData *attribute(NSData *config, NSString *key, BOOL bootstrap) {
    for (NSDictionary *field in SAPProtoFields(attributes(config, bootstrap))) {
        if ([field[@"number"] intValue] != 1 || [field[@"wire"] intValue] != 2) continue;
        NSArray *mapEntry = SAPProtoFields(field[@"value"]);
        if ([SAPProtoString(mapEntry, 1) isEqual:key]) return SAPProtoData(mapEntry, 2);
    }
    return nil;
}

// Frozen predicate from SAPRewriteOfflineAccountAttributes before extraction.
// The original and extracted parsers both use the same WireProto reader.
static BOOL previouslyRecognizedAccountAttributes(NSData *data) {
    NSArray *fields = SAPProtoFields(data);
    if (!fields.count) return NO;
    BOOL recognized = NO;
    for (NSDictionary *field in fields) {
        if ([field[@"number"] unsignedIntValue] != 1) continue;
        if ([field[@"wire"] unsignedIntValue] != 2) return NO;
        NSArray *entry = SAPProtoFields(field[@"value"]);
        if (!entry) return NO;
        unsigned keys = 0, values = 0;
        for (NSDictionary *part in entry) {
            unsigned number = [part[@"number"] unsignedIntValue];
            if (number != 1 && number != 2) continue;
            if ([part[@"wire"] unsignedIntValue] != 2) return NO;
            if (number == 1) keys++; else values++;
        }
        NSString *key = SAPProtoString(entry, 1);
        NSArray *attribute = SAPProtoFields(SAPProtoData(entry, 2));
        if (keys != 1 || values != 1 || !key.length || !attribute) return NO;
        unsigned typed = 0;
        for (NSDictionary *part in attribute) {
            unsigned number = [part[@"number"] unsignedIntValue], wire = [part[@"wire"] unsignedIntValue];
            if (number < 2 || number > 4) continue;
            if (++typed > 1) return NO;
            if (number == 4) {
                if (wire != 2 || ![[NSString alloc] initWithData:part[@"value"] encoding:NSUTF8StringEncoding]) return NO;
            } else if (wire != 0 || (number == 2 && [part[@"value"] unsignedLongLongValue] > 1)) return NO;
        }
        if (!typed) return NO;
        recognized = YES;
    }
    return recognized;
}

static BOOL compareAccountAttributes(NSData *data) {
    BOOL recognized = previouslyRecognizedAccountAttributes(data);
    assert((SAPDecodeAccountAttributes(data) != nil) == recognized);

    profileAdmitted = YES;
    NSData *result = SAPRewriteOfflineAccountAttributes(data);
    if (recognized) {
        // The pre-extraction standalone path used the same attribute writer as
        // Customize. The latter still accepts the attributes under [1][3].
        NSData *customize = SAPProtoBytes(1, SAPProtoBytes(3, data));
        NSData *expected = attributes(SAPRewriteOfflineConfig(customize, NO), NO);
        assert([result isEqualToData:expected]);
    } else {
        assert(result == data);
    }

    profileAdmitted = NO;
    assert(SAPRewriteOfflineAccountAttributes(data) == data);
    profileAdmitted = YES;
    return recognized;
}

static NSData *textField(unsigned number, NSString *value) {
    return SAPProtoBytes(number, [value dataUsingEncoding:NSUTF8StringEncoding]);
}

static NSData *fixedField(unsigned number, unsigned wire) {
    // The fixture only generates one-byte tags for these fixed-width fields.
    assert(number < 16 && (wire == 1 || wire == 5));
    uint8_t bytes[9] = {(number << 3) | wire};
    return [NSData dataWithBytes:bytes length:wire == 1 ? 9 : 5];
}

static void testAccountAttributes(void) {
    NSData *empty = NSData.data;
    NSData *invalidUTF8 = [NSData dataWithBytes:(uint8_t[]){0xC0, 0xAF} length:2];
    NSData *truncated = [NSData dataWithBytes:(uint8_t[]){0x0A, 0x02, 0x01} length:3];
    NSData *unterminated = [NSData dataWithBytes:(uint8_t[]){0x18, 0x80} length:2];
    NSData *overflow = [NSData dataWithBytes:(uint8_t[]){
        0x18, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x02} length:11];
    NSData *group = [NSData dataWithBytes:(uint8_t[]){0x3B, 0x3C} length:2];
    NSData *zeroTag = [NSData dataWithBytes:(uint8_t[]){0x00} length:1];
    NSArray *malformed = @[truncated, unterminated, overflow, group, zeroTag];

    NSData *key = textField(1, @"offline");
    NSData *unrelatedKey = textField(1, @"猫");
    NSData *boolField = SAPProtoInteger(2, 0);
    NSData *intField = SAPProtoInteger(3, UINT64_MAX);
    NSData *stringField = textField(4, @"値");
    NSData *valid = entry(@"offline", boolField);
    NSData *unknownTop = fixedField(7, 1);
    NSData *unknownEntry = SAPProtoBytes(6, invalidUTF8);
    NSData *unknownValue = fixedField(5, 5);
    NSArray *keys = @[empty, key, unrelatedKey, textField(1, @""), SAPProtoBytes(1, invalidUTF8),
        SAPProtoInteger(1, 1), fixedField(1, 1), fixedField(1, 5), join(key, key), join(key, unrelatedKey)];
    NSMutableArray *values = [@[empty, boolField, SAPProtoInteger(2, 1), SAPProtoInteger(2, 2),
        SAPProtoInteger(2, UINT64_MAX), intField, stringField, textField(4, @""),
        SAPProtoBytes(4, invalidUTF8), SAPProtoInteger(4, 0), unknownValue,
        join(boolField, boolField), join(boolField, intField), join(intField, stringField),
        join(stringField, stringField), join(unknownValue, stringField)] mutableCopy];
    for (unsigned number = 2; number <= 4; number++) {
        [values addObject:fixedField(number, 1)];
        [values addObject:fixedField(number, 5)];
    }
    [values addObjectsFromArray:@[SAPProtoBytes(2, empty), SAPProtoBytes(3, empty)]];
    [values addObjectsFromArray:malformed];

    NSUInteger cases = 0, recognized = 0;
    for (NSData *keyFields in keys) {
        for (NSData *valueFields in values) {
            @autoreleasepool {
                NSData *wrappedValue = SAPProtoBytes(2, valueFields);
                NSArray *entries = @[
                    join(keyFields, wrappedValue),
                    join(wrappedValue, join(unknownEntry, keyFields)),
                    join(wrappedValue, join(keyFields, wrappedValue))
                ];
                for (NSData *fields in entries) {
                    NSData *candidate = SAPProtoBytes(1, fields);
                    for (NSData *body in @[candidate, join(valid, candidate), join(candidate, valid),
                                           join(unknownTop, candidate)]) {
                        recognized += compareAccountAttributes(body);
                        cases++;
                    }
                }
            }
        }
    }

    NSArray *badShapes = @[empty, unknownTop, SAPProtoInteger(1, 0), fixedField(1, 1), fixedField(1, 5),
        SAPProtoBytes(1, empty), SAPProtoBytes(1, key), SAPProtoBytes(1, SAPProtoBytes(2, boolField)),
        SAPProtoBytes(1, join(key, SAPProtoInteger(2, 0))),
        SAPProtoBytes(1, join(key, fixedField(2, 1))),
        SAPProtoBytes(1, join(key, fixedField(2, 5)))];
    for (NSData *body in badShapes) assert(!compareAccountAttributes(body));
    for (NSData *bad in malformed) {
        assert(!compareAccountAttributes(bad));
        assert(!compareAccountAttributes(join(valid, bad)));
        assert(!compareAccountAttributes(join(valid, SAPProtoBytes(1, bad))));
    }
    assert(!compareAccountAttributes(nil));
    assert(!compareAccountAttributes((NSData *)(id)@"not bytes"));

    // A golden result also checks bytes independently of Customize's writer.
    // Duplicate map keys stay in order, with their individual value types.
    NSData *first = SAPProtoBytes(1, join(key, join(unknownEntry, SAPProtoBytes(2, join(boolField, unknownValue)))));
    NSData *second = entry(@"offline", textField(4, @"0"));
    NSData *body = join(join(first, unknownTop), second);
    NSData *firstExpected = SAPProtoBytes(1, join(key, join(unknownEntry, SAPProtoBytes(2, join(unknownValue, SAPProtoInteger(2, 1))))));
    NSData *expected = join(join(firstExpected, unknownTop), entry(@"offline", textField(4, @"1")));
    NSData *missingFlags = entry(@"can-use-offline", SAPProtoInteger(2, 1));
    missingFlags = join(missingFlags, entry(@"max-offline-downloads-per-device", SAPProtoInteger(3, 10000)));
    missingFlags = join(missingFlags, entry(@"max-offline-tracks", SAPProtoInteger(3, 10000)));
    assert(compareAccountAttributes(body));
#if SAP_OFFLINE_BACKUP_PATCHED
    // Offline Backup: a string attribute, added when missing and replacing the server's DISABLED.
    missingFlags = join(missingFlags, entry(@"offline-backup", textField(4, @"ENABLED")));
    NSData *disabled = entry(@"offline-backup", textField(4, @"DISABLED"));
    NSData *backupExpected = join(entry(@"offline-backup", textField(4, @"ENABLED")),
        join(entry(@"can-use-offline", SAPProtoInteger(2, 1)), join(entry(@"max-offline-downloads-per-device", SAPProtoInteger(3, 10000)),
        join(entry(@"max-offline-tracks", SAPProtoInteger(3, 10000)), entry(@"offline", SAPProtoInteger(2, 1))))));
    assert([SAPRewriteOfflineAccountAttributes(disabled) isEqualToData:backupExpected]);
    assert(SAPOfflineBackupPatched());
    assert([SAPOfflineBackupValueForVersion(@"9.2.4") isEqualToString:@"ENABLED"]);
    assert([SAPOfflineBackupValueForVersion(@"9.2.6") isEqualToString:@"UNRESTRICTED"]);
    assert([SAPOfflineBackupValueForVersion(@"9.2.10") isEqualToString:@"UNRESTRICTED"]);
    assert([SAPOfflineBackupValueForVersion(@"9.3") isEqualToString:@"UNRESTRICTED"]);
#else
    assert(!SAPOfflineBackupValueForVersion(@"9.2.6"));
    assert(!SAPOfflineBackupPatched());
#endif
    assert([SAPRewriteOfflineAccountAttributes(body) isEqualToData:join(expected, missingFlags)]);

    // A one-byte tag and four-byte length encode this unknown field. Use
    // golden bytes here, since adding a Customize envelope exceeds the cap.
    NSUInteger limit = 4 * 1024 * 1024;
    NSUInteger payloadSize = limit - valid.length - 5;
    NSData *padding = SAPProtoBytes(7, [NSMutableData dataWithLength:payloadSize]);
    NSData *atLimit = join(valid, padding);
    NSData *overLimit = join(valid, SAPProtoBytes(7, [NSMutableData dataWithLength:payloadSize + 1]));
    assert(atLimit.length == limit);
    assert(previouslyRecognizedAccountAttributes(atLimit) && SAPDecodeAccountAttributes(atLimit));
    NSData *atLimitExpected = join(join(entry(@"offline", SAPProtoInteger(2, 1)), padding), missingFlags);
    assert([SAPRewriteOfflineAccountAttributes(atLimit) isEqualToData:atLimitExpected]);
    profileAdmitted = NO;
    assert(SAPRewriteOfflineAccountAttributes(atLimit) == atLimit);
    profileAdmitted = YES;
    assert(overLimit.length == limit + 1 && !compareAccountAttributes(overLimit));
    assert(recognized > 0 && recognized < cases);
    printf("PASS: account-attributes differential matrix (%lu cases, %lu recognized), malformed wire data, admission, golden bytes and body-size bounds\n",
           (unsigned long)cases, (unsigned long)recognized);
}

static TestTask *task(NSString *path, NSInteger status) {
    TestTask *task = [TestTask new]; NSURL *url = [NSURL URLWithString:path];
    task.currentRequest = [NSURLRequest requestWithURL:url]; task.originalRequest = task.currentRequest;
    task.response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/2" headerFields:@{}]; return task;
}
int main(void) { @autoreleasepool {
    testAccountAttributes();
    SAPDiagnosticsSetEnabled(true);

    NSData *unknown = SAPProtoInteger(98, 123456);
    NSData *attrs = join(entry(@"type", SAPProtoBytes(4, [@"free" dataUsingEncoding:NSUTF8StringEncoding])), unknown);
    attrs = join(attrs, entry(@"offline", join(SAPProtoInteger(2, 0), unknown)));
    attrs = join(attrs, entry(@"can-use-offline", SAPProtoBytes(4, [@"0" dataUsingEncoding:NSUTF8StringEncoding])));
    attrs = join(attrs, entry(@"max-offline-tracks", SAPProtoInteger(3, 10)));
    NSData *account = SAPRewriteOfflineAccountAttributes(attrs);
    assert(![account isEqual:attrs]);
    profileAdmitted = NO;
    assert([SAPRewriteOfflineAccountAttributes(attrs) isEqual:attrs]);
    profileAdmitted = YES;
    NSData *ambiguous = entry(@"offline", join(SAPProtoInteger(2, 0), SAPProtoInteger(3, 1)));
    assert([SAPRewriteOfflineAccountAttributes(ambiguous) isEqual:ambiguous]);
    NSData *customize = SAPProtoBytes(1, join(SAPProtoBytes(3, attrs), unknown));
    NSData *bootstrap = SAPProtoBytes(2, SAPProtoBytes(1, SAPProtoBytes(1, customize)));
    NSString *suite = [@"SpotifyAudioProbe.ConfigTest." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults setObject:customize forKey:@"eeveeCachedCustomizeData"];
    [defaults setObject:@"keep" forKey:@"unrelated"];
    assert(SAPPrepareCachedOfflineConfig(defaults));
    assert([[defaults dataForKey:@"eeveeCachedCustomizeData"] isEqual:SAPRewriteOfflineConfig(customize, NO)]);
    assert([[defaults dataForKey:@"SAPOriginalCustomizeBeforeOfflineFlags"] isEqual:customize]);
    assert(!SAPPrepareCachedOfflineConfig(defaults) && [[defaults stringForKey:@"unrelated"] isEqual:@"keep"]);
    [defaults removePersistentDomainForName:suite];
    for (unsigned boot = 0; boot < 2; boot++) {
        NSData *original = boot ? bootstrap : customize;
        NSData *result = SAPRewriteOfflineConfig(original, boot);
        assert(![result isEqual:original]);
        assert(SAPProtoNumber(SAPProtoFields(attribute(result, @"offline", boot)), 2, 0) == 1);
        assert([SAPProtoString(SAPProtoFields(attribute(result, @"can-use-offline", boot)), 4) isEqual:@"1"]);
        assert(SAPProtoNumber(SAPProtoFields(attribute(result, @"max-offline-tracks", boot)), 3, 0) == 10000);
        assert(SAPProtoNumber(SAPProtoFields(attribute(result, @"max-offline-downloads-per-device", boot)), 3, 0) == 10000);
        assert([attribute(result, @"type", boot) isEqual:attribute(original, @"type", boot)]);
        assert(SAPProtoNumber(SAPProtoFields(attribute(result, @"offline", boot)), 98, 0) == 123456);
        assert([SAPRewriteOfflineConfig(result, boot) isEqual:result]);
    }
    // Corrupt lengths, overflowed varints, illegal tags/groups and other schemas
    // must be passed back byte-for-byte, not partially decoded and rewritten.
    for (NSData *bad in @[[NSData dataWithBytes:(uint8_t[]){0x0a,0x7f,1} length:3],
        [NSData dataWithBytes:(uint8_t[]){0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,2} length:10],
        [NSData dataWithBytes:(uint8_t[]){0} length:1], SAPProtoInteger(1, 10), NSData.data])
        assert([SAPRewriteOfflineConfig(bad, NO) isEqual:bad]);
    SAPInstallOfflineConfig(); SAPInstallOfflineConfig();
    assert([SAPOfflineConfigReport()[@"delegates"] count] == 2);
    SPTCoreURLSessionDataDelegate *delegate = [SPTCoreURLSessionDataDelegate new];
    TestTask *t = task(@"https://spclient.wg.spotify.com/bootstrap/v1/bootstrap", 200);
    [delegate URLSession:nil dataTask:t didReceiveData:[bootstrap subdataWithRange:NSMakeRange(0, 7)]];
    [delegate URLSession:nil dataTask:t didReceiveData:[bootstrap subdataWithRange:NSMakeRange(7, bootstrap.length - 7)]];
    assert(delegate.received.length == 0);
    [delegate URLSession:nil task:t didCompleteWithError:nil];
    assert(delegate.completions == 1 && [delegate.received isEqual:SAPRewriteOfflineConfig(bootstrap, YES)]);
    [delegate.received setLength:0];
    t = task(@"https://example.com/v1/customize", 200);
    [delegate URLSession:nil dataTask:t didReceiveData:customize]; assert([delegate.received isEqual:customize]);
    [delegate URLSession:nil task:t didCompleteWithError:nil];
    [delegate.received setLength:0];
    t = task(@"https://spclient.wg.spotify.com/ucs/v1/customize", 200);
    NSError *error = [NSError errorWithDomain:NSURLErrorDomain code:-999 userInfo:nil];
    [delegate URLSession:nil dataTask:t didReceiveData:customize];
    [delegate URLSession:nil task:t didCompleteWithError:error];
    assert([delegate.received isEqual:customize] && delegate.error == error);
    [delegate.received setLength:0];
    t = task(@"https://spclient.wg.spotify.com/ucs/v1/customize", 200);
    NSData *large = [NSMutableData dataWithLength:3 * 1024 * 1024];
    [delegate URLSession:nil dataTask:t didReceiveData:large];
    [delegate URLSession:nil dataTask:t didReceiveData:large];
    assert(delegate.received.length == 6 * 1024 * 1024);
    [delegate URLSession:nil task:t didCompleteWithError:nil];
    assert([SAPOfflineConfigReport()[@"oversized_passthrough"] unsignedIntValue] == 1);
    [delegate.received setLength:0];
    t = task(@"https://spclient.wg.spotify.com/ucs/v1/customize", 304);
    [delegate URLSession:nil task:t didCompleteWithError:nil];
    assert(delegate.received.length == 0 && [SAPOfflineConfigReport()[@"no_body"] unsignedIntValue] == 1);
    assert(delegate.completions == 5);
    // A cached negative classification must be invalidated by a redirect.
    [delegate.received setLength:0];t=task(@"https://example.com/ignored",200);
    [delegate URLSession:nil dataTask:t didReceiveData:NSData.data];
    NSURL *redirect=[NSURL URLWithString:@"https://spclient.wg.spotify.com/ucs/v1/customize"];
    t.currentRequest=[NSURLRequest requestWithURL:redirect];
    t.response=[[NSHTTPURLResponse alloc]initWithURL:redirect statusCode:200 HTTPVersion:@"HTTP/2" headerFields:nil];
    [delegate URLSession:nil dataTask:t didReceiveData:customize];
    [delegate URLSession:nil task:t didCompleteWithError:nil];
    assert([delegate.received isEqual:SAPRewriteOfflineConfig(customize,NO)]);
    // A cached positive classification must also follow a new URL.
    [delegate.received setLength:0];t=task(@"https://spclient.wg.spotify.com/ucs/v1/customize",200);
    [delegate URLSession:nil dataTask:t didReceiveData:NSData.data];
    t.currentRequest=[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://example.com/unrelated"]];
    [delegate URLSession:nil dataTask:t didReceiveData:customize];
    [delegate URLSession:nil task:t didCompleteWithError:nil];assert([delegate.received isEqual:customize]);
    puts("PASS: cached positive/negative HTTP classifications follow redirects");
    SPTDataLoaderService *vitrine=[SPTDataLoaderService new];
    t=task(@"https://spclient.wg.spotify.com/ucs/v1/customize",200);
    [vitrine URLSession:nil dataTask:t didReceiveData:customize];
    [vitrine URLSession:nil task:t didCompleteWithError:nil];
    assert(vitrine.completions==1 && [vitrine.received isEqual:SAPRewriteOfflineConfig(customize,NO)]);
    vitrine=[SPTDataLoaderService new];vitrine.cached=customize;
    t=task(@"https://spclient.wg.spotify.com/ucs/v1/customize",304);
    [vitrine URLSession:nil dataTask:t didReceiveResponse:t.response completionHandler:nil];
    [vitrine URLSession:nil task:t didCompleteWithError:nil];
    assert(vitrine.completions==1 && [vitrine.received isEqual:SAPRewriteOfflineConfig(customize,NO)]);
    puts("PASS: Vitrine's full-body and cached-304 reentrant deliveries reach Spotify once with offline attributes");
    puts("PASS: exact bootstrap/customize wire paths; original value types and unknown/unrelated fields; malformed/overflow passthrough; chunk reassembly; errors/304; 4 MiB cap; no network calls/timers");
} }
