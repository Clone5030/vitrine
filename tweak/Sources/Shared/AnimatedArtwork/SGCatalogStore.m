#import <CommonCrypto/CommonDigest.h>
#import "Core/SGFolderLimit.h"
#import "SGCatalogStore.h"

static const unsigned long long kBytes = 20 * 1000 * 1000;
static const NSTimeInterval kNoneLife = 7 * 24 * 3600;

static NSURL *folder(void) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [caches URLByAppendingPathComponent:@"Vitrine/Catalog" isDirectory:YES];
}

static NSURL *fileFor(NSString *key) {
    NSData *text = [key dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(text.bytes, (CC_LONG)text.length, digest);
    NSMutableString *name = [NSMutableString string];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [name appendFormat:@"%02x", digest[i]];
    return [folder() URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"plist"]];
}

// One at a time, in the order asked, so a read finds what was saved before it.
static dispatch_queue_t queue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("spotifyglass.motion.catalog", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

void SGCatalogSave(NSString *key, id value) {
    NSMutableDictionary *answer = [NSMutableDictionary dictionaryWithObject:key forKey:@"key"];
    answer[@"value"] = value;
    dispatch_async(queue(), dispatch_block_create_with_qos_class(0, QOS_CLASS_UTILITY, 0, ^{
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:answer format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        [NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:nil];
        [data writeToURL:fileFor(key) atomically:YES];
        SGFolderTrim(folder(), kBytes, nil);
    }));
}

void SGCatalogRead(NSString *key, NSTimeInterval life, id (^parse)(id value), void (^done)(id value, BOOL found)) {
    dispatch_async(queue(), ^{
        NSURL *file = fileFor(key);
        NSData *data = [NSData dataWithContentsOfURL:file];
        NSDictionary *answer = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        BOOL whole = [answer isKindOfClass:NSDictionary.class] && [key isEqual:answer[@"key"]];
        id saved = whole ? answer[@"value"] : nil, value = saved ? parse(saved) : nil;
        NSDate *written = nil;
        [file getResourceValue:&written forKey:NSURLContentModificationDateKey error:nil];
        BOOL found = whole && (value || !saved) && written && fabs(written.timeIntervalSinceNow) <= (saved ? life : kNoneLife);
        if (found) SGFileUsed(file);
        else if (data) [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ done(found ? value : nil, found); });
    });
}
