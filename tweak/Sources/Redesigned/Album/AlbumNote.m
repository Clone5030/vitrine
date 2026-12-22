// Album redesign: what Apple Music's editors wrote about the album, where the Music app has it, between the count of its
// songs and the copyright: a line or two, and the whole of it in a sheet at a tap. The same answer has the album's genre,
// for the header's line. The search is the one the animated cover makes (Shared/AnimatedArtwork/SGMotionCatalog.m), in the
// US catalog, so the note is in English.
//
// The note is a view in the cell of Spotify's count (AlbumSections.x keeps that cell), which is measured taller for it.
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Core/SGLanguage.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/AnimatedArtwork/SGAlbumAbout.h"
#import "Album.h"

static const CGFloat kNoteGap = 12;   // over the note, under Spotify's count

static char kStateKey, kNoteKey, kGlassKey;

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

#pragma mark - the note

@interface SGRAlbumNoteView : UIControl
@property (nonatomic, strong) SGAlbumAbout *about;
@property (nonatomic, copy) NSString *album;
@end

@implementation SGRAlbumNoteView {
    UILabel *_label;
    CGFloat _width, _height;   // the last height measured, and its width
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _label = [UILabel new];
    _label.numberOfLines = 0;
    [self addSubview:_label];
    self.isAccessibilityElement = YES;
    return self;
}

- (void)setAbout:(SGAlbumAbout *)about {
    UIFont *font = SGRFont(UIFontTextStyleSubheadline, UIFontWeightRegular, UIContentSizeCategoryAccessibilityLarge);
    if (about == _about && [_label.font isEqual:font]) return;
    _about = about;
    _width = 0;
    _label.font = font;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:about.teaser
        attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: SGRSecondary()}];
    if (about.note) {
        // The space before it does not break, so the word is never alone in a line of its own.
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\u00a0" stringByAppendingString:SGL(@"More")]
            attributes:@{NSFontAttributeName: SGRFont(UIFontTextStyleSubheadline, UIFontWeightSemibold, UIContentSizeCategoryAccessibilityLarge), NSForegroundColorAttributeName: SGRPrimary()}]];
    }
    _label.attributedText = text;
    self.accessibilityLabel = about.teaser;
    self.accessibilityHint = about.note ? SGL(@"More") : nil;
    self.accessibilityTraits = about.note ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
    self.enabled = about.note != nil;
}

- (CGFloat)heightForWidth:(CGFloat)width {
    if (_width != width) {
        _width = width;
        _height = ceil([_label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    }
    return _height;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = self.bounds;
}

- (void)opened {
    showNote(_album, _about.note);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    _label.alpha = highlighted ? 0.5 : 1;
}

@end

#pragma mark - the page

// The album a page asked about, replaced whole when the page shows another. A cell may be measured before the header
// has asked, so the page's first has no album yet.
@interface SGRAlbumAsked : NSObject {
@public
    NSString *artist, *album;
    SGAlbumAbout *about;
    NSHashTable<UICollectionViewCell *> *cells;   // those holding the count of its songs, measured again when the note comes
}
@end
@implementation SGRAlbumAsked
@end

static SGRAlbumAsked *askedOn(UIView *page) {
    return page ? objc_getAssociatedObject(page, &kStateKey) : nil;
}

static SGRAlbumAsked *newAskedOn(UIView *page) {
    SGRAlbumAsked *asked = [SGRAlbumAsked new], *last = askedOn(page);
    asked->cells = last ? last->cells : [NSHashTable weakObjectsHashTable];
    objc_setAssociatedObject(page, &kStateKey, asked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return asked;
}

NSString *SGRAlbumGenre(UIView *page) {
    SGRAlbumAsked *asked = askedOn(page);
    return asked ? asked->about.genre : nil;
}

void SGRAlbumAskAbout(UIView *page, NSString *artist, NSString *album, void (^arrived)(void)) {
    SGRAlbumAsked *asked = askedOn(page);
    if (asked && [asked->artist isEqualToString:artist] && [asked->album isEqualToString:album]) return;
    if (!artist.length || !album.length || !SGEnabled(SGRKeyAlbumNotes)) return;
    asked = newAskedOn(page);
    asked->artist = [artist copy];
    asked->album = [album copy];
    __weak UIView *weakPage = page;
    __weak SGRAlbumAsked *weakAsked = asked;
    SGMotionAlbumAbout(artist, album, ^(SGAlbumAbout *about) {
        SGRAlbumAsked *now = weakAsked;
        if (!now || askedOn(weakPage) != now) return;
        SGLog(@"redesign album: Apple Music has %@, %@", about.teaser ? @"a note" : @"no note", about.genre ?: @"no genre");
        if (!about) return;
        now->about = about;
        if (about.teaser) for (UICollectionViewCell *cell in now->cells.allObjects) [cell invalidateIntrinsicContentSize];
        arrived();
    });
}

CGFloat SGRAlbumNoteRoom(UICollectionViewCell *cell, CGFloat width) {
    UIView *page = SGRAlbumPageOf(cell);
    if (!page || !SGEnabled(SGRKeyAlbumNotes)) return 0;
    SGRAlbumAsked *asked = askedOn(page) ?: newAskedOn(page);
    [asked->cells addObject:cell];
    if (!asked->about.teaser) return 0;
    SGRAlbumNoteView *note = objc_getAssociatedObject(cell, &kNoteKey);
    if (!note) {
        note = [SGRAlbumNoteView new];
        [note addTarget:note action:@selector(opened) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(cell, &kNoteKey, note, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell addSubview:note];
    }
    note.album = asked->album;
    note.about = asked->about;
    return kNoteGap + [note heightForWidth:width - 2 * SGRSideMargin];
}

void SGRAlbumLayNote(UICollectionViewCell *cell, CGFloat top) {
    SGRAlbumNoteView *note = objc_getAssociatedObject(cell, &kNoteKey);
    if (!note) return;
    CGFloat width = cell.bounds.size.width - 2 * SGRSideMargin;
    CGRect frame = CGRectMake(SGRSideMargin, top + kNoteGap, width, [note heightForWidth:width]);
    if (!CGRectEqualToRect(note.frame, frame)) note.frame = frame;
}

void SGRAlbumRemoveNote(UICollectionViewCell *cell) {
    UIView *note = objc_getAssociatedObject(cell, &kNoteKey);
    if (!note) return;
    [note removeFromSuperview];
    objc_setAssociatedObject(cell, &kNoteKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
