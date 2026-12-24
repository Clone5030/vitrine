#import "SGAlbumAbout.h"
#import "Core/SGEntities.h"

// A teaser cut from a note that has no short form: about three lines on a phone.
static const NSUInteger kTeaserLength = 120;

@implementation SGAlbumAbout

// The catalog marks titles with <i> and <b> and escapes what XML does.
static NSString *textIn(id value) {
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *text = value;
    text = [text stringByReplacingOccurrencesOfString:@"<br\\s*/?>" withString:@"\n" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"</?[A-Za-z][^<>]*>" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    text = [SGDecodedEntities(text) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return text.length ? text : nil;
}

static NSString *cut(NSString *note) {
    NSString *line = [note componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet].firstObject;
    if (line.length <= kTeaserLength) return line;
    // At a word where the text has spaces, and never inside a character.
    NSUInteger end = [line rangeOfComposedCharacterSequenceAtIndex:kTeaserLength].location;
    NSRange space = [line rangeOfString:@" " options:NSBackwardsSearch range:NSMakeRange(0, end)];
    if (space.location != NSNotFound && space.location > kTeaserLength / 2) end = space.location;
    return [[line substringToIndex:end] stringByAppendingString:@"…"];
}

+ (instancetype)aboutIn:(id)attributes {
    if (![attributes isKindOfClass:NSDictionary.class]) return nil;
    id notes = attributes[@"editorialNotes"], genres = attributes[@"genreNames"];
    if (![notes isKindOfClass:NSDictionary.class]) notes = nil;
    NSString *brief = textIn(notes[@"short"]), *whole = textIn(notes[@"standard"]);
    SGAlbumAbout *about = [SGAlbumAbout new];
    about->_teaser = [brief ?: (whole ? cut(whole) : nil) copy];
    about->_note = whole && ![whole isEqualToString:about->_teaser] ? [whole copy] : nil;
    // Every album also has the genre "Music", last.
    NSString *genre = [genres isKindOfClass:NSArray.class] ? textIn([genres firstObject]) : nil;
    about->_genre = [genre isEqualToString:@"Music"] ? nil : [genre copy];
    return about->_teaser || about->_genre ? about : nil;
}

- (instancetype)genreAlone {
    if (!_genre) return nil;
    SGAlbumAbout *about = [SGAlbumAbout new];
    about->_genre = _genre;
    return about;
}

- (NSDictionary<NSString *, NSString *> *)plist {
    NSMutableDictionary *plist = [NSMutableDictionary dictionary];
    plist[@"genre"] = _genre;
    plist[@"teaser"] = _teaser;
    plist[@"note"] = _note;
    return plist;
}

+ (instancetype)aboutInPlist:(id)plist {
    if (![plist isKindOfClass:NSDictionary.class]) return nil;
    for (id text in [plist allValues]) if (![text isKindOfClass:NSString.class]) return nil;
    SGAlbumAbout *about = [SGAlbumAbout new];
    about->_genre = [plist[@"genre"] copy];
    about->_teaser = [plist[@"teaser"] copy];
    about->_note = [plist[@"note"] copy];
    return about->_teaser || about->_genre ? about : nil;
}

@end
