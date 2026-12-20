#import <UIKit/UIKit.h>

void SGRSearchDockInstall(void);

// A reversible hint across both pull-to-search entry points. The old 8x
// ramp reached full opacity after only five points of additional travel.
static inline CGFloat SGRSearchPullHintAlpha(CGFloat progress) {
    CGFloat t = MIN(1, MAX(0, progress / 0.65));
    return t*t*(3-2*t);
}

void SGRStyleSearchPullHint(UIView *hint, const void *paneKey, const void *dimKey);
void SGRLayoutSearchPullHint(UIView *hint, UIImageView *glyph, UILabel *label, CGRect frame, BOOL expanded,
                             const void *paneKey, const void *dimKey);

@interface SGRSearchDock : UIView
+ (instancetype)showField:(UITextField *)field close:(void (^)(void))close;
+ (instancetype)showField:(UITextField *)field close:(void (^)(void))close fromPreview:(UIView *)preview;
+ (instancetype)showField:(UITextField *)field close:(void (^)(void))close fromPreview:(UIView *)preview
                  handoff:(void (^)(void))handoff;
// Persistent local results pages share the tab bar search parking geometry.
- (void)enablePlaylistKeyboardParkingForPage:(UIView *)page;
- (void)enableSettingsKeyboardParkingForPage:(UIView *)page restoring:(BOOL)restoring;
- (void)enableLibraryKeyboardParkingForPage:(UIView *)page restoring:(BOOL)restoring;
// Local result pages can update their native viewport when the dock moves.
@property(nonatomic, copy) void (^geometryChanged)(void);
@property(nonatomic, readonly, getter=isKeyboardParked) BOOL keyboardParked;
- (void)restoreField;
- (void)restoreFieldVertically;
- (CGFloat)bottomClearanceForView:(UIView *)view;
@end
