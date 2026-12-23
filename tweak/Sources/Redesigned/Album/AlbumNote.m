// Album redesign: what Apple Music's editors wrote about the album, under the header's buttons where a playlist has its
// description: a line or two, and the whole of it in a sheet at a tap. The same answer has the album's genre, for the
// header's line. The search is the one the animated cover makes (Shared/AnimatedArtwork/SGMotionCatalog.m), in the US
// catalog, so the note is in English.
//
// The header draws the note (AlbumHeader.x); here are the asking and the sheet.
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/AnimatedArtwork/SGAlbumAbout.h"
#import "Album.h"

static char kStateKey, kGlassKey;

#pragma mark - the sheet

@interface SGRAlbumNoteSheet : UIViewController
@end

@implementation SGRAlbumNoteSheet {
    NSString *_note;
}

- (instancetype)initWithAlbum:(NSString *)album note:(NSString *)note {
    if (!(self = [super initWithNibName:nil bundle:nil])) return nil;
    self.title = album;
    _note = [note copy];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // From iOS 26 the system draws a sheet's glass itself; below, the sheet gets legacy glass.
    if (SGBelowiOS26()) SGRGlassPaneIn(self.view, &kGlassKey, SGRSheetCornerRadius());
    UITextView *text = [[UITextView alloc] initWithFrame:self.view.bounds];
    text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    text.editable = NO;
    text.backgroundColor = UIColor.clearColor;
    text.alwaysBounceVertical = YES;
    text.textContainerInset = UIEdgeInsetsMake(SGRGrid, SGRSideMargin, 2 * SGRGrid, SGRSideMargin);
    text.adjustsFontForContentSizeCategory = YES;
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineSpacing = 3;
    NSMutableAttributedString *all = [[NSMutableAttributedString alloc] initWithString:_note
        attributes:@{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleBody], NSForegroundColorAttributeName: SGRPrimary(), NSParagraphStyleAttributeName: paragraph}];
    [all appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\nApple Music"
        attributes:@{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote], NSForegroundColorAttributeName: SGRSecondary()}]];
    text.attributedText = all;
    [self.view addSubview:text];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

static void showNote(NSString *album, NSString *note) {
    UIViewController *top = SGTopController();
    if (!top) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[SGRAlbumNoteSheet alloc] initWithAlbum:album note:note]];
    SGPresentDark(nav);
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
    sheet.prefersGrabberVisible = YES;
    if (SGBelowiOS26()) sheet.preferredCornerRadius = SGRSheetCornerRadius();
    [top presentViewController:nav animated:YES completion:nil];
}

#pragma mark - the page

// The album a page asked about, replaced whole when the page shows another.
@interface SGRAlbumAsked : NSObject {
@public
    NSString *artist, *album;
    SGAlbumAbout *about;
}
@end
@implementation SGRAlbumAsked
@end

static SGRAlbumAsked *askedOn(UIView *page) {
    return page ? objc_getAssociatedObject(page, &kStateKey) : nil;
}

NSString *SGRAlbumGenre(UIView *page) {
    SGRAlbumAsked *asked = askedOn(page);
    return asked ? asked->about.genre : nil;
}

SGAlbumAbout *SGRAlbumAboutOf(UIView *page) {
    SGRAlbumAsked *asked = askedOn(page);
    return asked ? asked->about : nil;
}

void SGRAlbumShowNote(UIView *page) {
    SGRAlbumAsked *asked = askedOn(page);
    if (asked && asked->about.note) showNote(asked->album, asked->about.note);
}

void SGRAlbumAskAbout(UIView *page, NSString *artist, NSString *album, void (^arrived)(void)) {
    SGRAlbumAsked *asked = askedOn(page);
    if (asked && [asked->artist isEqualToString:artist] && [asked->album isEqualToString:album]) return;
    if (!artist.length || !album.length || !SGEnabled(SGRKeyAlbumNotes)) return;
    BOOL had = asked && asked->about;
    asked = [SGRAlbumAsked new];
    objc_setAssociatedObject(page, &kStateKey, asked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    asked->artist = [artist copy];
    asked->album = [album copy];
    __weak UIView *weakPage = page;
    __weak SGRAlbumAsked *weakAsked = asked;
    SGMotionAlbumAbout(artist, album, ^(SGAlbumAbout *about) {
        SGRAlbumAsked *now = weakAsked;
        if (!now || askedOn(weakPage) != now) return;
        SGLog(@"redesign album: Apple Music has %@, %@", about.teaser ? @"a note" : @"no note", about.genre ?: @"no genre");
        if (!about && !had) return;   // nothing new, and no other album's to take away
        now->about = about;
        arrived();
    });
}
