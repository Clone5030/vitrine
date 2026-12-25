// The Sing page (Sing on Mod Settings' main page, and Lyrics > Karaoke), under either look: the card at its top
// (SGSingCard.m: the song, what Sing is doing, the vocals and the rest traced live, play and pause, the vocals'
// level and its three stops), Sing's switch, which turns the mic on and off at once, Ignore heat warnings, the voice
// model (SGSingModelPicker.m: Best quality, Light, Instruments or Combined, its download and its removal), what is
// saved of the songs sung before (SGSingCache.h), its size and its removal, the
// drums', the bass's and the rest's levels with Instruments or Combined (whose second model runs while the page is open or one
// of them is off 100%), a link to Stage (StageSettings.m), and Runs on under
// Advanced. While the page is on screen with Spotify in front, the card's reads of its lines keep Sing separating
// the playing song even at As sung, where it otherwise rests (SGSingReadLevels), so what the card shows and what
// its slider sets are heard at once; popped, covered or in the background, the page no longer counts.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Sing.h"
#import "SGSingCache.h"
#import "SGSingModelPicker.h"

UIView *SGSingCardView(void);   // SGSingCard.m

NSString *SGSingLevelText(double level) {
    if (level <= 0.001) return SGL(@"Gone");
    if (level < 0.999) return [NSString stringWithFormat:@"%.0f%%", level * 100];
    if (level <= 1.001) return SGL(@"As sung");
    if (level >= 1.999) return SGL(@"Vocals only");
    return [NSString stringWithFormat:SGL(@"Backing %.0f%%"), (2 - level) * 100];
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

// What was found in the songs sung before (SGSingCache.h), deleted by a tap.
static SGModRow *savedRow(void) {
    return SGStatActionRow(@"Saved Karaoke", @"Songs you sang before start sooner and use less battery",
                           ^NSString *{ return SGSingCacheSummary(); }, ^{
        if ([SGSingCacheSummary() isEqualToString:@"None"]) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Delete saved Karaoke?")
            message:SGL(@"The voice model works through each song again the next time you sing it. Your songs in Spotify stay.") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGSingForgetSongs();
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
}

UIViewController *SGSingSettingsPage(void) {
    SGModRow *sing = SGOptionRow(@"Karaoke", nil, SGKeySing);
    sing.changed = ^(BOOL on) { SGSetSingOn(on); };
    // Only the redesign's lyrics have the mic.
    SGModRow *button = SGFormerly(SGSwitchRow(@"Karaoke button in the lyrics", @"The mic in the corner of the lyrics", SGKeySingButton), @"Toggle from lyrics");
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
    model.searchAliases = @[@"Best quality", @"Light", @"Instruments", @"Combined", @"Remove voice model", @"Remove the other models"];
    SGModRow *(^instrument)(NSString *, NSString *) = ^SGModRow *(NSString *title, NSString *key) {
        SGModRow *row = SGSliderRow(title, nil, 0, 100, 5, ^double { return SGSingInstrument(key) * 100; },
                                    ^(double value) { SGSetSingInstrument(key, value / 100); },
                                    ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; });
        row.visible = ^BOOL { return SGStagePartsApart(); };
        return row;
    };
    SGModRow *part = SGPickRow(@"Your part", nil, SGKeySingPart, @[@"All vocals", @"First singer", @"Second singer"], 0);
    part.choiceNotes = @[@"The vocals go down for the whole song", @"The singer heard first goes down for you, and the other stays",
                         @"The singer heard second goes down for you, and the other stays"];
    part.info = @"For duets whose lyrics say who sings each line. Lines everyone sings count as yours, and any other song plays as with All vocals.";
    part.chosen = ^(NSInteger index) { SGSingPartChanged(); };
    SGModRow *backing = SGOptionRow(@"Keep backing vocals", @"They come back between the lines you sing", SGKeySingKeepBacking);
    SGModRow *breaks = SGOptionRow(@"Rest in long breaks", @"Less heat and battery, but singing the lyrics leave out is heard there", SGKeySingBreaks);
    backing.changed = breaks.changed = ^(BOOL on) { SGSingPartChanged(); };
    // In the native look with nothing else reading the lyrics, they come in from the next launch.
    part.willChange = backing.willChange = breaks.willChange = ^{ SGKaraokeReaderWillChange(); };
    // Settings search has it from Mod Settings' main page.
    SGModRow *stage = SGPageRow(@"Stage", ^UIViewController *{ return SGStageSettingsPage(NO); });
    stage.subtitle = @"Places the voice and the instruments around you";
    stage.value = ^NSString *{ return SGStageOn() ? @"On" : @"Off"; };
    // A fact about the iPhone, which does not change while the page shows.
    stage.visible = ^BOOL { return SGSingOSSupported(); };
    SGModRow *units = SGPickRow(@"Runs on", nil, SGKeySingComputeUnits, SGSingComputeUnitNames(), 0);
    units.choiceNotes = @[@"The Neural Engine, the fastest, with the CPU while it loads", @"Slower and warmer, and a little less memory"];
    units.info = @"Karaoke loads the voice model on the CPU first and starts with it. On Automatic a second copy then loads on "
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
                       @"Each model is downloaded and kept on its own, and Karaoke needs only the chosen one. Combined runs both Best quality and Instruments. A switch takes effect "
                       @"without restarting Spotify: the model loads in a few seconds, and the song plays as it is until it is in."),
        SGNotedSection(nil, @[savedRow()],
                       @"Keeps what the voice model found in each song, not its sound. Past 500 MB, the songs not sung for longest go."),
        SGNotedSection(@"Instruments", @[instrument(@"Drums", SGKeySingDrums), instrument(@"Bass", SGKeySingBass), instrument(@"Other", SGKeySingOther)],
                       @"How loud each part plays while Karaoke is on: 0% takes it out, 100% leaves it as recorded. Other is "
                       @"everything but the vocals, the drums and the bass."),
        SGSection(nil, @[stage]),
        SGNotedSection(@"Advanced", @[units, prepare],
                       @"Karaoke turns a song's vocals down to sing over, or the rest down to hear the vocals alone, with a voice model that "
                       @"runs only on this iPhone: no audio leaves it. It listens a few seconds ahead of what plays, so the vocals change a "
                       @"few seconds after a song starts or after a seek."),
    ] footer:nil];
    page = made;
    return made;
}
