#import "SGShowCover.h"

// spotify.metadata.Show.cover_image, ImageGroup.image, Image.file_id and .width.
enum { kShowCover = 69, kGroupImage = 1, kImageFile = 1, kImageWidth = 3 };
// spotify.metadata.Episode.cover_image, an ImageGroup too.
enum { kEpisodeCover = 68, kRowWidth = 144 };
// spotify.metadata.Track.album and Album.cover_group.
enum { kTrackAlbum = 3, kAlbumCovers = 17 };

static NSString *idOf(NSData *file) {
    if (file.length != 20) return nil;
    NSMutableString *digits = [NSMutableString string];
    const uint8_t *bytes = file.bytes;
    for (NSUInteger i = 0; i < file.length; i++) [digits appendFormat:@"%02x", bytes[i]];
    return digits;
}

// Of an ImageGroup, the narrowest picture of `width` pixels or more, else the widest.
static NSString *pictureIn(NSData *group, uint64_t width) {
    NSData *file = nil;
    uint64_t best = 0;
    for (SGPBField *image in SGPBParse(group)) {
        if (image.number != kGroupImage || image.wire != 2) continue;
        NSArray<SGPBField *> *fields = SGPBParse(image.payload);
        NSData *candidate = SGPBFirst(fields, kImageFile).payload;
        uint64_t wide = SGPBFirst(fields, kImageWidth).varint / 2;   // a sint32
        BOOL better = best < width ? wide > best : wide >= width && wide < best;
        if (candidate.length != 20 || (file && !better)) continue;
        file = candidate;
        best = wide;
    }
    return idOf(file);
}

NSString *SGShowCoverIn(NSData *reply) {
    __block NSString *cover = nil;
    SGMetadataEach(reply, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message) {
        if (kind == SGMetadataShow && !cover) cover = pictureIn(SGPBFirst(message, kShowCover).payload, UINT64_MAX);
    });
    return cover;
}

NSString *SGEpisodeCoverIn(NSArray<SGPBField *> *episode) {
    return pictureIn(SGPBFirst(episode, kEpisodeCover).payload, kRowWidth);
}

NSString *SGTrackCoverIn(NSArray<SGPBField *> *track) {
    NSArray<SGPBField *> *album = SGPBParse(SGPBFirst(track, kTrackAlbum).payload);
    NSArray<SGPBField *> *covers = SGPBParse(SGPBFirst(album, kAlbumCovers).payload);
    return idOf(SGPBFirst(SGPBParse(SGPBFirst(covers, kGroupImage).payload), kImageFile).payload);
}
