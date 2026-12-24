// "What the DJ learned": what Vitrine DJ thinks the listener likes, what that rests on, and what they told it.
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Core/SGLanguage.h"
#import "PlayerQueue.h"
#import "SGDJLearning.h"
#import "SGDJOrder.h"
#import "SGDJRequest.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"

@interface SGDJLearned : SGModPage
@end

static BOOL isArtist(NSString *subject) { return [subject hasPrefix:@"spotify:artist:"]; }

static NSString *traitName(NSString *trait) {
    NSDictionary<NSString *, NSString *> *names = @{
        @"calm": @"Calm songs", @"energetic": @"Energetic songs", @"happy": @"Happy songs", @"sad": @"Sad songs", @"dark": @"Dark songs", @"romantic": @"Romantic songs",
        @"slow": @"Slow songs", @"medium": @"Songs at a medium tempo", @"fast": @"Fast songs",
        @"Latin": @"Latin songs", @"Classical": @"Classical music",
    };
    return names[trait] ? SGL(names[trait]) : [SGL(@"{genre} songs") stringByReplacingOccurrencesOfString:@"{genre}" withString:trait];
}

static NSString *nameOf(NSString *subject, NSString *name) {
    if (SGDJIsTrait(subject)) return traitName([subject substringFromIndex:SGDJTraitPrefix.length]);
    if (![subject hasPrefix:@"kind:"]) return name.length ? name : subject;
    NSInteger kind = [subject substringFromIndex:5].integerValue;
    NSArray<NSString *> *names = @[@"Your daylist", @"Songs you know", @"New music", @"Your mixes", @"Popular songs", @"Radios", @"Holiday music", @"The best of the year"];   // as SGDJKind
    return kind >= 0 && kind < SGDJKinds ? SGL(names[(NSUInteger)kind]) : subject;
}

static NSString *evidence(SGDJThought *thought) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if ([thought.subject hasPrefix:@"spotify:playlist:"]) [parts addObject:SGL(@"Playlist")];
    if (thought.songs) [parts addObject:[NSString stringWithFormat:SGL(@"Songs played: %lu, skipped: %lu"), (unsigned long)thought.songs, (unsigned long)thought.skipped]];
    if (thought.saved) [parts addObject:[NSString stringWithFormat:SGL(@"Songs liked or added to a playlist: %lu"), (unsigned long)thought.saved]];
    return [parts componentsJoinedByString:@"\n"];
}

static NSString *titleOf(NSString *subject, SGDJWord word) {
    switch (word) {
        case SGDJWordMore: return @"More often";
        case SGDJWordLess: return isArtist(subject) ? @"Leave out" : @"Less often";
        case SGDJWordWrong: return @"No preference";
        case SGDJWordNone: return @"Let the DJ decide";
    }
    return @"";   // of a newer version
}

// `does`, unless another account signs in before the listener has chosen: it was not that one's taste they saw.
static void (^forThisAccount(void (^does)(void)))(void) {
    NSString *account = SGDJAccount();
    return ^{ if ([account isEqualToString:SGDJAccount()]) does(); };
}

@implementation SGDJLearned

- (instancetype)init {
    if (!(self = [super initWithTitle:@"What the DJ learned" intro:nil sections:@[] footer:nil])) return nil;
    __weak SGDJLearned *page = self;
    SGDJLearningBegin(^{ [page fill]; });
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self fill];
}

- (void)fill {
    SGDJTaste *taste = SGDJTasteNow();   // nil until Spotify says who is signed in, which it does while the DJ is on
    NSMutableArray<SGModRow *> *likes = [NSMutableArray array], *skips = [NSMutableArray array], *told = [NSMutableArray array];
    __weak SGDJLearned *page = self;
    for (SGDJThought *thought in [taste thoughtsAt:NSDate.date.timeIntervalSince1970]) {
        SGModRow *row = SGActionRow(nameOf(thought.subject, thought.name), evidence(thought), ^{ [page ask:thought.subject name:thought.name]; });
        row.actionStyle = SGActionStyleEdit;
        row.subtitleTranslated = YES;
        [thought.likes ? likes : skips addObject:row];
    }
    NSDictionary<NSString *, NSDictionary *> *words = SGDJTold();
    for (NSString *subject in [words keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"at"] compare:a[@"at"]]; }]) {
        NSString *name = words[subject][@"name"], *word = titleOf(subject, [words[subject][@"word"] integerValue]);
        [told addObject:SGWithStyle(SGStatActionRow(nameOf(subject, name), nil, ^NSString *{ return SGL(word); }, ^{ [page ask:subject name:name]; }), SGActionStyleEdit)];
    }
    [told addObject:SGActionRow(@"Add an artist", nil, ^{ [page askArtist]; })];

    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithArray:@[
        SGNotedSection(nil, @[SGSwitchRow(@"Learn from what I play", nil, SGKeyVitrineDJLearns)],
                       @"The DJ learns from the songs you finish, skip, like, hide or add to a playlist. It learns their artists, genres, moods and tempos. This stays on this iPhone. When this is off, the DJ still uses what it learned before."),
    ]];
    if (taste) [sections addObject:SGNotedSection(@"What you told the DJ", told, @"Your choices go before what the DJ learns. An artist you leave out plays only when you ask for that artist.")];
    if (likes.count) [sections addObject:SGSection(@"You seem to like", likes)];
    if (skips.count) [sections addObject:SGSection(@"You seem to like less", skips)];
    if (likes.count || skips.count) {
        sections.lastObject.footer = @"Tap one to change it.";
    } else {
        SGModRow *nothing = SGStatRow(taste ? @"Nothing yet" : @"Shown while Vitrine DJ is on", nil);
        nothing.color = SGGrey();
        [sections addObject:SGSection(@"You seem to like", @[nothing])];
    }
    NSMutableArray<SGModRow *> *hidden = [NSMutableArray array];
    for (SGDJNote *note in taste.hiddenNotes) {
        // A line of an older version has no title.
        SGModRow *row = SGActionRow(note.title ?: note.artistName ?: @"Unknown song", note.title ? note.artistName : nil, ^{ [page askSong:note]; });
        row.actionStyle = SGActionStyleEdit;
        row.subtitleTranslated = YES;
        [hidden addObject:row];
    }
    if (hidden.count) [sections addObject:SGNotedSection(@"Songs the DJ no longer picks", hidden, @"You hid these songs or tapped the X on them. The DJ still plays one when you ask for the song or its album. Tap one to change it.")];
    if (taste) [sections addObject:SGSection(nil, @[SGEraseRow(@"Forget everything", nil, ^{ [page askAll]; })])];
    [self replaceSettingsSections:sections];
}

- (void)show:(UIAlertController *)alert {
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    NSIndexPath *row = self.tableView.indexPathForSelectedRow;
    alert.popoverPresentationController.sourceView = self.tableView;
    alert.popoverPresentationController.sourceRect = row ? [self.tableView rectForRowAtIndexPath:row] : self.tableView.bounds;
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

// What was picked, for VoiceOver: the row it was picked from can be gone.
- (void)done:(NSString *)name word:(NSString *)word {
    [self fill];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [NSString stringWithFormat:@"%@, %@", name, SGL(word)]);
}

// For what the DJ thinks, and for what it was told.
- (void)ask:(NSString *)subject name:(NSString *)name {
    NSString *shown = nameOf(subject, name);
    SGDJWord now = [SGDJTold()[subject][@"word"] integerValue];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:shown message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    void (^add)(NSString *, UIAlertActionStyle, void (^)(void)) = ^(NSString *title, UIAlertActionStyle style, void (^does)(void)) {
        void (^chosen)(void) = forThisAccount(^{
            does();
            [self done:shown word:title];
        });
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(title) style:style handler:^(UIAlertAction *action) { chosen(); }]];
    };
    for (NSNumber *one in @[@(SGDJWordMore), @(SGDJWordLess), @(SGDJWordWrong), @(SGDJWordNone)]) {
        SGDJWord word = one.integerValue;
        if (word != now) add(titleOf(subject, word), UIAlertActionStyleDefault, ^{ SGDJTell(subject, name, word); });
    }
    if (!now) add(@"Forget this", UIAlertActionStyleDestructive, ^{ SGDJForget(subject); });
    [self show:sheet];
}

- (void)askSong:(SGDJNote *)note {
    NSString *name = note.title ?: note.artistName ?: SGL(@"Unknown song"), *again = @"Let the DJ pick it again";
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak SGDJLearned *page = self;
    void (^back)(void) = forThisAccount(^{ SGDJTakeBack(note.song, ^{ [page done:name word:again]; }); });
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(again) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { back(); }]];
    [self show:sheet];
}

- (void)askAll {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Forget everything?")
                                                                  message:SGL(@"This deletes what the DJ learned and what you told it. This cannot be undone.")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    void (^forget)(void) = forThisAccount(^{
        SGDJForgetAll();
        [self fill];
    });
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Forget everything") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { forget(); }]];
    [self show:alert];
}

- (void)askArtist {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Add an artist") message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *shown = alert;
    for (NSNumber *one in @[@(SGDJWordMore), @(SGDJWordLess)]) {
        SGDJWord word = one.integerValue;
        UIAlertAction *action = [UIAlertAction actionWithTitle:SGL(titleOf(@"spotify:artist:", word)) style:UIAlertActionStyleDefault handler:^(UIAlertAction *chosen) {
            [self find:[shown.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] word:word];
        }];
        action.enabled = NO;
        [alert addAction:action];
    }
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = SGL(@"Artist");
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        [field addAction:[UIAction actionWithHandler:^(UIAction *edited) {
            BOOL some = [shown.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
            for (UIAlertAction *action in shown.actions) if (action.style != UIAlertActionStyleCancel) action.enabled = some;
        }] forControlEvents:UIControlEventEditingChanged];
    }];
    [self show:alert];
}

// The artist shows with Spotify's name, so a wrong one is seen and can be changed.
- (void)find:(NSString *)words word:(SGDJWord)word {
    NSString *account = SGDJAccount();
    SGSpotifySearch(@"artist", words, ^(NSData *answer) {
        if (![account isEqualToString:SGDJAccount()]) return;
        SGDJFound *artist;
        for (SGDJFound *one in answer ? SGDJFoundIn(answer) : @[]) if (!artist && isArtist(one.uri) && one.name.length) artist = one;
        if (!answer) SGShowNotice(self, SGL(@"Spotify did not answer"), nil);
        else if (!artist) SGShowNotice(self, [SGL(@"No artist called “%@”") stringByReplacingOccurrencesOfString:@"%@" withString:words], nil);
        else {
            SGDJTell(artist.uri, artist.name, word);
            [self done:artist.name word:titleOf(artist.uri, word)];
        }
    });
}
@end

UIViewController *SGDJLearnedPage(void) { return [SGDJLearned new]; }
