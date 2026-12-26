// The Stage page (Mod Settings > Sound > Stage, and Karaoke's page), under either look: the stage drawn at its top, each
// part dragged to its place (SGStageView.m), its switch and what it is doing, the venue, Head tracking, and the voice
// model it shares with Karaoke (SGSingModelPicker.m). Everything is heard at once.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Sing.h"
#import "SGSingModelPicker.h"
#import "SGStageArt.h"

@interface SGStagePage : SGModPage
@property (nonatomic, readonly) SGStageView *stage;
@end

@implementation SGStagePage

- (void)viewDidLoad {
    [super viewDidLoad];
    _stage = [[SGStageView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 0)];
    [self leadWithPreview:_stage below:nil];
}

@end

static NSString *percent(double value) {
    return [NSString stringWithFormat:@"%.0f%%", value];
}

static SGModRow *numberRow(NSString *title, NSString *key, double low, double high, double step, NSString *(^format)(double)) {
    SGModRow *row = SGSliderRow(title, nil, low, high, step, ^double { return SGStageNumber(key); }, ^(double value) {
        [NSUserDefaults.standardUserDefaults setDouble:value forKey:key];
        SGStageChanged();
    }, format);
    row.waitsOn = SGKeyStage;
    return row;
}

UIViewController *SGStageSettingsPage(BOOL linksToKaraoke) {
    __block __weak SGStagePage *page;
    SGModRow *on = SGOptionRow(@"Stage", nil, SGKeyStage);
    on.changed = ^(BOOL value) {
        SGSetStageOn(value);
        [page.stage refresh];
    };
    // What is wrong, or what it waits for: a stage that plays needs no words.
    SGModRow *status = SGStatActionRow(@"Status", nil, ^NSString *{ return SGStageStatusText(); }, nil);
    SGExplainRow(status, @"Stage", ^NSString *{ return SGStageStatusDetail() ?: SGStageStatusText(); });
    SGWithStyle(status, SGActionStylePlain);
    status.visible = ^BOOL {
        SGSingState state = SGStageCurrentState();
        return state != SGSingStateOff && state != SGSingStateSinging;
    };
    // By SGStageVenue's numbers.
    SGModRow *venue = SGPictureRow(@"Venue", @[@"Off", @"Voice only", @"Studio", @"Club", @"Concert hall", @"Open air"],
                                   ^NSInteger { return SGStageVenueNow(); }, ^(NSInteger index) {
        SGSetInt(SGKeyStageVenue, index);
        SGStageChanged();
        [page.stage refresh];
    }, ^UIImage *(NSInteger index, CGSize size) { return SGStageVenuePicture((SGStageVenue)index, size); });
    venue.waitsOn = SGKeyStage;
    SGModRow *head = SGOptionRow(@"Head tracking", @"With AirPods, the stage stays in place as you turn your head", SGKeyStageHead);
    head.changed = ^(BOOL value) {
        SGSetStageHead(value);
        [page.stage refresh];
    };
    head.waitsOn = SGKeyStage;
    SGModRow *front = numberRow(@"Recenter", SGKeyStageFront, 5, 60, 1, ^NSString *(double value) { return [NSString stringWithFormat:SGL(@"After %.0f s"), value]; });
    front.waitsOn = SGKeyStageHead;
    head.visible = front.visible = ^BOOL { return SGStageHeadAvailable(); };
    // The aliases are what settings search finds on the picker.
    SGModRow *model = SGStatRow(@"Voice model", nil);
    __block SGSingModelPicker *picker = nil;
    model.cell = ^UITableViewCell *(UITableView *table) {
        if (!picker) picker = [[SGSingModelPicker alloc] initWithChange:^{
            // Stage's switch goes off with a removed model, and the parts drawn follow the chosen one.
            [page.tableView reloadData];
            [page.stage refresh];
        }];
        picker.instrumentsLine = @"Separates voice, drums, bass and other";
        [picker refresh];
        return picker;
    };
    SGModRow *width = numberRow(@"Stereo width", SGKeyStageWidth, 0, 200, 5, ^NSString *(double value) { return percent(value); });
    width.neutral = @100;
    SGModRow *echo = numberRow(@"Echo", SGKeyStageRoom, 0, 100, 5, ^NSString *(double value) { return percent(value); });
    echo.neutral = @50;   // where it stands until moved (Sing.x)
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObjects:
        SGNotedSection(nil, @[on, status, venue,
            echo,
            width,
        ], @"Best with headphones. Uses more battery and can warm the iPhone."),
        SGNotedSection(nil, @[head, front],
                       @"Needs AirPods Pro, AirPods Max, or AirPods 3 or later. If you stay turned away this long, the stage moves in front of you again."),
        SGNotedSection(@"Voice model", @[model], @"Karaoke uses this model too."),
        nil];
    if (linksToKaraoke) {
        SGModRow *karaoke = SGPageRow(@"Karaoke", ^UIViewController *{ return SGSingSettingsPage(); });
        karaoke.subtitle = @"The levels of the vocals and the instruments";
        karaoke.value = ^NSString *{ return SGSingSummary(); };
        [sections addObject:SGSection(nil, @[karaoke])];
    }
    SGStagePage *made = [[SGStagePage alloc] initWithTitle:@"Stage" intro:nil sections:sections footer:nil];
    page = made;
    return made;
}
