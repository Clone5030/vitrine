// The Live Activity page (App/ModSettings.x links it from the root, under either look): the preview at its top
// (SGLiveActivityPreview.m), then the switch, the view and the card's options, which the tick reads, so they
// apply at once to a card that is showing.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "LiveActivity.h"
#import "SGLiveActivityPreview.h"

static NSArray<NSString *> *viewNames(void) {
    return @[@"Lyrics", @"Queue", @"Control menu"];
}

@interface SGLiveActivityPage : SGModPage
@property (nonatomic, strong) SGLiveActivityPreview *preview;
@end

@implementation SGLiveActivityPage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.preview = [SGLiveActivityPreview new];
    [self leadWithPreview:self.preview below:nil];
    // Back from iOS Settings, where offRow leads.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshVisibility) name:UIApplicationDidBecomeActiveNotification object:nil];
}

// Back from Shows' list, the preview reads it again.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.preview reload];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.preview.running = YES;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.preview.running = NO;
}

@end

// A menu row of `names` stored under `key`, which shows the preview the new choice.
static SGModRow *menuRow(NSString *title, NSString *key, NSArray<NSString *> *names, NSInteger fallback, void (^refresh)(NSString *key)) {
    return SGMenuRow(title, names, ^NSString *{
        NSInteger index = SGInt(key, fallback);
        return names[(NSUInteger)(index >= 0 && index < (NSInteger)names.count ? index : fallback)];
    }, ^(NSInteger index) {
        SGSetInt(key, index);
        refresh(key);
    });
}

BOOL SGLiveActivityAllowedByInstall(void) {
    return [[NSBundle.mainBundle objectForInfoDictionaryKey:@"NSSupportsLiveActivities"] boolValue];
}

static SGModRow *missingRow(void) {
    SGModRow *row = SGWarningRow(@"Missing from this install", @"Tap for why", ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Live Activity is missing")
            message:SGL(@"iOS shows a Live Activity only for an app that says it has one, and only Vitrine's IPA build writes that into Spotify. This Spotify was put together another way, such as with Vitrine's .deb injected by hand, so iOS turns the card down. Build the IPA with Vitrine to get it.")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
    row.visible = ^BOOL { return !SGLiveActivityAllowedByInstall(); };
    return row;
}

static SGModRow *offRow(void) {
    SGModRow *row = SGWarningRow(@"Turned off in iOS Settings", @"Tap to turn it on in Settings", ^{
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
    });
    row.visible = ^BOOL { return SGLiveActivityAllowedByInstall() && SGLiveActivityOffInSettings(); };
    return row;
}

UIViewController *SGLiveActivitySettingsPage(void) {
    __block __weak SGLiveActivityPage *weakPage;
    void (^refresh)(NSString *) = ^(NSString *key) {
        SGLiveActivityPreview *preview = weakPage.preview;
        [preview reload];
        [weakPage ringInPreview:^UIView *{ return [preview partFor:key]; }];
    };

    SGModRow *on = SGOptionRow(@"Live Activity", nil, SGKeyLiveActivity);
    on.changed = ^(BOOL value) { SGSetLiveActivityEnabled(value); };
    SGModRow *view = SGPickRow(@"Shows", nil, SGKeyLiveActivityView, viewNames(), SGLiveActivityLyrics);
    SGModRow *without = menuRow(@"Without lyrics", SGKeyLiveActivityWithoutLyrics, @[@"Note", @"Track"], SGLiveActivityWithoutLyricsNote, refresh);
    SGModRow *alignment = menuRow(@"Alignment", SGKeyLiveActivityAlignment, @[@"Left", @"Center"], SGLiveActivityAlignCenter, refresh);
    SGModRow *translation = SGOptionRow(@"Translations", @"Under the line, when the lyrics have one", SGKeyLiveActivityTranslation);
    translation.changed = ^(BOOL on) { refresh(SGKeyLiveActivityTranslation); };
    SGModRow *size = SGPickRow(@"Text size", nil, SGKeyLiveActivityTextSize, @[@"Small", @"Medium", @"Large"], SGLiveActivityTextMedium);
    size.chosen = ^(NSInteger index) { refresh(SGKeyLiveActivityTextSize); };
    for (SGModRow *row in @[without, alignment, translation, size]) row.visible = ^BOOL { return SGInt(SGKeyLiveActivityView, SGLiveActivityLyrics) == SGLiveActivityLyrics; };
    SGModRow *artwork = SGSwitchRow(@"Artwork", @"The cover beside the track's name and in the Dynamic Island", SGKeyLiveActivityArtwork);
    artwork.changed = ^(BOOL on) { refresh(SGKeyLiveActivityArtwork); };
    SGModRow *colors = menuRow(@"Colors", SGKeyLiveActivityColors, @[@"Spotify", @"Artwork", @"Plain"], SGLiveActivityColorsSpotify, refresh);
    colors.info = @"Spotify puts the cover's color behind Spotify's green, Artwork takes the green from the cover too, and Plain is white on the lock screen's own background.";
    SGModRow *progress = SGSwitchRow(@"Progress bar", nil, SGKeyLiveActivityProgressBar);
    progress.changed = ^(BOOL on) { refresh(SGKeyLiveActivityProgressBar); };
    for (SGModRow *row in @[view, without, alignment, translation, size, artwork, colors, progress]) row.waitsOn = SGKeyLiveActivity;
    SGLiveActivityPage *page = [[SGLiveActivityPage alloc] initWithTitle:@"Live Activity" intro:nil sections:@[
        SGSection(nil, @[missingRow(), offRow(), on, view, without, alignment, translation, size]),
        SGNotedSection(@"Card", @[artwork, colors, progress],
                       @"Also shows on Apple Watch (iOS 18) and in CarPlay (iOS 26)."),
    ] footer:nil];
    weakPage = page;
    return page;
}
