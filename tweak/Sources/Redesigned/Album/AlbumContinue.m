// The line under the header's buttons that goes on with an album left part way (Shared/Player/SGAlbumPlaces.h). It is
// decided as the page opens, so it never comes in late. It fades out when the album plays, by it or by Play, and
// keeps its room until the page closes: the songs do not move under the finger.
#import <CoreText/CoreText.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGAlbumPlaces.h"
#import "Album.h"

@interface SGRAlbumContinue : UIControl <SGPlayerStateObserver>
@end

@implementation SGRAlbumContinue {
    SGPlace *_place;
    UILabel *_label;
}

- (instancetype)initWithPlace:(SGPlace *)place {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _place = place;
    _label = [UILabel new];
    _label.lineBreakMode = NSLineBreakByTruncatingMiddle;   // the time at its end stays
    [self addSubview:_label];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = [NSString stringWithFormat:SGL(@"Continue %@"), SGPlaceSpoken(place)];
    self.accessibilityIdentifier = @"Vitrine.Album.Continue";
    [self addTarget:self action:@selector(sgr_tapped) forControlEvents:UIControlEventTouchUpInside];
    [self sgr_draw];
    SGAddPlayerStateObserver(self);
    return self;
}

- (void)sgr_draw {
    UIFont *plain = SGRFont(UIFontTextStyleFootnote, UIFontWeightSemibold, UIContentSizeCategoryExtraLarge);
    UIFont *font = [UIFont fontWithDescriptor:[plain.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorFeatureSettingsAttribute:
        @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType), UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}]}] size:0];
    NSTextAttachment *symbol = [NSTextAttachment new];
    symbol.image = [[UIImage systemImageNamed:@"play.circle" withConfiguration:[UIImageSymbolConfiguration configurationWithFont:font]]
        imageWithTintColor:SGRPrimary() renderingMode:UIImageRenderingModeAlwaysOriginal];
    NSMutableAttributedString *text = [[NSAttributedString attributedStringWithAttachment:symbol] mutableCopy];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\u2002" stringByAppendingFormat:SGL(@"Continue %@"), SGPlaceLine(_place)]]];
    [text addAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: SGRPrimary()} range:NSMakeRange(0, text.length)];
    _label.attributedText = text;
    _label.lineBreakMode = NSLineBreakByTruncatingMiddle;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self sgr_draw];
}

// A finger's height, more for larger text.
- (CGSize)sizeThatFits:(CGSize)size {
    return CGSizeMake(size.width, MAX(44, ceil([_label sizeThatFits:CGSizeMake(size.width, CGFLOAT_MAX)].height) + 16));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    CGFloat width = MIN(size.width, ceil([_label sizeThatFits:size].width)), x = round((size.width - width) / 2);
    if ([self.superview isKindOfClass:SGRHeaderInfo.class] && ((SGRHeaderInfo *)self.superview).leading)
        x = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? size.width - width : 0;
    _label.frame = CGRectMake(x, 0, width, size.height);
}

// The words, not the empty room beside them, which is the page's.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(_label.frame, -12, 0), point);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (self.userInteractionEnabled) _label.alpha = highlighted ? 0.5 : 1;
}

- (void)sgr_tapped { SGContinueAlbum(_place); }

// VoiceOver taps the middle of the row, where the words may not be.
- (BOOL)accessibilityActivate {
    [self sgr_tapped];
    return YES;
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!self.userInteractionEnabled || ![SGURIString(state.contextURI) isEqualToString:_place.context]) return;
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = NO;
    // The label, as the header fades its lines by their own alpha (SGRHeaderInfo's -fadeUnderBarOf:).
    SGRAnimate(SGRMotionFade, ^{ self->_label.alpha = 0; }, nil);
}

@end

void SGRAlbumOfferContinue(SGRHeaderInfo *info, NSString *albumURI) {
    static char kAskedKey;
    if ([objc_getAssociatedObject(info, &kAskedKey) isEqualToString:albumURI]) return;
    objc_setAssociatedObject(info, &kAskedKey, albumURI, OBJC_ASSOCIATION_COPY_NONATOMIC);
    SGPlace *place = SGAlbumPlace(albumURI);
    info.underRow = place ? [[SGRAlbumContinue alloc] initWithPlace:place] : nil;
}
