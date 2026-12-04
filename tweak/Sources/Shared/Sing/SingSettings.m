// The Sing page (Sing on Mod Settings' main page, and Lyrics > Karaoke), under either look: the card at its top
// (SGSingCard.m: the song, what Sing is doing, the vocals and the rest traced live, play and pause), Sing's switch,
// which turns the mic on and off at once, Ignore heat warnings, the lead/backing model's rows, spatial voice's page
// (its preview, SGSpatialPreview.m, and its switch), and the debug report under Advanced. While the page is on screen with Spotify in front, the card's reads of its lines keep Sing separating
// the playing song even at As sung, where it otherwise rests (SGSingReadLevels), so what the card shows is live; popped, covered or in the background, the page no longer counts.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGSingEngine.h"
#import "Sing.h"
#import "SGSingKaraoke.h"
#import <sys/utsname.h>

UIView *SGSingCardView(void);   // SGSingCard.m

static void tell(NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

static void ask(NSString *title, NSString *message, NSString *action, BOOL destructive, void (^then)(void)) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:action style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { then(); }]];
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

static NSString *bytes(long long count) {
    return [NSByteCountFormatter stringFromByteCount:count countStyle:NSByteCountFormatterCountStyleFile];
}

// Spatial voice's page, under Sing's: the preview at its top and the switch.
@interface SGSpatialVoicePage : SGModPage
@property (nonatomic, readonly) SGSpatialPreview *preview;
@end

@implementation SGSpatialVoicePage

- (void)viewDidLoad {
    [super viewDidLoad];
    _preview = [[SGSpatialPreview alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 0)];
    self.tableView.tableHeaderView = _preview;
}

// Its caption follows Dynamic Type and what the preview is doing, so the header is sized to it, and handed back
// only when that size changes (SGFitNote's way: the table lays out again on every handing back).
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    UITableView *table = self.tableView;
    CGSize size = [_preview sizeThatFits:CGSizeMake(table.bounds.size.width, 0)];
    if (CGSizeEqualToSize(_preview.bounds.size, size)) return;
    _preview.frame = (CGRect){_preview.frame.origin, size};
    table.tableHeaderView = _preview;
}

@end

UIViewController *SGSpatialVoiceSettingsPage(void) {
    SGModRow *spatial = SGOptionRow(@"Spatial voice", nil, SGKeySingSpatial);
    __block __weak SGSpatialVoicePage *page;
    spatial.changed = ^(BOOL on) {
        SGSetSingSpatial(on);
        [page.preview refresh];
    };
    SGSpatialVoicePage *made = [[SGSpatialVoicePage alloc] initWithTitle:@"Spatial voice" intro:nil sections:@[
        SGNotedSection(nil, @[spatial],
                       @"The singer's voice keeps its place in front of you as you turn your head, while the rest of the song turns with "
                       @"you; stay turned, and it comes round in front again. It follows your head through headphones that "
                       @"track it: AirPods Pro, AirPods 3 or later, AirPods Max, and asks for Motion & Fitness the first time. "
                       @"While iOS's own Spatialize Stereo is on, which already holds the whole song in place, the voice is left to it."),
        SGNotedSection(@"Sound", @[
            SGSliderRow(@"Distance", nil, 1, 6.5, 0.5, ^double { return SGSingSpatialDistance(); }, ^(double value) {
                SGSetSingSpatialSound(value, SGSingSpatialRoom(), SGSingSpatialFront(), SGSingSpatialWidth());
            }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.1f m", value]; }),
            SGSliderRow(@"Room", nil, 0, 100, 5, ^double { return SGSingSpatialRoom(); }, ^(double value) {
                SGSetSingSpatialSound(SGSingSpatialDistance(), value, SGSingSpatialFront(), SGSingSpatialWidth());
            }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; }),
            SGSliderRow(@"Back in front", nil, 5, 60, 1, ^double { return SGSingSpatialFront(); }, ^(double value) {
                SGSetSingSpatialSound(SGSingSpatialDistance(), SGSingSpatialRoom(), value, SGSingSpatialWidth());
            }, ^NSString *(double value) { return [NSString stringWithFormat:@"After %.0f s", value]; }),
            SGSliderRow(@"Instruments width", nil, 0, 200, 5, ^double { return SGSingSpatialWidth(); }, ^(double value) {
                SGSetSingSpatialSound(SGSingSpatialDistance(), SGSingSpatialRoom(), SGSingSpatialFront(), value);
            }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; }),
        ], @"How far ahead the voice sings, and how much of the room you hear around it: farther, the voice is quieter and "
           @"more of it is the room. Back in front is how long a head that stays turned takes to bring the voice ahead again. "
           @"Instruments width spreads the rest of the song wider than the recording, or narrows it below 100%."),
    ] footer:nil];
    page = made;
    return made;
}

// The Sing page: the card (SGSingCard.m) as the table's header, sized to Dynamic Type, then its rows.
@interface SGSingPage : SGModPage
@end

@implementation SGSingPage {
    UIView *_card;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _card = SGSingCardView();
    self.tableView.tableHeaderView = _card;
}

// Handed back only when its size changes (SGFitNote's way: the table lays out again on every handing back).
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    UITableView *table = self.tableView;
    CGSize size = [_card sizeThatFits:CGSizeMake(table.bounds.size.width, 0)];
    if (CGSizeEqualToSize(_card.bounds.size, size)) return;
    _card.frame = (CGRect){_card.frame.origin, size};
    table.tableHeaderView = _card;
}

@end

NSNotificationName const SGSingButtonDidChangeNotification = @"SGSingButtonDidChangeNotification";

BOOL SGSingButtonShown(void) {
    return SGFlag(SGKeySingButton, SGSingOSSupported());
}

UIViewController *SGSingSettingsPage(void) {
    SGModRow *sing = SGOptionRow(@"Karaoke", nil, SGKeySing);
    sing.changed = ^(BOOL on) { SGSetSingOn(on); };
    // Only the redesign's lyrics have the mic.
    SGModRow *button = SGSwitchRow(@"Toggle from lyrics", @"The mic in the corner of the lyrics", SGKeySingButton);
    button.defaultOn = SGSingOSSupported();
    button.changed = ^(BOOL on) { [NSNotificationCenter.defaultCenter postNotificationName:SGSingButtonDidChangeNotification object:nil]; };
    button.visible = ^BOOL { return SGRedesignedUIStored(); };
    SGModRow *heat = SGOptionRow(@"Ignore heat warnings", @"Keeps Karaoke going on a hot iPhone, which then gets hotter", SGKeySingIgnoreHeat);
    SGModRow *memory = SGOptionRow(@"Ignore memory warnings", @"Keeps Karaoke going when iOS is low on memory, which may then close Spotify",
                                   SGKeySingIgnoreMemory);
    heat.changed = ^(BOOL on) { SGSetSingIgnoresHeat(on); };
    SGModRow *telemetry = SGOptionRow(@"Send debug reports", @"Sends the Karaoke debug report, with the song playing but no account data, to the developer every 10 s, and at once on an event, while Sing runs", SGKeySingTelemetry);
    __block __weak SGModPage *page;
    SGModRow *spatial = SGIndexedPageRow(@"Spatial voice", ^UIViewController *{ return SGSpatialVoiceSettingsPage(); });
    spatial.subtitle = @"With AirPods, the voice stays in front of you as you turn your head";
    spatial.value = ^NSString *{ return SGSingSpatial() ? @"On" : @"Off"; };
    // Facts about the iPhone, which do not change while the page shows.
    spatial.visible = ^BOOL { return SGSingSpatialAvailable(); };
    SGModRow *units = SGChoiceRow(@"Runs on", nil, SGKeySingComputeUnits, SGSingComputeUnitNames(), 0);
    units.choiceNotes = @[@"The Neural Engine, the fastest, with the CPU while it loads", @"Slower and warmer, and a little less memory"];
    units.choiceFooter = @"Karaoke loads the voice model on the CPU first and starts with it. On Automatic a second copy then loads on "
                         @"the Neural Engine and takes over, in the background too. The iPhone prepares it the first time after Vitrine "
                         @"is installed or updated, for a minute or so, and Karaoke runs on the CPU until then, unless Prepare after "
                         @"updates did it already. If it does not load, "
                         @"Karaoke stays on the CPU until Spotify is opened again.";
    units.chosen = ^(NSInteger index) { SGSingComputeUnitsChanged(); };
    SGModRow *prepare = SGSwitchRow(@"Prepare after updates",
                                    @"Readies the Neural Engine in the background after Vitrine or iOS updates, so Karaoke starts at full speed", SGKeySingPrepareAhead);
    SGModRow *report = SGActionRow(@"Debug report", @"Counters, what the model and the lead are doing, and the last events: tap to read and copy", ^{
        NSString *text = SGSingDebugReport();
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Debug report" message:text preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            UIPasteboard.generalPasteboard.string = text;
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });


    // The lead/backing balance within the vocals: the middle is both, as separated; left the lead only, right the
    // backing only. Off the middle the lead/backing model downloads once (Wi-Fi only) and splits the vocals live.
    SGModRow *balance = SGSliderRow(@"Lead / backing", @"Right of the middle takes the lead out of the song, to Backing only. The left half plays the song as it is",
                                    0, 100, 5, ^double { return SGSingBalance() * 100; }, ^(double value) {
        SGSetSingBalance(value / 100);
    }, ^NSString *(double value) {
        if (value <= 0) return @"Lead only";
        if (value >= 100) return @"Backing only";
        if (value == 50) return @"Both, as sung";
        double lead = value < 50 ? 100 : 2 * (100 - value), backing = value > 50 ? 100 : 2 * value;
        return [NSString stringWithFormat:@"Lead %.0f%% · backing %.0f%%", lead, backing];
    });
    SGModRow *karaokeBoost = SGChoiceRow(@"Backing boost", @"How far the backing rises toward Backing only. Automatic: none with anvuew",
                                         SGKeySingBackingBoost, @[@"Automatic", @"Always 2x", @"Off"], 0);
    karaokeBoost.chosen = ^(NSInteger index) { SGSingKaraokeBoostChanged(); };
    SGModRow *karaokeModel = SGStatActionRow(@"Lead/backing model", nil, ^NSString *{ return SGSingKaraokeStatusText(); }, ^{
        SGSingKaraokeModelState state = SGSingKaraokeModelCurrentState();
        if (state == SGSingKaraokeModelMissing || state == SGSingKaraokeModelFailed) {
            SGSingKaraokeEnsure();
            [page.tableView reloadData];
        } else if (state == SGSingKaraokeModelReady) {
            tell(@"Lead/backing model", @"Downloaded and ready. Karaoke uses it as soon as it is on.");
        }
    });
    SGModRow *karaokeDebug = SGStatRow(@"Lead/backing debug", ^NSString *{ return SGSingKaraokeDebugText() ?: @"Not run yet"; });
    SGModRow *karaokeRemove = SGActionRow(@"Remove lead/backing model", nil, ^{
        ask(@"Remove the lead/backing model?", [NSString stringWithFormat:@"It frees %@. Karaoke downloads it again when it is on.",
                                            bytes(SGSingKaraokeModelBytes())],
            @"Remove", YES, ^{
                SGSingKaraokeDeleteModel();
                [page.tableView reloadData];
                [page refreshVisibility];
            });
    });
    karaokeRemove.color = SGRed();
    karaokeRemove.visible = ^BOOL { return SGSingKaraokeModelBytes() > 0; };

    (void)@[balance, units, prepare, spatial, karaokeDebug];   // karaokeDebug: one long line that ran out of its card; the Debug report has the same text
    SGSingPage *made = [[SGSingPage alloc] initWithTitle:@"Karaoke" intro:nil sections:@[
        SGSection(nil, @[sing, button, heat, memory, telemetry]),
        SGNotedSection(@"Lead / backing", @[karaokeBoost, karaokeModel, karaokeRemove],
                       @"Takes the lead vocal out of the whole song with anvuew's karaoke model (BS-RoFormer, about 97 MB), "
                       @"downloaded once on Wi-Fi and run on this iPhone only. Turn Karaoke off for the song as it is."),
        SGNotedSection(@"Advanced", @[report],
                       @"Karaoke takes the lead vocal out of the song to sing over, with a model that runs only on this iPhone: no audio "
                       @"leaves it. It works a few seconds ahead of what plays, so the backing changes a few seconds after a song starts "
                       @"or after a seek."),
    ] footer:nil];
    page = made;
    return made;
}



