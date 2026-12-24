// Album redesign: what Apple Music's editors wrote about the album, under the header's buttons where a playlist has its
// description: a line or two, and the whole of it in a sheet at a tap. The same answer has the album's genre, for the
// header's line. The search is the one the animated cover makes (Shared/AnimatedArtwork/SGMotionCatalog.m), in the US
// catalog, so the note is in English.
//
// The header draws the note (AlbumHeader.x); here are the asking and the sheet.
#import "Core/SGAsked.h"
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/AnimatedArtwork/SGAlbumAbout.h"
#import "Album.h"

static char kAboutKey, kGlassKey;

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
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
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

SGAlbumAbout *SGRAlbumAboutOf(UIView *page) {
    return SGAskedOn(page, &kAboutKey).value;
}

NSString *SGRAlbumGenre(UIView *page) {
    return SGRAlbumAboutOf(page).genre;
}

void SGRAlbumShowNote(UIView *page) {
    NSString *note = SGRAlbumAboutOf(page).note;
    if (note) showNote([SGAskedOn(page, &kAboutKey).question lastObject], note);
}

void SGRAlbumAskAbout(UIView *page, NSString *artist, NSString *album, void (^arrived)(void)) {
    if (!artist.length || !album.length || !SGEnabled(SGRKeyAlbumNotes)) return;
    BOOL had = SGRAlbumAboutOf(page) != nil;
    SGAsk(page, &kAboutKey, @[artist, album], ^(void (^answer)(id, BOOL)) {
        SGMotionAlbumAbout(artist, album, answer);
    }, ^(SGAsked<SGAlbumAbout *> *asked) {
        SGAlbumAbout *about = asked.value;
        if (asked.state == SGAskedFailed) SGLog(@"redesign album: Apple Music could not be asked about the album");
        else SGLog(@"redesign album: Apple Music has %@, %@", about.teaser ? @"a note" : @"no note", about.genre ?: @"no genre");
        if (about || had) arrived();   // else nothing new, and no other album's to take away
    });
}
