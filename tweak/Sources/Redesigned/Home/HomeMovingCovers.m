// The album cards of Home, for the covers that move while the page rests (Kit/SGRRestingCovers.h).
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRRestingCovers.h"
#import "Home.h"

@interface SGRHomeCardAlbum : NSObject
+ (NSArray<NSString *> *)albumIn:(UIView *)element;
@end

static char kImageKey;

static UIImageView *pictureOf(UIView *card) {
    UIImageView *large = SGRHomeLargeCardCover(card);
    if (large) return large;
    for (UIView *sub in SGRFindByIdentifier(card, @"Encore.ImageView", &kImageKey).subviews) {
        if ([sub isKindOfClass:UIImageView.class]) return (UIImageView *)sub;
    }
    return nil;
}

// The last line under the cover: the artist alone, or after the kind ("Album • Daft Punk", among Recents; in Jump back in
// the kind stands above the title). The catalog's answer is matched against it, so a line that is no artist finds nothing.
// On an album named after its artist it reads as the title does. A badge no one sees ("Limited ads", SponsoredLabel.label)
// comes after it.
static NSString *artistOf(UIView *card, NSString *title) {
    __block NSString *last = nil;
    __block NSUInteger titles = 0;
    SGForEachView(card, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || ![v.superview.accessibilityIdentifier isEqualToString:@"Encore.Label"]) return;
        NSString *text = ((UILabel *)v).text;
        // The title's own line is passed over once.
        if (text.length && (![text isEqualToString:title] || titles++)) last = text;
    });
    return [last componentsSeparatedByString:@" • "].lastObject;
}

static SGRRestingCover *albumOn(UIView *card) {
    UIView *element = nil;
    BOOL home = NO;
    // The same card stands on other pages too.
    for (UIView *v = card; v && !home; v = v.superview) {
        if (!element && SGClassNamed(v.class, @"SimpleCard")) element = v;
        home = [v.nextResponder isKindOfClass:UIViewController.class] && SGClassNamed(v.nextResponder.class, @"FunkisViewController");
    }
    NSArray<NSString *> *album = home && element ? [SGRHomeCardAlbum albumIn:element] : nil;
    if (!album) return nil;
    SGRRestingCover *cover = [SGRRestingCover new];
    cover.link = album[0];
    cover.title = album[1];
    cover.artist = artistOf(card, album[1]);
    return cover;
}

void SGRHomeNoteMovingCard(UIView *card, BOOL entered) {
    SGRRestingCoverNote(card, entered, ^(UIView *view) { return pictureOf(view); }, ^(UIView *view) { return albumOn(view); });
}
