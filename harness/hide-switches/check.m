// The native look's hide switches on Spotify's list cells (Native/Home, Player, Album, Artist): each file keeps one answer
// to "is any of mine on" (SGPrefsAnswered), and a switch turned while the app runs still takes effect at the next sizing.
// Exits non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Native/Home/Home.h"
#import "Native/Player/NowPlaying.h"
#import "Native/Album/Album.h"
#import "Native/Artist/Artist.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

void SGLogRemember(NSString *line) {}
void SGRequireClasses(NSArray<NSString *> *names) {}
void SGArtistUpdateDownloads(UIView *header) {}
BOOL SGNativeUI(void) { return YES; }

@interface _TtC12Element_List18CollectionViewCell : UICollectionViewCell
@end
@implementation _TtC12Element_List18CollectionViewCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes { return attributes; }
@end

static UIView *named(NSString *name) {
    Class made = NSClassFromString(name);
    if (!made) {
        made = objc_allocateClassPair(UIView.class, name.UTF8String, 0);
        objc_registerClassPair(made);
    }
    return [made new];
}

// A cell whose content view names the page and holds a view that names the section, alone or in a page's list.
static UICollectionViewCell *cellOf(NSString *page, NSString *section) {
    UICollectionViewCell *cell = [[_TtC12Element_List18CollectionViewCell alloc] initWithFrame:CGRectMake(0, 0, 300, 80)];
    UIView *holder = named(page);
    [cell.contentView addSubview:holder];
    [holder addSubview:named(section)];
    return cell;
}

static UICollectionViewCell *rowOf(NSString *pageIdentifier, NSString *heading) {
    UIView *page = [UIView new];
    page.accessibilityIdentifier = pageIdentifier;
    UICollectionView *list = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, 300, 600) collectionViewLayout:[UICollectionViewFlowLayout new]];
    [page addSubview:list];
    UICollectionViewCell *cell = cellOf(@"HarnessRow", @"HarnessSectionHeadingHome");
    cell.contentView.subviews.firstObject.subviews.firstObject.accessibilityLabel = heading;
    [list addSubview:cell];
    static char kPage;   // a superview is not held by its views
    objc_setAssociatedObject(cell, &kPage, page, OBJC_ASSOCIATION_RETAIN);
    return cell;
}

static CGFloat height(UICollectionViewCell *cell) {
    UICollectionViewLayoutAttributes *attributes = [UICollectionViewLayoutAttributes layoutAttributesForCellWithIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]];
    attributes.size = CGSizeMake(300, 80);
    return [cell preferredLayoutAttributesFittingAttributes:attributes].size.height;
}

static void turns(UICollectionViewCell *cell, NSString *key, NSString *another) {
    CHECK(height(cell) == 80 && height(cell) == 80);
    SGSetEnabled(key, YES);
    CHECK(height(cell) == 0 && height(cell) == 0);
    SGSetEnabled(key, NO);
    CHECK(height(cell) == 80);
    // Straight to the store, as a settings import writes, and from another thread.
    dispatch_semaphore_t written = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
        dispatch_semaphore_signal(written);
    });
    dispatch_semaphore_wait(written, DISPATCH_TIME_FOREVER);
    CHECK(height(cell) == 0);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    // Another of the file's switches hides something else.
    SGSetEnabled(another, YES);
    CHECK(height(cell) == 80);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:another];
}

int main(void) {
    @autoreleasepool {
        turns(cellOf(@"Home_EvoPageImplHarness", @"Discovery_PromoElementHarness"), SGHideHomePromo, SGHideHomeDJ);
        turns(cellOf(@"NowPlaying_ScrollAPIHarness", @"CreatorBiographyHarness"), SGHideAboutArtist, SGHideMerch);
        turns(rowOf(@"CreativeWorkPlatform.CreativeWorkTemplateView", @"Merch"), SGHideAlbumMerch, SGHideAlbumConcerts);
        turns(rowOf(@"creator-page", @"Popular"), SGHideArtistPopular, SGHideArtistLikedSongs);

        // The album header's buttons, whose rows are any stack view of the app.
        UIView *page = [UIView new], *action = [UIView new], *button = [UIView new];
        page.accessibilityIdentifier = @"CreativeWorkPlatform.CreativeWorkTemplateView";
        button.accessibilityIdentifier = @"DownloadButton.Granular";
        [action addSubview:button];
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[action]];
        [page addSubview:row];
        // CFPreferences keeps this program's settings from run to run, a run that failed half way included.
        [NSUserDefaults.standardUserDefaults removeObjectForKey:SGHideAlbumDownload];
        [row layoutIfNeeded];
        CHECK(!action.hidden);
        SGSetEnabled(SGHideAlbumDownload, YES);
        [row setNeedsLayout];
        [row layoutIfNeeded];
        CHECK(action.hidden);
        [NSUserDefaults.standardUserDefaults removeObjectForKey:SGHideAlbumDownload];
        printf("hide switches: all checks passed\n");
    }
    return 0;
}
