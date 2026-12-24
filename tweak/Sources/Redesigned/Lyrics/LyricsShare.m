#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Core/SGLanguage.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRPalette.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "LyricsShare.h"

// The picture, in points: 1080 pixels wide, as tall as its lines.
static const CGFloat kCardWidth = 360, kCardScale = 3, kCardSide = 24, kCardCover = 56, kCardGap = 12, kCardLineGap = 8;

NSString *SGRLyricsCopyText(SGKaraokeLine *line, BOOL translated) {
    NSString *text = SGKaraokeLineText(line);
    return translated && line.translation.length ? [NSString stringWithFormat:@"%@\n%@", text, line.translation] : text;
}

BOOL SGRLyricsShareToggle(NSMutableIndexSet *chosen, NSUInteger row) {
    if ([chosen containsIndex:row]) [chosen removeIndex:row];
    else if (chosen.count < SGRLyricsShareMost) [chosen addIndex:row];
    else return NO;
    return YES;
}

UIImage *SGRLyricsCard(NSArray<NSString *> *lines, NSString *title, NSString *artist, UIImage *cover, UIColor *ground) {
    NSMutableAttributedString *words = [NSMutableAttributedString new];
    for (NSString *line in lines) {
        BOOL rightToLeft = SGKaraokeReadsRightToLeft(line);
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.alignment = rightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
        style.baseWritingDirection = rightToLeft ? NSWritingDirectionRightToLeft : NSWritingDirectionLeftToRight;
        if (words.length) style.paragraphSpacingBefore = kCardLineGap;
        [words appendAttributedString:[[NSAttributedString alloc] initWithString:words.length ? [@"\n" stringByAppendingString:line] : line attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:26 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: UIColor.whiteColor,
            NSParagraphStyleAttributeName: style,
        }]];
    }
    CGFloat inside = kCardWidth - 2 * kCardSide, top = kCardSide + kCardCover + 20;
    CGFloat tall = ceil([words boundingRectWithSize:CGSizeMake(inside, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = kCardScale;
    format.opaque = YES;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(kCardWidth, top + tall + kCardSide) format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [ground setFill];
        [context fillRect:context.format.bounds];
        CGFloat x = kCardSide;
        if (cover) {
            CGRect box = CGRectMake(kCardSide, kCardSide, kCardCover, kCardCover);
            CGFloat fill = MAX(kCardCover / cover.size.width, kCardCover / cover.size.height);
            CGSize size = CGSizeMake(cover.size.width * fill, cover.size.height * fill);
            CGContextSaveGState(context.CGContext);
            [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:SGRRadiusThumb] addClip];
            [cover drawInRect:CGRectMake(CGRectGetMidX(box) - size.width / 2, CGRectGetMidY(box) - size.height / 2, size.width, size.height)];
            CGContextRestoreGState(context.CGContext);
            x = CGRectGetMaxX(box) + kCardGap;
        }
        NSMutableParagraphStyle *oneLine = [NSMutableParagraphStyle new];
        oneLine.lineBreakMode = NSLineBreakByTruncatingTail;
        [title drawInRect:CGRectMake(x, kCardSide + 7, kCardWidth - kCardSide - x, 22) withAttributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: UIColor.whiteColor, NSParagraphStyleAttributeName: oneLine}];
        [artist drawInRect:CGRectMake(x, kCardSide + 29, kCardWidth - kCardSide - x, 20) withAttributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:15], NSForegroundColorAttributeName: SGRSecondary(), NSParagraphStyleAttributeName: oneLine}];
        [words drawWithRect:CGRectMake(kCardSide, top, inside, tall) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    }];
}

#pragma mark - the picker

@interface SGRLyricsPicker : UITableViewController
@end

@implementation SGRLyricsPicker {
    NSArray<SGKaraokeLine *> *_lines;
    NSMutableIndexSet *_chosen;
    // The song's as the picker opened: the player can move on while it is up.
    NSString *_song, *_artist;
    UIImage *_cover;
    UIColor *_ground;
}

- (instancetype)initWithLines:(NSArray<SGKaraokeLine *> *)lines chosen:(NSUInteger)chosen track:(NSString *)trackID {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    _lines = lines;
    _chosen = [NSMutableIndexSet indexSet];
    if (chosen != NSNotFound) [_chosen addIndex:chosen];
    SPTPlayerTrack *track = SGKaraokeTrackFor(trackID);
    _song = track.trackTitle;
    _artist = track.artistName;
    _ground = SGRNeutralField();
    // Until the playing song's own picture is in, the last one published is another song's.
    NSString *shows;
    UIImage *cover = SGRNowPlayingArtwork(&shows, NULL);
    if ([shows isEqualToString:SGURIString(SGPlayerState().track.URI)]) _cover = cover;
    if (_cover) {
        [SGRPalette paletteForImage:_cover request:(SGRPaletteRequest){.mainColor = YES} completion:^(SGRPalette *palette) {
            if (palette) self->_ground = palette.fieldColor;
        }];
    }
    self.title = SGL(@"Choose up to 5 lines");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithTitle:SGL(@"Share") style:UIBarButtonItemStyleDone target:self action:@selector(share)];
    // Spotify's bars tint everything white: from iOS 26 on that fills this button, under a title just as white.
    share.tintColor = SGRAccent();
    UIColor *ink = SGBelowiOS26() ? SGRAccent() : SGRInkOnAccent(SGRAccent());
    for (NSNumber *state in @[@(UIControlStateNormal), @(UIControlStateHighlighted)])
        [share setTitleTextAttributes:@{NSForegroundColorAttributeName: ink, NSFontAttributeName: SGBoldTitleFont()} forState:state.unsignedIntegerValue];
    share.enabled = _chosen.count > 0;
    self.navigationItem.rightBarButtonItem = share;
    return self;
}

- (void)viewIsAppearing:(BOOL)animated {
    [super viewIsAppearing:animated];
    if (!_chosen.count) return;
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_chosen.firstIndex inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _lines.count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = SGDequeueCell(table, @"line");
    BOOL chosen = [_chosen containsIndex:path.row], full = !chosen && _chosen.count >= SGRLyricsShareMost;
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    content.text = SGKaraokeLineText(_lines[path.row]);
    content.textProperties.color = full ? SGRTertiary() : SGRPrimary();
    cell.contentConfiguration = content;
    SGCheckCell(cell, chosen, SGRAccent());
    if (full) cell.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (!SGRLyricsShareToggle(_chosen, path.row)) return;
    // Every row: the ones not chosen dim or come back as the choice fills or empties, those made ahead of sight too.
    NSMutableArray<NSIndexPath *> *rows = [NSMutableArray array];
    for (NSUInteger row = 0; row < _lines.count; row++) [rows addObject:[NSIndexPath indexPathForRow:row inSection:0]];
    [table reconfigureRowsAtIndexPaths:rows];
    self.navigationItem.rightBarButtonItem.enabled = _chosen.count > 0;
}

- (void)share {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (SGKaraokeLine *line in [_lines objectsAtIndexes:_chosen]) [texts addObject:SGKaraokeLineText(line)];
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"Lyrics.png"]];
    NSString *song = _song, *artist = _artist;
    UIImage *cover = _cover;
    UIColor *ground = _ground;
    // Nothing can be chosen or shared again until the picture is made, off the main thread.
    UIView *page = self.navigationController.view;
    page.userInteractionEnabled = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error;
        BOOL written = [UIImagePNGRepresentation(SGRLyricsCard(texts, song, artist, cover, ground)) writeToURL:file options:NSDataWritingAtomic error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            page.userInteractionEnabled = YES;
            if (!page.window) return;   // pulled down meanwhile
            if (!written) {
                SGShowNotice(self, SGL(@"Could not make the picture"), error.localizedDescription);
                return;
            }
            SGLog(@"lyrics share: %lu lines, cover %@", (unsigned long)texts.count, cover ? @"in" : @"none");
            SGShareFile(file, ^(UIActivityType type, BOOL completed, NSArray *items, NSError *failed) {
                if (completed) [self close];
            });
        });
    });
}

@end

void SGRShareLyrics(NSArray<SGKaraokeLine *> *lines, SGKaraokeLine *chosen, NSString *trackID) {
    if (!lines.count) return;
    NSUInteger row = chosen ? [lines indexOfObjectIdenticalTo:chosen] : NSNotFound;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[SGRLyricsPicker alloc] initWithLines:lines chosen:row track:trackID]];
    nav.view.tintColor = SGRAccent();
    SGPresentDark(nav);
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
    sheet.prefersGrabberVisible = YES;
    if (SGBelowiOS26()) sheet.preferredCornerRadius = SGRSheetCornerRadius();
    // Over the landscape lyrics it stays a card on the bottom edge that can be pulled down, as a meaning's sheet does.
    sheet.prefersEdgeAttachedInCompactHeight = YES;
    SGPresentAfterMenu(nav);
}
