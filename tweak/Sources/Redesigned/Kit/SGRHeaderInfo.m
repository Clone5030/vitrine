// Laid out top down from where the content has to start
// for its bottom to sit SGRHeaderInfoBottom above the view's.
#import "Core/SGCore.h"
#import "Core/SGLanguage.h"
#import "SGRHeaderInfo.h"
#import "SGRActionRow.h"
#import "SGRRestyle.h"
#import "SGRTokens.h"

const CGFloat SGRHeaderInfoBottom = 14;
const CGFloat SGRHeaderInfoTitleRise = 56;

UIControl *SGRHeaderDownloadControl(UIView *header) {
    static char granularKey, plainKey;
    UIView *button = SGRFindByIdentifier(header, @"DownloadButton.Granular*", &granularKey);
    if (![button isKindOfClass:UIControl.class]) {
        button = SGRFindByIdentifier(header, @"Components.UI.DownloadButton", &plainKey);
    }
    return [button isKindOfClass:UIControl.class] ? (UIControl *)button : nil;
}

BOOL SGRFullBleedCovers(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ on = SGEnabled(SGRKeyFullBleedCovers); });
    return on;
}

// The text kSide in from the edges; Play at least kPlayWidth wide, the Music app's; the gaps between.
static const CGFloat kSide = 20, kPlayWidth = 148, kRowSpacing = 16, kRowAbove = 16, kAboutAbove = 14;
// The songs under the header are in a column this wide in the middle of an iPad's page (upright and sideways, 9.2.10).
const CGFloat SGRHeaderColumn = 672;
// From the page's own view under the row to the description, and how far that view reaches into the margin under the
// content without one: its text is in its middle, so it needs less there.
static const CGFloat kUnderRowGap = 2, kUnderRowSinks = 8;
static CGFloat sideOf(CGFloat width) {
    return kSide + MAX(0, round((width - SGRHeaderColumn) / 2));
}
// The artist row's round play, and the size of the symbols in it and in the "i".
static const CGFloat kRoundPlay = 56, kRoundPlayGlyph = 24, kInfoGlyph = 20;

// Its font and color come from -sgr_applyTextStyle.
static UILabel *infoLabel(UIView *parent, NSInteger lines, NSTextAlignment alignment) {
    UILabel *label = [UILabel new];
    label.numberOfLines = lines;
    label.textAlignment = alignment;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.hidden = YES;
    [parent addSubview:label];
    return label;
}

static BOOL setText(UILabel *label, NSString *text) {
    if ([label.text ?: @"" isEqualToString:text ?: @""]) return NO;
    label.text = text;
    label.hidden = text.length == 0;
    return YES;
}

// The most a title picture takes: a share of the text's width, and a height near three lines of the title.
static const CGFloat kLogoWidthShare = 0.8, kLogoMaxHeight = 64;
// The most a user's own logo may grow past that: two lines of a large name.
static const CGFloat kLogoMostScale = 1.75;
// Under the title, and under a picture in its place.
static const CGFloat kLineGap = 2, kPictureBelow = 8;
// Between the creator's picture and the name.
static const CGFloat kPictureGap = 8;

// A face is at least this wide, and square give or take a point.
static const CGFloat kMinFace = 16;

UIImageView *SGRCreatorPicture(UIView *root) {
    if (!root) return nil;
    // The faces of a facepile overlap, the leading one first to the eye.
    BOOL rtl = root.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    __block UIImageView *found = nil;
    __block CGFloat edge = 0;
    SGForEachView(root, ^(UIView *v) {
        CGSize size = v.bounds.size;
        if (![v isKindOfClass:UIImageView.class] || size.width < kMinFace || fabs(size.width - size.height) > 1) return;
        CGFloat x = [v convertPoint:CGPointMake(rtl ? size.width : 0, 0) toView:root].x;
        if (!found || (rtl ? x > edge : x < edge)) found = (UIImageView *)v, edge = x;
    });
    return found;
}

// The artist row's two controls, which are not Spotify's to mirror: a round play that fires Spotify's play button
// and draws play or pause by the state it is handed, and a glass circle that runs a block.
@interface SGRRoundPlay : UIControl
@property (nonatomic, weak) UIView *source;
@property (nonatomic, copy) UIColor *glyphColor;
- (void)showPlaying:(BOOL)playing;
@end
@implementation SGRRoundPlay {
    UIImageView *_glyph;
    NSInteger _shown;   // 1 pause, 0 play, -1 none yet
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _shown = -1;
    self.backgroundColor = UIColor.whiteColor;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _glyph = [UIImageView new];
    _glyph.contentMode = UIViewContentModeCenter;
    _glyph.userInteractionEnabled = NO;
    [self addSubview:_glyph];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(sgr_down) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(sgr_up) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self addTarget:self action:@selector(sgr_tap) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2;
    _glyph.frame = self.bounds;
}
- (void)setGlyphColor:(UIColor *)color {
    _glyphColor = [color copy];
    _glyph.tintColor = color;
}
- (void)showPlaying:(BOOL)playing {
    if (_shown == playing) return;
    BOOL animated = _shown >= 0 && self.window && !SGRReduceMotion();
    _shown = playing;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:kRoundPlayGlyph weight:UIImageSymbolWeightSemibold];
    UIImage *image = [UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill" withConfiguration:config];
    if (animated) {
        if (@available(iOS 17.0, *)) [_glyph setSymbolImage:image withContentTransition:[NSSymbolReplaceContentTransition replaceDownUpTransition]];
        else _glyph.image = image;
    } else {
        _glyph.image = image;
    }
    self.accessibilityLabel = playing ? @"Pause" : @"Play";
}
- (void)sgr_down {
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformMakeScale(0.94, 0.94); }, nil);
}
- (void)sgr_up {
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformIdentity; }, nil);
}
- (void)sgr_tap {
    SGRActivate(self.source);
}
@end
// A flat circle with a symbol that runs a block: the "i" (About) and the artist's Download.
@interface SGRInfoButton : UIControl
@property (nonatomic, copy) void (^action)(void);
- (instancetype)initWithSymbol:(NSString *)symbol label:(NSString *)label;
@end
@implementation SGRInfoButton {
    UIImageView *_glyph;
}
- (instancetype)initWithSymbol:(NSString *)symbol label:(NSString *)label {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:kInfoGlyph weight:UIImageSymbolWeightSemibold];
    _glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol withConfiguration:config]];
    _glyph.contentMode = UIViewContentModeCenter;
    _glyph.tintColor = SGRPrimary();
    _glyph.userInteractionEnabled = NO;
    [self addSubview:_glyph];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = label;
    [self addTarget:self action:@selector(sgr_down) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(sgr_up) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self addTarget:self action:@selector(sgr_tap) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    SGRKeepFlatCircle(self, NO);
    _glyph.frame = self.bounds;
}
- (void)sgr_down {
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformMakeScale(0.92, 0.92); }, nil);
}
- (void)sgr_up {
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformIdentity; }, nil);
}
- (void)sgr_tap {
    if (self.action) self.action();
}
@end
@interface SGRHeaderInfo () <UIContextMenuInteractionDelegate>
@end

@implementation SGRHeaderInfo {
    UILabel *_title, *_creator, *_length, *_about;
    NSString *_aboutText;   // without the "More" the label may end in
    UIImageView *_logo;
    UIImageView *_picture;   // the creator's, round, before the name
    __weak UIImageView *_pictureSource;
    UIImage *_titleImage;   // what the title's place is laid out for; the logo keeps its picture while it fades out
    SGRMirrorButton *_shuffle, *_trailing, *_download;
    UIScrollView *_leadingControls;
    SGRInfoButton *_artistDownload;
    UIImage *_shuffleGlyph;   // _shuffle fallback for pages without a custom leading glyph.
    SGRPlayCapsule *_play;
    // The artist row's, made by -showInfoPlay:... and never by the other pages.
    SGRRoundPlay *_roundPlay;
    SGRInfoButton *_info;
    __weak UIView *_creatorLink;
    // contentHeightForWidth:'s last answer, for _measuredWidth; a negative width is none. Cleared when the text, its
    // fonts or the title picture change, the only things it measures.
    CGFloat _measuredWidth, _measuredHeight, _measuredAbout;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _measuredWidth = -1;
    _titleImageMaxHeight = kLogoMaxHeight;
    _titleImageScale = 1;
    _title = infoLabel(self, 2, NSTextAlignmentCenter);
    _title.accessibilityTraits = UIAccessibilityTraitHeader;
    _creator = infoLabel(self, 1, NSTextAlignmentCenter);
    _length = infoLabel(self, 1, NSTextAlignmentCenter);
    _about = infoLabel(self, 2, NSTextAlignmentNatural);
    [self sgr_applyTextStyle];
    _picture = [UIImageView new];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    _picture.hidden = YES;
    [self addSubview:_picture];

    _shuffle = [[SGRMirrorButton alloc] initWithFrame:CGRectZero];
    _shuffle.fallbackGlyph = _shuffleGlyph = [UIImage systemImageNamed:@"shuffle"];
    // White like the buttons beside it, on and off -- Spotify's off gray read as a disabled button next to the
    // white download (issue #65). On is the lighter circle.
    _shuffle.glyphColor = SGRPrimary();
    _shuffle.onGlyphColor = SGRPrimary();
    _play = [[SGRPlayCapsule alloc] initWithFrame:CGRectZero];
    _play.fillColor = UIColor.whiteColor;
    _trailing = [[SGRMirrorButton alloc] initWithFrame:CGRectZero];
    _shuffle.flat = _trailing.flat = YES;
    for (UIView *button in @[_shuffle, _play, _trailing]) {
        button.hidden = YES;
        [self addSubview:button];
    }
    return self;
}

// The text's fonts and colors, which follow the text size, Bold Text and Increase Contrast.
- (void)sgr_applyTextStyle {
    _title.font = SGRFont(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryExtraLarge);
    _title.textColor = SGRPrimary();
    _creator.font = SGRFont(UIFontTextStyleBody, UIFontWeightRegular, UIContentSizeCategoryExtraLarge);
    _creator.textColor = SGRPageSecondary();
    _length.font = SGRFont(UIFontTextStyleFootnote, UIFontWeightRegular, UIContentSizeCategoryExtraLarge);
    _length.textColor = SGRPageSecondary();
    _about.font = SGRFont(UIFontTextStyleFootnote, UIFontWeightRegular, UIContentSizeCategoryExtraLarge);
    _about.textColor = SGRPageSecondary();
    [self sgr_drawAbout];
}

- (void)sgr_drawAbout {
    if (!_aboutText.length || !_aboutAction) {
        _about.text = _aboutText;
        return;
    }
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:_aboutText
        attributes:@{NSFontAttributeName: _about.font, NSForegroundColorAttributeName: SGRPageSecondary()}];
    // The space before it does not break, so the word is never alone in a line of its own.
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\u00a0" stringByAppendingString:SGL(@"More")]
        attributes:@{NSFontAttributeName: SGRFont(UIFontTextStyleFootnote, UIFontWeightSemibold, UIContentSizeCategoryExtraLarge), NSForegroundColorAttributeName: SGRPrimary()}]];
    _about.attributedText = text;
}

- (BOOL)sgr_showAbout:(NSString *)about {
    if ([_aboutText ?: @"" isEqualToString:about ?: @""]) return NO;
    _aboutText = [about copy];
    _about.hidden = about.length == 0;
    _about.accessibilityLabel = about;
    [self sgr_drawAbout];
    return YES;
}

- (void)setAboutAction:(void (^)(void))action {
    BOOL had = _aboutAction != nil, has = action != nil;
    _aboutAction = [action copy];
    if (had == has) return;
    _about.userInteractionEnabled = has;
    _about.accessibilityTraits = has ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
    _about.accessibilityHint = has ? SGL(@"More") : nil;
    if (has && !_about.gestureRecognizers.count) {
        [_about addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sgr_aboutTapped)]];
    }
    [self sgr_drawAbout];
    _measuredWidth = -1;
    [self setNeedsLayout];
}

- (void)sgr_aboutTapped {
    if (_aboutAction) _aboutAction();
}

- (void)fadeInLateText:(void (^)(void))change {
    BOOL had = !_about.hidden;
    if (self.window) {
        CATransition *fade = [CATransition animation];
        fade.duration = SGRCrossfade;
        [_length.layer addAnimation:fade forKey:@"late"];
    }
    // The label gets its place at once, or it would fly there from the corner in the page's own animation.
    [UIView performWithoutAnimation:^{
        change();
        [self layoutIfNeeded];
    }];
    if (had || _about.hidden || !self.window) return;
    _about.alpha = 0;
    SGRAnimate(SGRMotionFade, ^{ self->_about.alpha = 1; }, nil);
}

- (void)setUnderRow:(UIView *)view {
    if (_underRow == view) return;
    [_underRow removeFromSuperview];
    _underRow = view;
    if (view) [self addSubview:view];
    _measuredWidth = -1;
    [self setNeedsLayout];
}

- (CGFloat)sgr_underRowIn:(CGFloat)text {
    return _underRow ? [_underRow sizeThatFits:CGSizeMake(text, CGFLOAT_MAX)].height : 0;
}

- (NSInteger)aboutLines {
    return _about.numberOfLines;
}

- (void)setAboutLines:(NSInteger)lines {
    if (_about.numberOfLines == lines) return;
    _about.numberOfLines = lines;
    _measuredWidth = -1;
    [self setNeedsLayout];
}

- (void)setAboutRoom:(CGFloat)room {
    if (_aboutRoom == room) return;
    _aboutRoom = room;
    [self setNeedsLayout];
}

- (CGFloat)aboutHeightForWidth:(CGFloat)width {
    [self contentHeightForWidth:width];
    return _measuredAbout;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    UITraitCollection *now = self.traitCollection;
    if ([now.preferredContentSizeCategory isEqualToString:previous.preferredContentSizeCategory]
        && now.legibilityWeight == previous.legibilityWeight
        && now.accessibilityContrast == previous.accessibilityContrast) return;
    [self sgr_applyTextStyle];
    _measuredWidth = -1;
    [self setNeedsLayout];
    // The page's header places this view by its height for the text size, so it lays out again too.
    [self.superview setNeedsLayout];
}

// Touches only for the buttons, a description with more to it and, where there is one, the creator line: the
// rest of the text lets a pull or a tap through to the page under it.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == _creator) return [self sgr_creatorHit:point] ?: [self sgr_nameHit:point];
    return hit;
}

- (NSString *)titleText {
    return _title.text;
}

- (CGFloat)titleBottomIn:(UIView *)view {
    UIView *shown = self.titleView;
    return CGRectIsEmpty(shown.frame) ? NAN : CGRectGetMaxY([self convertRect:shown.frame toView:view]);
}

- (void)fadeUnderBarOf:(UIView *)page {
    static const CGFloat kBarMiddle = 36, kSpan = 24;
    for (UIView *sub in self.subviews) {
        // Not the one of name and logo that is away, nor a cover a page has put beside the lines.
        if (sub == (_titleImage ? _title : _logo) || !CGRectIntersectsRect(sub.frame, self.bounds)) continue;
        CGFloat top = CGRectGetMinY([self convertRect:sub.frame toView:page]);
        CGFloat alpha = page ? MAX(0, MIN(1, (top - kBarMiddle) / kSpan)) : 1;
        if (fabs(sub.alpha - alpha) > 0.01) sub.alpha = alpha;
    }
}

- (UIImageView *)titleImageView {
    if (_logo) return _logo;
    _logo = [UIImageView new];
    _logo.contentMode = UIViewContentModeScaleAspectFit;
    _logo.isAccessibilityElement = YES;
    _logo.accessibilityTraits = UIAccessibilityTraitHeader;
    _logo.alpha = 0;
    [self addSubview:_logo];
    return _logo;
}

- (UIView *)titleView {
    return _titleImage ? _logo : _title;
}

- (CGFloat)titleImageMostScale {
    return _leading || _titleImageMaxHeight < kLogoMaxHeight ? 1 : kLogoMostScale;
}

- (void)setTitleImageScale:(CGFloat)scale {
    if (scale == _titleImageScale) return;
    _titleImageScale = scale;
    _measuredWidth = -1;
    [self setNeedsLayout];
    // The page's header places this view by its height, so it lays out again too.
    [self.superview setNeedsLayout];
    if (self.titleImageScaled) self.titleImageScaled();
}

- (void)setTitleImagePlace:(CGFloat)place {
    if (place == _titleImagePlace) return;
    _titleImagePlace = place;
    [self setNeedsLayout];
}

// The picture often arrives from the network with the page already on screen. There the picture and the
// title cross over, and the block makes room for the picture in one move rather than in a frame, the picture
// growing out of the title's place; out of a window it all happens at once.
- (void)showTitleImage:(UIImage *)image {
    if (_titleImage == image) return;
    (void)self.titleImageView;
    _titleImage = image;
    _measuredWidth = -1;
    _title.accessibilityElementsHidden = image != nil;
    if (image) {
        if (!_logo.image) [UIView performWithoutAnimation:^{ self->_logo.frame = self->_title.frame; }];
        _logo.image = image;
        _logo.hidden = NO;
    }
    [self setNeedsLayout];
    void (^fade)(void) = ^{
        self->_logo.alpha = image ? 1 : 0;
        self->_title.alpha = image ? 0 : 1;
    };
    void (^faded)(BOOL) = ^(BOOL finished) {
        if (self->_titleImage) return;
        self->_logo.image = nil;
        self->_logo.hidden = YES;
    };
    if (!self.window) {
        fade();
        faded(YES);
        return;
    }
    SGRAnimate(SGRMotionFade, fade, faded);
    SGRAnimateLayout(self, ^{ [self layoutIfNeeded]; }, nil);
}

// The space under a line: a picture needs more room under it than a line of text does.
- (CGFloat)sgr_gapAfter:(UILabel *)label {
    if (label == _title && _titleImage) return kPictureBelow;
    return label == _creator ? 4 : kLineGap;
}

- (CGSize)sgr_sizeOf:(UILabel *)label width:(CGFloat)text {
    if (label != _title || !_titleImage) return [label sizeThatFits:CGSizeMake(text, CGFLOAT_MAX)];
    CGSize image = _titleImage.size;
    if (image.width <= 0 || image.height <= 0) return CGSizeZero;
    CGFloat wanted = MIN(_titleImageScale, self.titleImageMostScale);
    CGFloat scale = MIN(text * MIN(1, kLogoWidthShare * wanted) / image.width, _titleImageMaxHeight * wanted / image.height);
    return CGSizeMake(round(image.width * scale), round(image.height * scale));
}

- (BOOL)showTitle:(NSString *)title creator:(NSString *)creator length:(NSString *)length about:(NSString *)about {
    BOOL changed = NO;
    changed |= setText(_title, title);
    changed |= setText(_creator, creator);
    changed |= setText(_length, length);
    changed |= [self sgr_showAbout:about];
    if (changed) {
        _measuredWidth = -1;
        [self setNeedsLayout];
    }
    return changed;
}

// Spotify's own control stays concealed where it is and only fires.
- (void)showCreatorLink:(UIView *)control {
    _creatorLink = control;
    BOOL live = control != nil;
    if (_creator.userInteractionEnabled == live) return;
    _creator.userInteractionEnabled = live;
    _creator.accessibilityTraits = live ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
    if (!live || _creator.gestureRecognizers.count) return;
    [_creator addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sgr_creatorTapped)]];
}

- (void)sgr_creatorTapped {
    SGRActivate(_creatorLink);
}

- (void)showCreatorPicture:(UIImageView *)source {
    if (source != _pictureSource) {
        _pictureSource = source;
        __weak SGRHeaderInfo *weakSelf = self;
        if (source) SGRObserveImage(source, NULL, ^(UIImageView *view) {
            SGRHeaderInfo *info = weakSelf;
            if (info && view == info->_pictureSource) [info sgr_takePicture:view.image];
        });
    }
    [self sgr_takePicture:source.image];
}

// The picture fades in where it lands with the page on screen; the name makes room for it in the same move.
- (void)sgr_takePicture:(UIImage *)image {
    if (image == _picture.image) return;
    BOOL appears = image && !_picture.image;
    _picture.image = image;
    _picture.hidden = image == nil;
    [self setNeedsLayout];
    if (!appears || !self.window) return;
    _picture.alpha = 0;
    SGRAnimate(SGRMotionFade, ^{ self->_picture.alpha = 1; }, nil);
    SGRAnimateLayout(self, ^{ [self layoutIfNeeded]; }, nil);
}

// The creator line takes a touch only where its text and its picture are; everything else of the view is the
// page's. The label is laid out at the text's own width (-layoutSubviews).
- (UIView *)sgr_creatorHit:(CGPoint)point {
    if (!_creator.userInteractionEnabled || _creator.hidden) return nil;
    CGRect line = _picture.hidden ? _creator.frame : CGRectUnion(_creator.frame, _picture.frame);
    return CGRectContainsPoint(CGRectInset(line, -8, -6), point) ? _creator : nil;
}

// The name's own width, or the picture, where a long press is the title menu's; the rest is the page's.
- (UIView *)sgr_nameHit:(CGPoint)point {
    if (!_titleMenu) return nil;
    CGRect name = _logo.frame;
    if (!_titleImage) {
        CGFloat width = MIN(_title.bounds.size.width, ceil([_title sizeThatFits:_title.bounds.size].width));
        name = CGRectMake(CGRectGetMinX(_title.frame) + [self sgr_startOf:width in:_title.bounds.size.width], _title.frame.origin.y, width, _title.bounds.size.height);
    }
    return CGRectContainsPoint(CGRectInset(name, -8, -6), point) ? self : nil;
}

- (void)setTitleMenu:(UIMenu *(^)(void))menu {
    if (menu && !_titleMenu) [self addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
    _titleMenu = [menu copy];
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    if (![self sgr_nameHit:location]) return nil;
    UIMenu *menu = _titleMenu();
    if (!menu) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) { return menu; }];
}

// Only the name or the picture lifts, not the whole block with its buttons.
- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)interaction previewForHighlightingMenuWithConfiguration:(UIContextMenuConfiguration *)configuration {
    UIPreviewParameters *parameters = [UIPreviewParameters new];
    parameters.backgroundColor = UIColor.clearColor;
    return [[UITargetedPreview alloc] initWithView:self.titleView parameters:parameters];
}

- (void)showShuffle:(UIView *)shuffle play:(UIView *)play trailing:(UIView *)trailing
   trailingFallback:(UIImage *)trailingFallback playColor:(UIColor *)playColor {
    if (_leadingControls && !_leadingControls.hidden) {
        _leadingControls.hidden = YES;
        [_download removeFromSuperview];
        _artistDownload.action = nil;
        [self addSubview:_shuffle];
        [self addSubview:_trailing];
        [self setNeedsLayout];
    }
    [self sgr_showShuffle:shuffle play:play trailing:trailing trailingFallback:trailingFallback playColor:playColor];
}

- (void)showShuffle:(UIView *)shuffle play:(UIView *)play add:(UIView *)add
           download:(UIControl *)download playColor:(UIColor *)playColor {
    [self sgr_prepareLeadingControls];
    _artistDownload.hidden = YES;
    _download.hidden = NO;
    [_download feedFrom:download];
    [self sgr_showShuffle:shuffle play:play trailing:add
         trailingFallback:[UIImage systemImageNamed:@"plus"] playColor:playColor];
}

- (void)sgr_prepareLeadingControls {
    if (!_leadingControls) {
        _leadingControls = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _leadingControls.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        _leadingControls.showsHorizontalScrollIndicator = NO;
        _leadingControls.directionalLockEnabled = YES;
        _leadingControls.delaysContentTouches = NO;
        _leadingControls.hidden = YES;
        [self insertSubview:_leadingControls belowSubview:_play];
        _download = [[SGRMirrorButton alloc] initWithFrame:CGRectZero];
        _download.flat = YES;
        _download.fallbackGlyph = [UIImage systemImageNamed:@"arrow.down"];
        _download.accessibilityIdentifier = @"Vitrine.Header.Download";
    }
    if (_leadingControls.hidden) {
        _leadingControls.hidden = NO;
        _leadingControls.contentOffset = CGPointZero;
        [_leadingControls addSubview:_shuffle];
        [_leadingControls addSubview:_download];
        [_leadingControls addSubview:_trailing];
        [self setNeedsLayout];
    }

}

- (void)sgr_showShuffle:(UIView *)shuffle play:(UIView *)play trailing:(UIView *)trailing
       trailingFallback:(UIImage *)trailingFallback playColor:(UIColor *)playColor {
    _trailing.fallbackGlyph = trailingFallback;
    // Back to the shuffle glyph when the page gives none: a header reused after a show must not keep its gear.
    UIImage *leading = self.leadingFallback ?: _shuffleGlyph;
    if (_shuffle.fallbackGlyph != leading) _shuffle.fallbackGlyph = leading;
    if (_trailing.readState != self.trailingState) {
        _trailing.readState = self.trailingState;
        _trailing.stateOffSymbol = self.trailingOffSymbol;
        _trailing.stateOnSymbol = self.trailingOnSymbol;
    }
    if (shuffle) [_shuffle feedFrom:shuffle];
    if (play) {
        if (playColor) _play.contentColor = playColor;
        [_play feedFrom:play];
    }
    // Another of Spotify's buttons in the trailing place (save becoming download once the playlist is saved) is
    // a crossfade, a change of what the button is rather than a move.
    if (trailing && _trailing.source && trailing != _trailing.source && !_trailing.hidden && self.window) {
        [UIView transitionWithView:_trailing duration:SGRCrossfade options:UIViewAnimationOptionTransitionCrossDissolve
                        animations:^{ [self->_trailing feedFrom:trailing]; } completion:nil];
    }
    else if (trailing) [_trailing feedFrom:trailing];

    BOOL changed = NO;
    NSArray<UIView *> *buttons = @[_shuffle, _play, _trailing];
    NSArray<NSNumber *> *shown = @[@(shuffle != nil), @(play != nil), @(trailing != nil)];
    for (NSUInteger i = 0; i < buttons.count; i++) {
        BOOL hide = !shown[i].boolValue;
        if (buttons[i].hidden != hide) {
            buttons[i].hidden = hide;
            changed = YES;
        }
    }
    if (changed) [self setNeedsLayout];
}

- (void)showInfoPlay:(UIView *)play trailing:(UIView *)trailing
    trailingFallback:(UIImage *)trailingFallback playColor:(UIColor *)playColor {
    [self showShuffle:nil play:nil trailing:trailing trailingFallback:trailingFallback playColor:playColor];
    if (!_roundPlay) {
        _roundPlay = [[SGRRoundPlay alloc] initWithFrame:CGRectZero];
        _info = [[SGRInfoButton alloc] initWithSymbol:@"info" label:@"About"];
        [self addSubview:_info];
        [self addSubview:_roundPlay];
        _measuredWidth = -1;
        [self setNeedsLayout];
    }
    _info.action = self.infoAction;
    // Read when Spotify's button arrives, which is after the header's first passes and is when the page can name
    // its artist; after that the page says when the player's state changed.
    if (_roundPlay.source != play) {
        _roundPlay.source = play;
        [self playingStateChanged];
    }
    if (playColor) _roundPlay.glyphColor = playColor;
    BOOL hide = play == nil;
    if (_roundPlay.hidden != hide) {
        _roundPlay.hidden = hide;
        [self setNeedsLayout];
    }
}
- (void)playingStateChanged {
    [_roundPlay showPlaying:self.playing ? self.playing() : NO];
}

- (void)showArtistInfoPlay:(UIView *)play trailing:(UIView *)trailing
           downloadAction:(void (^)(void))action playColor:(UIColor *)playColor {
    [self showInfoPlay:play trailing:trailing trailingFallback:nil playColor:playColor];
    if (action && !_artistDownload) {
        _artistDownload = [[SGRInfoButton alloc] initWithSymbol:@"arrow.down" label:@"Download"];
        _artistDownload.accessibilityIdentifier = @"Vitrine.Artist.Download";
    }
    BOOL changed = action && _artistDownload.superview != self;
    if (changed) [self addSubview:_artistDownload];
    changed |= _artistDownload && _artistDownload.hidden != (action == nil);
    _artistDownload.action = action;
    _artistDownload.hidden = action == nil;
    if (changed) [self setNeedsLayout];
}
- (void)sgr_layoutSeparateControlsAtY:(CGFloat)y width:(CGFloat)width {
    CGFloat side = SGRActionHeight, inset = [self sgr_sideIn:width];
    NSMutableArray<UIView *> *shown = [NSMutableArray array];
    for (UIView *button in @[_shuffle, _download, _trailing]) if (!button.hidden) [shown addObject:button];
    CGFloat controlsWidth = MAX(0, shown.count * (side + kRowSpacing) - kRowSpacing);
    CGFloat rowWidth = MAX(0, width - 2 * inset);
    CGFloat playWidth = MIN(MAX(kPlayWidth, [_play sgr_width]), MAX(0, rowWidth - side - kRowSpacing));
    // As much of its extra width as the row lacks goes, before a button would.
    if (_fillsRow) playWidth = MAX(MIN(playWidth, rowWidth - controlsWidth - kRowSpacing), MIN(playWidth, [_play sgr_width]));
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    // Beside the cover Play follows the others rather than standing at the far end of the page.
    CGFloat from = inset;
    if (_leading && !_fillsRow) {
        rowWidth = MIN(rowWidth, controlsWidth + kRowSpacing + playWidth);
        from = [self sgr_startOf:rowWidth in:width];
    }
    _play.frame = CGRectMake(rtl ? from : from + rowWidth - playWidth, y, playWidth, side);
    CGFloat leadingWidth = MAX(0, rowWidth - playWidth - kRowSpacing);
    // Shuffle at the leading edge, so the right one in a right-to-left row.
    for (NSUInteger i = 0; i < shown.count; i++) {
        CGFloat x = i * (side + kRowSpacing);
        shown[i].frame = CGRectMake(rtl ? controlsWidth - side - x : x, 0, side, side);
    }
    CGFloat groupWidth = MIN(controlsWidth, leadingWidth);
    _leadingControls.frame = CGRectMake(rtl ? from + rowWidth - groupWidth : from, y, groupWidth, side);
    _leadingControls.contentSize = CGSizeMake(controlsWidth, side);
    _leadingControls.scrollEnabled = controlsWidth > leadingWidth;
    CGFloat offset = MIN(MAX(0, _leadingControls.contentOffset.x), MAX(0, controlsWidth - leadingWidth));
    if (offset != _leadingControls.contentOffset.x && !_leadingControls.dragging) {
        _leadingControls.contentOffset = CGPointMake(offset, 0);
    }
}

- (void)setPinnedTop:(CGFloat)top {
    if (_pinnedTop == top) return;
    _pinnedTop = top;
    [self setNeedsLayout];
}

- (void)setLeading:(BOOL)leading {
    if (_leading == leading) return;
    _leading = leading;
    _title.textAlignment = _length.textAlignment = leading ? NSTextAlignmentNatural : NSTextAlignmentCenter;
    _measuredWidth = -1;
    [self setNeedsLayout];
}

- (void)setFillsRow:(BOOL)fills {
    if (_fillsRow == fills) return;
    _fillsRow = fills;
    [self setNeedsLayout];
}

- (CGFloat)sgr_sideIn:(CGFloat)width {
    return _leading ? 0 : sideOf(width);
}

// Where the row's Play starts in a leading row, `first` before it and `size` what the row has from Play on.
- (CGFloat)sgr_rowStart:(UIView *)first size:(CGFloat)size in:(CGFloat)width {
    CGFloat before = first.hidden ? 0 : SGRActionHeight + kRowSpacing;
    return [self sgr_startOf:before + size in:width] + before;
}

// Where something `size` wide starts in `width`: in its middle, or at its leading edge.
- (CGFloat)sgr_startOf:(CGFloat)size in:(CGFloat)width {
    if (!_leading) return round((width - size) / 2);
    return self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? width - size : 0;
}

- (void)trailingStateChanged {
    if (_trailing.source) [_trailing feedFrom:_trailing.source];
}

- (CGFloat)contentHeightForWidth:(CGFloat)width {
    if (width == _measuredWidth) return _measuredHeight;
    CGFloat text = MAX(0, width - 2 * [self sgr_sideIn:width]), height = 0;
    UILabel *previous = nil;
    for (UILabel *label in @[_title, _creator, _length]) {
        if (label.hidden) continue;
        if (previous) height += [self sgr_gapAfter:previous];
        height += ceil([self sgr_sizeOf:label width:text].height);
        previous = label;
    }
    if (previous) height += kRowAbove;
    height += _roundPlay ? kRoundPlay : SGRActionHeight;
    _measuredAbout = !_aboutText.length ? 0 : kAboutAbove + ceil([_about sizeThatFits:CGSizeMake(text, CGFLOAT_MAX)].height);
    if (_underRow) _measuredAbout += [self sgr_underRowIn:text] + (_aboutText.length ? kUnderRowGap - kAboutAbove : -kUnderRowSinks);
    height += _measuredAbout;
    _measuredWidth = width;
    _measuredHeight = height;
    return height;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, edge = [self sgr_sideIn:width], text = MAX(0, width - 2 * edge);
    CGFloat content = [self contentHeightForWidth:width], needed = content - _measuredAbout;
    _about.hidden = !_aboutText.length || (_leading && !_about.numberOfLines && content + SGRHeaderInfoBottom > self.bounds.size.height);
    CGFloat under = [self sgr_underRowIn:text];
    if (_about.hidden) content = needed + (_underRow ? under - kUnderRowSinks : 0);
    // Beside a cover the header has a height of its own, and the row comes first.
    if (_underRow) _underRow.hidden = _leading && content + SGRHeaderInfoBottom > self.bounds.size.height;
    if (_underRow.hidden) content = needed;
    // Pinned or not, the rest of the content stays where it is as the description's room comes.
    CGFloat top = self.pinnedTop, height = self.bounds.size.height - (top > 0 ? _aboutRoom : 0);
    CGFloat y = round(height - SGRHeaderInfoBottom - (top > 0 ? needed : content));
    // A picture too tall to start where the name does rises over it, and the lines under it stay where the name has them.
    if (top > 0 && top + needed > height && _titleImage && !_title.hidden) {
        top += ceil([_title sizeThatFits:CGSizeMake(text, CGFLOAT_MAX)].height) + kLineGap
             - ceil([self sgr_sizeOf:_title width:text].height) - kPictureBelow;
    }
    if (top > 0 && top + needed <= height) y = round(top);
    // No name, no picture: it belongs to the line.
    _picture.hidden = !_picture.image || _creator.hidden;

    UILabel *previous = nil;
    for (UILabel *label in @[_title, _creator, _length]) {
        if (label.hidden) continue;
        if (previous) y += [self sgr_gapAfter:previous];
        CGSize size = [self sgr_sizeOf:label width:text];
        CGFloat height = ceil(size.height);
        label.frame = CGRectMake(edge, y, text, height);
        // The name at its own width, so a tap beside it is the page's (-sgr_creatorHit:), and before it the
        // picture, a line high so the line keeps its height, the two centered together. The picture leads, so it
        // is on the right in a right-to-left language.
        if (label == _creator) {
            CGFloat picture = _picture.hidden ? 0 : height + kPictureGap;
            CGFloat named = MIN(ceil(size.width), MAX(0, text - picture));
            CGFloat x = [self sgr_startOf:picture + named in:width];
            BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
            _picture.frame = CGRectMake(rtl ? x + named + kPictureGap : x, y, height, height);
            _picture.layer.cornerRadius = height / 2;
            label.frame = CGRectMake(rtl ? x : x + picture, y, named, height);
        }
        if (label == _title && _titleImage) {
            CGFloat aside = _leading ? 0 : round(_titleImagePlace * MAX(0, text - size.width) / 2);
            _logo.frame = CGRectMake([self sgr_startOf:size.width in:width] + aside, y, size.width, height);
            _logo.accessibilityLabel = _title.text;
        }
        y += height;
        previous = label;
    }
    if (previous) y += kRowAbove;

    CGFloat side = SGRActionHeight;
    if (_roundPlay) {
        BOOL hasDownload = _artistDownload && !_artistDownload.hidden && _artistDownload.superview == self;
        CGFloat discX = round((width - kRoundPlay - (hasDownload ? side + kRowSpacing : 0)) / 2);
        if (_leading) discX = [self sgr_rowStart:_info size:kRoundPlay + (side + kRowSpacing) * (!_trailing.hidden + hasDownload) in:width];
        CGRect disc = CGRectMake(discX, y, kRoundPlay, kRoundPlay);
        CGFloat inset = (kRoundPlay - side) / 2;
        _roundPlay.frame = disc;
        _info.frame = CGRectMake(CGRectGetMinX(disc) - kRowSpacing - side, y + inset, side, side);
        _trailing.frame = CGRectMake(CGRectGetMaxX(disc) + kRowSpacing, y + inset, side, side);
        CGFloat beside = _trailing.hidden ? CGRectGetMaxX(disc) : CGRectGetMaxX(_trailing.frame);
        if (hasDownload) _artistDownload.frame = CGRectMake(beside + kRowSpacing, y + inset, side, side);
        y += kRoundPlay;
    } else {
    if (_leadingControls && !_leadingControls.hidden) {
        [self sgr_layoutSeparateControlsAtY:y width:width];
    } else {
        // Center Play while there is only one action besides Shuffle.
        CGFloat playWidth = MIN(MAX(kPlayWidth, [_play sgr_width]), MAX(0, width - 2 * (kSide + side + kRowSpacing)));
        CGFloat playX = _leading ? [self sgr_rowStart:_shuffle size:playWidth + (_trailing.hidden ? 0 : side + kRowSpacing) in:width]
                                 : round((width - playWidth) / 2);
        CGRect play = CGRectMake(playX, y, playWidth, side);
        _play.frame = play;
        _shuffle.frame = CGRectMake(CGRectGetMinX(play) - kRowSpacing - side, y, side, side);
        _trailing.frame = CGRectMake(CGRectGetMaxX(play) + kRowSpacing, y, side, side);
        if (_fillsRow) {
            BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
            CGFloat next = _shuffle.hidden ? 0 : side + kRowSpacing;
            _play.frame = CGRectMake(rtl ? 0 : width - playWidth, y, playWidth, side);
            _shuffle.frame = CGRectMake(rtl ? width - side : 0, y, side, side);
            _trailing.frame = CGRectMake(rtl ? width - side - next : next, y, side, side);
        }
    }
    y += side;
    }

    if (_underRow && !_underRow.hidden) {
        _underRow.frame = CGRectMake(edge, y, text, under);
        y += under + kUnderRowGap - kAboutAbove;
    }
    if (!_about.hidden) {
        y += kAboutAbove;
        _about.frame = CGRectMake(edge, y, text, ceil([_about sizeThatFits:CGSizeMake(text, CGFLOAT_MAX)].height));
    }
}

@end
