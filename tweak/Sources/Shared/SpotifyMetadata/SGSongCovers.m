#import "SGSongCovers.h"

NSURL *SGSongCoverURL(NSString *picture) {
    return [NSURL URLWithString:[@"https://i.scdn.co/image/" stringByAppendingString:picture]];
}

void SGSongCover(NSURL *url, void (^done)(UIImage *cover)) {
    static NSCache<NSURL *, UIImage *> *kept;
    static NSMutableDictionary<NSURL *, NSMutableArray *> *waiting;
    if (!kept) {
        kept = [NSCache new];
        kept.countLimit = 200;
        waiting = [NSMutableDictionary dictionary];
    }
    UIImage *known = [kept objectForKey:url];
    if (known) { done(known); return; }
    if (waiting[url]) { [waiting[url] addObject:done]; return; }
    waiting[url] = [NSMutableArray arrayWithObject:done];
    CGFloat side = SGSongCoverSide * UITraitCollection.currentTraitCollection.displayScale;
    // A file too: a local song's cover is one.
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *cover = [[UIImage imageWithData:data ?: NSData.data] imageByPreparingThumbnailOfSize:CGSizeMake(side, side)];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray<void (^)(UIImage *)> *all = waiting[url];
            [waiting removeObjectForKey:url];
            if (!cover) return;
            [kept setObject:cover forKey:url];
            for (void (^each)(UIImage *) in all) each(cover);
        });
    }] resume];
}

UIImage *SGNoSongCover(void) {
    static UIImage *image;
    if (image) return image;
    CGFloat side = SGSongCoverSide;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithWhite:1 alpha:0.1] setFill];
        [context fillRect:CGRectMake(0, 0, side, side)];
        UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium];
        UIImage *note = [[UIImage systemImageNamed:@"music.note" withConfiguration:size] imageWithTintColor:[UIColor colorWithWhite:1 alpha:0.45]
                                                                                             renderingMode:UIImageRenderingModeAlwaysOriginal];
        [note drawAtPoint:CGPointMake((side - note.size.width) / 2, (side - note.size.height) / 2)];
    }];
    return image;
}
