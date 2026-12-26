#import "SGShowCover.h"

// spotify.metadata.Show.cover_image, ImageGroup.image, Image.file_id and .width.
enum { kShowCover = 69, kGroupImage = 1, kImageFile = 1, kImageWidth = 3 };
// spotify.metadata.Track.album and Album.cover_group.
enum { kTrackAlbum = 3, kAlbumCovers = 17 };

static NSString *idOf(NSData *file) {
    if (file.length != 20) return nil;
    NSMutableString *digits = [NSMutableString string];
    const uint8_t *bytes = file.bytes;
    for (NSUInteger i = 0; i < file.length; i++) [digits appendFormat:@"%02x", bytes[i]];
    return digits;
}

NSString *SGShowCoverIn(NSData *reply) {
    __block NSData *file = nil;
    __block uint64_t widest = 0;
    SGMetadataEach(reply, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message) {
        if (kind != SGMetadataShow) return;
        for (SGPBField *image in SGPBParse(SGPBFirst(message, kShowCover).payload)) {
            if (image.number != kGroupImage || image.wire != 2) continue;
            NSArray<SGPBField *> *fields = SGPBParse(image.payload);
            NSData *candidate = SGPBFirst(fields, kImageFile).payload;
            // A sint32, so twice the width: the order is the same.
            uint64_t width = SGPBFirst(fields, kImageWidth).varint;
            if (candidate.length != 20 || (file && width <= widest)) continue;
            file = candidate;
            widest = width;
        }
    });
    return idOf(file);
}

NSString *SGTrackCoverIn(NSArray<SGPBField *> *track) {
    NSArray<SGPBField *> *album = SGPBParse(SGPBFirst(track, kTrackAlbum).payload);
    NSArray<SGPBField *> *covers = SGPBParse(SGPBFirst(album, kAlbumCovers).payload);
    return idOf(SGPBFirst(SGPBParse(SGPBFirst(covers, kGroupImage).payload), kImageFile).payload);
}
