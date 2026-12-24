#import "SGPictureCell.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"

SGModRow *SGPictureRow(NSString *title, NSArray<NSString *> *choices, NSInteger (^get)(void), void (^set)(NSInteger index),
                       UIImage *(^picture)(NSInteger index, CGSize size)) {
    SGModRow *row = SGSegmentRow(title, nil, choices, get, set);
    row.picture = picture;
    return row;
}

static const CGFloat kTop = 11, kSide = 16, kSubtitleGap = 3, kGap = 10, kCardGap = 8, kNameGap = 4, kNoteGap = 8, kBottom = 11;
static const CGFloat kRing = 5;                          // from a picture's edge to the ring's outer edge
static const CGFloat kWidest = 96, kScrolledWidth = 72;  // a picture's width: the most, and in a row of five or more
static const CGFloat kIcon = 64;                         // an app icon's side
static const CGFloat kPreviewSide = 12, kValueGap = 8;

static UIFont *nameFont(SGModRow *row) { return SGTitleFont(); }

static CGSize pictureSize(SGModRow *row, CGFloat width) {
    if (row.pictureSize.width > 0) return row.pictureSize;
    if (row.iconPictures) return CGSizeMake(kIcon, kIcon);
    NSUInteger count = row.segments.count;
    CGFloat side = kScrolledWidth;
    if (count <= 4) side = MIN(kWidest, floor((width - 2 * kSide - (count - 1) * kCardGap) / count) - 2 * kRing);
    return CGSizeMake(side, round(side * 4 / 3));
}

// As wide as its card and ring, or as the longest word of its name where large text makes that wider: a name wraps
// between words and is never cut, and the strip scrolls where the columns no longer fit across.
static CGFloat columnWidth(NSString *name, UIFont *font, CGSize picture) {
    CGFloat width = picture.width + 2 * kRing;
    for (NSString *word in [name componentsSeparatedByString:@" "]) {
        width = MAX(width, ceil([word sizeWithAttributes:@{NSFontAttributeName: font}].width) + 2);
    }
    return width;
}

static NSString *valueOf(SGModRow *row) { return row.value ? row.value() : nil; }

static NSString *subtitleOf(SGModRow *row) {
    // At the accessibility sizes the value leaves the title's line for the line under it.
    if (row.value && SGAccessibilityTextSize()) return valueOf(row);
    return row.subtitleTranslated ? row.subtitle : SGL(row.subtitle);
}

// The room the value takes at the end of the title's line.
static CGFloat valueWidth(SGModRow *row, CGFloat across) {
    NSString *value = SGAccessibilityTextSize() ? nil : valueOf(row);
    if (!value.length) return 0;
    return MIN(ceil([value sizeWithAttributes:@{NSFontAttributeName: SGTitleFont()}].width), floor(across * 0.65));
}

static CGFloat previewHeight(SGModRow *row, CGFloat width) {
    return row.preview ? [row.preview sizeThatFits:CGSizeMake(width - 2 * kPreviewSide, 0)].height : 0;
}

// The title over the subtitle; no height without text.
static void headFrames(SGModRow *row, CGFloat width, CGRect *title, CGRect *subtitle) {
    CGFloat across = width - 2 * kSide, height = SGTextHeight(subtitleOf(row), SGSubtitleFont(), across);
    CGFloat taken = valueWidth(row, across), titleWidth = across - (taken ? taken + kValueGap : 0);
    *title = CGRectMake(kSide, kTop, titleWidth, SGTextHeight(SGL(row.title), SGTitleFont(), titleWidth));
    *subtitle = CGRectMake(kSide, CGRectGetMaxY(*title) + (height ? kSubtitleGap : 0), across, height);
}

static CGFloat namesHeight(SGModRow *row, CGSize picture) {
    CGFloat height = 0;
    for (NSString *choice in row.segments) {
        height = MAX(height, SGTextHeight(SGL(choice), nameFont(row), columnWidth(SGL(choice), nameFont(row), picture)));
    }
    return height;
}

// The longest note's, with the gap over it; nothing without notes.
static CGFloat noteRoom(SGModRow *row, CGFloat width) {
    CGFloat height = 0;
    for (NSString *note in row.choiceNotes) height = MAX(height, SGTextHeight(SGL(note), SGSubtitleFont(), width - 2 * kSide));
    return height ? kNoteGap + height : 0;
}

#pragma mark - a card

@interface SGPictureCard : UIControl
@property (nonatomic, readonly) UIImageView *picture;
@property (nonatomic, readonly) UIView *ring;
@property (nonatomic, readonly) UILabel *name;
@property (nonatomic) CGFloat corner;   // of the picture, as a part of its width
@property (nonatomic, copy) NSString *drawing;   // the key of the slow picture asked for
@property (nonatomic, copy) void (^remove)(void);   // Delete on a long press, for a card that can go
@end

@implementation SGPictureCard

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _picture = [UIImageView new];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.layer.masksToBounds = YES;
    _picture.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];   // until a slow picture is drawn
    _picture.layer.cornerCurve = kCACornerCurveContinuous;
    _ring = [UIView new];
    _ring.layer.borderWidth = 2.5;
    _ring.layer.cornerCurve = kCACornerCurveContinuous;
    _ring.alpha = 0;
    _name = [UILabel new];
    _name.numberOfLines = 0;
    _name.textAlignment = NSTextAlignmentCenter;
    _name.textColor = SGGrey();
    for (UIView *view in @[_ring, _picture, _name]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    self.isAccessibilityElement = YES;
    return self;
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    void (^remove)(void) = self.remove;
    if (!remove) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        UIAction *delete = [UIAction actionWithTitle:SGL(@"Delete") image:[UIImage systemImageNamed:@"trash"] identifier:nil
                                             handler:^(UIAction *action) { remove(); }];
        delete.attributes = UIMenuElementAttributesDestructive;
        return [UIMenu menuWithChildren:@[delete]];
    }];
}

- (void)setHighlighted:(BOOL)highlighted {
    if (highlighted == self.highlighted) return;
    [super setHighlighted:highlighted];
    BOOL dips = highlighted && !UIAccessibilityIsReduceMotionEnabled();
    [UIView animateWithDuration:0.2 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.alpha = highlighted ? 0.75 : 1;
        self.transform = dips ? CGAffineTransformMakeScale(0.95, 0.95) : CGAffineTransformIdentity;
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = _picture.bounds.size, card = self.bounds.size;
    _picture.frame = CGRectMake((card.width - size.width) / 2, kRing, size.width, size.height);
    _ring.frame = CGRectInset(_picture.frame, -kRing, -kRing);
    _picture.layer.cornerRadius = size.width * _corner;
    _ring.layer.cornerRadius = _picture.layer.cornerRadius + kRing;
    CGFloat y = CGRectGetMaxY(_ring.frame) + kNameGap;
    _name.frame = CGRectMake(0, y, card.width, SGTextHeight(_name.text, _name.font, card.width));
}

@end

// A table's own scroll view leaves a touch with a control under it; a strip of cards has to scroll from a card.
@interface SGPictureStrip : UIScrollView
@end

@implementation SGPictureStrip
- (BOOL)touchesShouldCancelInContentView:(UIView *)view { return YES; }
@end

#pragma mark - the cell

@implementation SGPictureCell {
    SGModRow *_row;
    UILabel *_title, *_value, *_subtitle, *_note;
    UIView *_preview;
    SGPictureStrip *_strip;
    NSMutableArray<SGPictureCard *> *_cards;
    NSString *_state;   // the row's pictureState the cards are drawn for
    BOOL _reveal;   // bring the chosen card into view on the next layout
}

+ (CGFloat)widthFor:(SGModRow *)row {
    CGFloat width = 2 * kSide + (row.segments.count - 1) * kCardGap;
    for (NSString *choice in row.segments) width += columnWidth(SGL(choice), nameFont(row), CGSizeMake(row.iconPictures ? kIcon : kWidest, 0));
    return width;
}

+ (CGFloat)heightFor:(SGModRow *)row width:(CGFloat)width {
    CGSize picture = pictureSize(row, width);
    CGRect title, subtitle;
    headFrames(row, width, &title, &subtitle);
    CGFloat preview = previewHeight(row, width);
    return CGRectGetMaxY(subtitle) + (preview ? kGap + preview : 0) + kGap + picture.height + 2 * kRing + kNameGap + namesHeight(row, picture) + noteRoom(row, width) + kBottom;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    SGSeparatorFrom(self, kSide);
    _title = [UILabel new];
    _title.textColor = UIColor.whiteColor;
    _title.numberOfLines = 0;
    _value = [UILabel new];
    _value.textColor = SGGrey();
    _subtitle = [UILabel new];
    _subtitle.textColor = SGGrey();
    _subtitle.numberOfLines = 0;
    _note = [UILabel new];
    _note.textColor = SGGrey();
    _note.numberOfLines = 0;
    _strip = [SGPictureStrip new];
    _strip.showsHorizontalScrollIndicator = NO;
    _strip.scrollsToTop = NO;
    _cards = [NSMutableArray array];
    for (UIView *view in @[_title, _value, _subtitle, _strip, _note]) [self.contentView addSubview:view];
    return self;
}

- (void)showRow:(SGModRow *)row waiting:(BOOL)waiting {
    _row = row;
    _title.font = SGTitleFont();
    _title.text = SGL(row.title);
    _subtitle.font = SGSubtitleFont();
    _subtitle.text = subtitleOf(row);
    _value.font = SGTitleFont();
    _value.text = SGAccessibilityTextSize() ? nil : valueOf(row);
    // A row's preview is one view, which a cell takes over from whichever cell showed it last.
    if (_preview != row.preview && _preview.superview == self.contentView) [_preview removeFromSuperview];
    _preview = row.preview;
    if (_preview) [self.contentView addSubview:_preview];
    _note.font = SGSubtitleFont();
    // A reused cell drops the last row's cards and their pictures.
    [_cards makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [_cards removeAllObjects];
    _strip.userInteractionEnabled = !waiting;
    _state = row.pictureState ? row.pictureState() : nil;
    [row.segments enumerateObjectsUsingBlock:^(NSString *choice, NSUInteger i, BOOL *stop) {
        SGPictureCard *card = [SGPictureCard new];
        card.tag = (NSInteger)i;
        card.enabled = !waiting;
        card.corner = row.iconPictures ? 0.225 : 0.12;
        card.name.font = nameFont(row);
        card.name.text = SGL(choice);
        card.accessibilityLabel = row.title ? [NSString stringWithFormat:@"%@, %@", SGL(row.title), SGL(choice)] : SGL(choice);
        card.accessibilityTraits = UIAccessibilityTraitButton | (waiting ? UIAccessibilityTraitNotEnabled : 0);
        [card addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        if (row.canDelete && row.canDelete((NSInteger)i)) {
            void (^remove)(void) = ^{ row.deleteChoice((NSInteger)i); };
            card.remove = remove;
            card.contextMenuInteractionEnabled = YES;
            card.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Delete")
                actionHandler:^BOOL(UIAccessibilityCustomAction *action) { remove(); return YES; }]];
        }
        [self->_strip addSubview:card];
        [self->_cards addObject:card];
    }];
    [UIView performWithoutAnimation:^{ [self readSegment]; }];
    _strip.contentOffset = CGPointZero;
    _reveal = YES;
    [self setNeedsLayout];
}

// showWaiting (SGModPage.m) says on the cell why a row waits; the cards are what VoiceOver reads.
- (void)setAccessibilityHint:(NSString *)hint {
    [super setAccessibilityHint:hint];
    for (SGPictureCard *card in _cards) {
        NSUInteger index = (NSUInteger)card.tag;
        card.accessibilityHint = hint ?: index < _row.choiceNotes.count ? SGL(_row.choiceNotes[index]) : _subtitle.text;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_row) return;
    CGFloat width = self.contentView.bounds.size.width;
    CGRect title, subtitle;
    headFrames(_row, width, &title, &subtitle);
    _title.frame = title;
    _subtitle.frame = subtitle;
    CGFloat taken = valueWidth(_row, width - 2 * kSide);
    BOOL rightToLeft = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _value.frame = CGRectMake(width - kSide - taken, kTop, taken, title.size.height);
    if (rightToLeft) {
        _value.frame = CGRectMake(kSide, kTop, taken, title.size.height);
        _title.frame = CGRectOffset(title, width - 2 * kSide - title.size.width, 0);
    }
    CGFloat top = CGRectGetMaxY(subtitle) + kGap, preview = previewHeight(_row, width);
    if (preview) {
        _preview.frame = CGRectMake(kPreviewSide, top, width - 2 * kPreviewSide, preview);
        top += preview + kGap;
    }

    CGSize picture = pictureSize(_row, width);
    CGFloat cardHeight = picture.height + 2 * kRing + kNameGap + namesHeight(_row, picture);
    _strip.frame = CGRectMake(0, top, width, cardHeight);
    CGFloat total = (_cards.count - 1) * kCardGap;
    for (SGPictureCard *card in _cards) total += columnWidth(card.name.text, card.name.font, picture);
    // Centered while they fit; from the leading edge, to scroll, where they do not.
    CGFloat x = MAX(kSide, floor((width - total) / 2));
    if (_row.picturesLead && total + 2 * kSide <= width) {
        // The first picture, not its wider column, stands in line with the title; mirrored, at the other side.
        BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        CGFloat lead = (columnWidth(_cards.firstObject.name.text, _cards.firstObject.name.font, picture) - picture.width) / 2;
        x = mirrored ? width - kSide - total + lead : kSide - lead;
    }
    for (SGPictureCard *card in _cards) {
        CGFloat column = columnWidth(card.name.text, card.name.font, picture);
        [self drawCard:card size:picture];
        card.picture.bounds = (CGRect){CGPointZero, picture};
        // Not its frame: a pick lays the cell out while the card is still scaled by the press, and a frame set then leaves
        // it larger, its picture and ring jumping, until the next layout.
        card.bounds = CGRectMake(0, 0, column, cardHeight);
        card.center = CGPointMake(x + column / 2, cardHeight / 2);
        [card setNeedsLayout];
        x += column + kCardGap;
    }
    [self placeNote];
    _strip.contentSize = CGSizeMake(x - kCardGap + kSide, cardHeight);
    if (!_reveal) return;
    _reveal = NO;
    for (SGPictureCard *card in _cards) if (card.selected) [_strip scrollRectToVisible:CGRectInset(card.frame, -kSide, 0) animated:NO];
}

- (void)placeNote {
    CGFloat across = self.contentView.bounds.size.width - 2 * kSide;
    _note.frame = CGRectMake(kSide, CGRectGetMaxY(_strip.frame) + kNoteGap, across, SGTextHeight(_note.text, _note.font, across));
}

- (void)drawCard:(SGPictureCard *)card size:(CGSize)size {
    SGModRow *row = _row;
    NSInteger index = card.tag;
    NSString *key = [NSString stringWithFormat:@"%ld/%g/%@", (long)index, size.width, _state ?: @""];
    UIImage *drawn = row.drawn[key];
    if (!drawn && !row.slowPicture) row.drawn[key] = drawn = row.picture(index, size);
    card.picture.image = drawn;
    if (drawn || [card.drawing isEqualToString:key]) return;
    card.drawing = key;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *image = row.picture(index, size);
        dispatch_async(dispatch_get_main_queue(), ^{
            row.drawn[key] = image;
            [UIView transitionWithView:card.picture duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ card.picture.image = image; } completion:nil];
        });
    });
}

- (void)readSegment {
    if (_row.value) {
        NSString *value = valueOf(_row);
        UILabel *shown = SGAccessibilityTextSize() ? _subtitle : _value;
        if (![value isEqualToString:shown.text]) {
            shown.text = value;
            [self setNeedsLayout];
        }
    }
    NSInteger selected = _row.segmentIndex();
    NSArray<NSString *> *notes = _row.choiceNotes;
    NSString *note = selected >= 0 && selected < (NSInteger)notes.count ? SGL(notes[(NSUInteger)selected]) : nil;
    if (note != _note.text && ![note isEqualToString:_note.text]) {
        _note.text = note;
        [self placeNote];
    }
    NSString *state = _row.pictureState ? _row.pictureState() : nil;
    if (state && ![state isEqualToString:_state]) {
        _state = state;
        for (SGPictureCard *card in _cards) {
            CGSize size = card.picture.bounds.size;
            if (size.width <= 0) continue;   // drawn by the first layout
            [UIView transitionWithView:card.picture duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ [self drawCard:card size:size]; } completion:nil];
        }
    }
    for (SGPictureCard *card in _cards) {
        BOOL on = card.tag == selected;
        if (card.selected == on) continue;   // asked again every second
        card.selected = on;
        card.accessibilityTraits ^= UIAccessibilityTraitSelected;
        card.ring.layer.borderColor = SGAccentMark().CGColor;
        // A crossfade, which Reduce Motion keeps: nothing moves.
        [UIView animateWithDuration:0.2 animations:^{ card.ring.alpha = on; }];
        card.name.textColor = on ? UIColor.whiteColor : SGGrey();
    }
}

- (void)tapped:(SGPictureCard *)card {
    NSInteger (^get)(void) = _row.segmentIndex;
    NSInteger index = card.tag;
    [_strip scrollRectToVisible:CGRectInset(card.frame, -kSide, 0) animated:YES];
    if (index != get()) {
        // The row has no key, so it is counted under its title and choices.
        if (_row.needsRestart) {
            SGRestartWillChange([NSString stringWithFormat:@"picture.%@.%@", _row.title, [_row.segments componentsJoinedByString:@"."]],
                                ^id { return @(get()); });
        }
        _row.setSegmentIndex(index);
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [self readSegment];
    }
    if (self.picked) self.picked();
}

@end
