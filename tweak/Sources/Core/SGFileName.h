// A stored file name can come from an imported settings file, so it is checked before it is joined to its folder:
// "../x" would read, write or delete outside it.
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>

// Whether the value is one plain name: no "/", not "." or "..", and no NUL, where the file system would cut it.
static inline BOOL SGIsFileName(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length]) return NO;
    if ([value isEqualToString:@"."] || [value isEqualToString:@".."]) return NO;
    return [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\0"]].location == NSNotFound;
}

// The most bytes the file system takes in one name.
static const NSUInteger SGFileNameBytes = 255;

// A file's name from a song's address and an ending: the two as they are, and a hash in place of the address where they
// come to over `most` bytes. A local file's address holds its artist, album and title, with nine bytes for a Japanese
// character.
static inline NSString *SGFileNameFor(NSString *address, NSString *ending, NSUInteger most) {
    NSString *name = [address stringByAppendingString:ending];
    if ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= most) return name;
    NSData *text = [address dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(text.bytes, (CC_LONG)text.length, digest);
    NSMutableString *hash = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hash appendFormat:@"%02x", digest[i]];
    return [hash stringByAppendingString:ending];
}
