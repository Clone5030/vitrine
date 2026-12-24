// A stored file name can come from an imported settings file, so it is checked before it is joined to its folder:
// "../x" would read, write or delete outside it.
#import <Foundation/Foundation.h>

// Whether the value is one plain name: no "/", not "." or "..", and no NUL, where the file system would cut it.
static inline BOOL SGIsFileName(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length]) return NO;
    if ([value isEqualToString:@"."] || [value isEqualToString:@".."]) return NO;
    return [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\0"]].location == NSNotFound;
}
