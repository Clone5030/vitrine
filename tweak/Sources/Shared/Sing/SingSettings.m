// The Sing page (Sing on Mod Settings' main page, and Lyrics > Karaoke), under either look: the card at its top
// (SGSingCard.m: the song, what Sing is doing, the vocals and the rest traced live, play and pause, the vocals'
// level and its three stops), Sing's switch, which turns the mic on and off at once, Ignore heat warnings, the voice
// model (SGSingModelPicker.m: Best quality, Light or Instruments, its download and its removal), the
// drums', the bass's and the rest's levels with Instruments, spatial voice's page (its preview, SGSpatialPreview.m, and its switch), and Runs on under
// Advanced. While the page is on screen with Spotify in front, the card's reads of its lines keep Sing separating
// the playing song even at As sung, where it otherwise rests (SGSingReadLevels), so what the card shows and what
// its slider sets are heard at once; popped, covered or in the background, the page no longer counts.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Sing.h"
#import "SGSingModelPicker.h"

UIView *SGSingCardView(void);   // SGSingCard.m

NSString *SGSingLevelText(double level) {
    if (level <= 0.001) return @"Gone";
    if (level < 0.999) return [NSString stringWithFormat:@"%.0f%%", level * 100];
    if (level <= 1.001) return @"As sung";
    if (level >= 1.999) return @"Vocals only";
    return [NSString stringWithFormat:@"Backing %.0f%%", (2 - level) * 100];
}

// Spatial voice's page, under Sing's: the preview at its top and the switch.
@interface SGSpatialVoicePage : SGModPage
@property (nonatomic, readonly) SGSpatialPreview *preview;
@end

@implementation SGSpatialVoicePage

- (void)viewDidLoad {
    [super viewDidLoad];
    _preview = [[SGSpatialPreview alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 0)];
    [self leadWithPreview:_preview below:nil];
}

@end

UIViewController *SGSpatialVoiceSettingsPage(void) {
    SGModRow *spatial = SGOptionRow(@"Spatial voice", nil, SGKeySingSpatial);
    __block __weak SGSpatialVoicePage *page;
    spatial.changed = ^(BOOL on) {
        SGSetSingSpatial(on);
        [page.preview refresh];
    };
    SGModRow *width = SGSliderRow(@"Instruments width", nil, 0, 200, 5, ^double { return SGSingSpatialWidth(); }, ^(double value) {
        SGSetSingSpatialSound(SGSingSpatialDistance(), SGSingSpatialRoom(), SGSingSpatialFront(), value);
    }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; });
    width.neutral = @100;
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
            }, ^NSString *(double value) { return [NSString stringWithFormat:SGL(@"After %.0f s"), value]; }),
            width,
        ], @"How far ahead the voice sings, and how much of the room you hear around it: farther, the voice is quieter and "
           @"more of it is the room. Back in front is how long a head that stays turned takes to bring the voice ahead again. "
           @"Instruments width spreads the rest of the song wider than the recording, or narrows it below 100%."),
    ] footer:nil];
    page = made;
    return made;
}

// The Sing page: the card (SGSingCard.m), sized to Dynamic Type, over its rows.
@interface SGSingPage : SGModPage
@end

@implementation SGSingPage

- (void)viewDidLoad {
    [super viewDidLoad];
    [self leadWithPreview:SGSingCardView() below:nil];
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
    // The aliases are what settings search finds on the picker.
    SGModRow *model = SGStatRow(@"Voice model", nil);
    __block __weak SGSingPage *page = nil;
    __block SGSingModelPicker *picker = nil;
    model.cell = ^UITableViewCell *(UITableView *table) {
        if (!picker) picker = [[SGSingModelPicker alloc] initWithChange:^{
            // Sing's switch goes off with a removed model, and the instruments' sliders follow the chosen one.
            [page.tableView reloadData];
            [page refreshVisibility];
        }];
        [picker refresh];
        return picker;
    };
    model.searchAliases = @[@"Best quality", @"Light", @"Instruments", @"Remove voice model", @"Remove the other models"];
    SGModRow *(^instrument)(NSString *, NSString *) = ^SGModRow *(NSString *title, NSString *key) {
        SGModRow *row = SGSliderRow(title, nil, 0, 100, 5, ^double { return SGSingInstrument(key) * 100; },
                                    ^(double value) { SGSetSingInstrument(key, value / 100); },
                                    ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; });
        row.visible = ^BOOL { return SGSingChosenModel() == SGSingModelStems; };
        return row;
    };
    SGModRow *part = SGChoiceRow(@"Your part", nil, SGKeySingPart, @[@"All vocals", @"First singer", @"Second singer"], 0);
    part.choiceNotes = @[@"The vocals go down for the whole song", @"The singer heard first goes down for you, and the other stays",
                         @"The singer heard second goes down for you, and the other stays"];
    part.choiceFooter = @"For duets whose lyrics say who sings each line. Lines everyone sings count as yours, and any other song plays as with All vocals.";
    part.chosen = ^(NSInteger index) { SGSingPartChanged(); };
    SGModRow *backing = SGOptionRow(@"Keep backing vocals", @"They come back between the lines you sing", SGKeySingKeepBacking);
    SGModRow *breaks = SGOptionRow(@"Rest in long breaks", @"Less heat and battery, but singing the lyrics leave out is heard there", SGKeySingBreaks);
    backing.changed = breaks.changed = ^(BOOL on) { SGSingPartChanged(); };
    // In the native look with nothing else reading the lyrics, they come in from the next launch.
    if (!SGKaraokeRuns()) part.needsRestart = backing.needsRestart = breaks.needsRestart = YES;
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
    SGSingPage *made = [[SGSingPage alloc] initWithTitle:@"Karaoke" intro:nil sections:@[
        SGSection(nil, @[sing, button, heat, memory]),
        SGNotedSection(@"With the lyrics", @[part, backing, breaks],
                       @"These follow the song's lyrics, so they need lyrics with times. The first two also need them to mark the singers or the "
                       @"backing vocals. Two people singing at the same moment cannot be told apart."),
        SGNotedSection(@"Voice model", @[model],
                       @"Each model is downloaded and kept on its own, and Karaoke needs only the chosen one. A switch takes effect "
                       @"without restarting Spotify: the model loads in a few seconds, and the song plays as it is until it is in."),
        SGNotedSection(@"Instruments", @[instrument(@"Drums", SGKeySingDrums), instrument(@"Bass", SGKeySingBass), instrument(@"Other", SGKeySingOther)],
                       @"How loud each part plays while Karaoke is on: 0% takes it out, 100% leaves it as recorded. Other is "
                       @"everything but the vocals, the drums and the bass."),
        SGSection(nil, @[spatial]),
        SGNotedSection(@"Advanced", @[units, prepare],
                       @"Karaoke turns a song's vocals down to sing over, or the rest down to hear the vocals alone, with a voice model that "
                       @"runs only on this iPhone: no audio leaves it. It listens a few seconds ahead of what plays, so the vocals change a "
                       @"few seconds after a song starts or after a seek."),
    ] footer:nil];
    page = made;
    return made;
}
