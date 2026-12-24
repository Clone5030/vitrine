// What the Logos files hold for the page: the accent colors as Accent.x and SGRAccent.x read them, and the
// font choice as Fonts.x reads it.
#import "Shared/Player/SGLastTrack.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Native/Appearance/Appearance.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRGlassLook.h"
#import "Shared/Fonts/Fonts.h"

static NSInteger valid(NSInteger rgb) {
    return rgb >= 0 && rgb <= 0xFFFFFF ? rgb : -1;
}

NSInteger SGAccentRGB(void) { NSInteger rgb = valid(SGInt(SGKeyAccent, -1)); return rgb < 0 ? SGSpotifyGreen : rgb; }
UIColor *SGRAccentColor(void) { NSInteger rgb = valid(SGInt(SGRKeyAccent, SGRDefaultAccent)); return rgb < 0 ? nil : SGColorRGB(rgb); }
NSInteger SGRAccentRGB(void) { NSInteger rgb = valid(SGInt(SGRKeyAccent, SGRDefaultAccent)); return rgb < 0 ? SGSpotifyGreen : rgb; }

// SGRGlassLook.x's read of the stored style.
NSInteger SGRGlassStyle(void) { return SGInt(SGRKeyGlassStyle, 0) == 1 ? 1 : 0; }

SGAppFont SGAppFontChosen(void) {
    NSInteger font = SGInt(SGKeyAppFont, SGAppFontSpotify);
    return font >= SGAppFontSpotify && font <= SGAppFontSpotifyMix ? font : SGAppFontSpotify;
}

NSArray<NSString *> *SGAppFontNames(void) {
    return @[@"Default", @"San Francisco", @"SF Rounded", @"New York", @"SF Mono"];
}

NSArray<NSString *> *SGAppFontFamilies(void) {
    return @[@"Avenir Next", @"Georgia"];
}

// Theme/LookPictures.m: the App look row, whose pictures the harness does not draw.
SGModRow *SGRLookRow(void) { return [SGModRow new]; }

// What the Font card's preview reads of the player and the play log: nothing played, so it draws its made-up songs.
SGShownTrack *SGShownTrackNow(void) { return nil; }
void SGShownTrackArtwork(SGShownTrack *track, void (^done)(UIImage *image)) { done(nil); }
UIImage *SGPlaceholderArtwork(UIColor *tint) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(48, 48)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [tint setFill];
        UIRectFill(context.format.bounds);
    }];
}
SGPlayLog *sg_harnessLog;   // main.m's `gone` fills it
SGPlayLog *SGListeningLog(void) { return sg_harnessLog; }
SPTPlayerState *SGPlayerState(void) { return nil; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {}
BOOL SGRIsBarCompact(UIWindow *window) { return NO; }
BOOL SGRBarSlim(UIWindow *window) { return YES; }
