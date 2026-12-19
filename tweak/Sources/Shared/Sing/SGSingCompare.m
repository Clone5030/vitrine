// Compare models (Karaoke's page, under Advanced): one clip of a song goes through the four anvuew models in turn
// (3 s, 3.5 s, 3.75 s and 4 s windows), each one's vocals written as a WAV file to listen to side by side, with how long
// each model took per window, the heat and the battery. It is a tool for choosing a model, so it runs offline on a file,
// not on what plays.
//
// The song comes from a file (the Files picker) or, in a build with Pixie, from Pixie's export of the song playing now
// (SAPExportAudioURI, found with dlsym: Pixie turns the track into an M4A through a temporary Spotify download).
// Each model is loaded here with its own MLModel and SGSingSeparator, apart from Karaoke's loader, and the windows
// are cut and joined the way Karaoke's engine does them (SGSingEngine.m: a window every 1.5 s, the half that two
// windows share crossfaded in a straight line), so what is heard is what Karaoke would sing over.
//
// Threading: the page on the main thread; the run on a queue of its own.
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreML/CoreML.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <dlfcn.h>
#import "Core/SGCore.h"
#import "Core/SGLog.h"
#import "Shared/Player/SGLastTrack.h"
#import "Sing.h"
#import "SGSingEngine.h"
#import "SGSingLoader.h"
#import "SGSingSeparator.h"

enum { kCompareModels = 4, kCompareWholeSongSeconds = 480 };

static const SGSingModelKind kCompareKinds[kCompareModels] = {
    SGSingModelAnvuew3s, SGSingModelFull, SGSingModelAnvuew3p75s, SGSingModelAnvuew4s,
};

static NSString *compareName(int index) {
    static NSString *const names[kCompareModels] = {@"3 s", @"3.5 s", @"3.75 s", @"4 s"};
    return names[index];
}

static NSString *compareTag(int index) {
    static NSString *const tags[kCompareModels] = {@"3s", @"3p5s", @"3p75s", @"4s"};
    return tags[index];
}

#pragma mark - the sound

@interface SGCompareClip : NSObject {
@public
    float *left, *right;
    uint64_t frames;
}
@end

@implementation SGCompareClip
- (void)dealloc {
    free(left);
    free(right);
}
@end

// `maxSeconds` of the file from `startSeconds` on, as 44.1 kHz stereo floats; nil and `error` when it cannot be read.
static SGCompareClip *decodeClip(NSURL *url, double startSeconds, double maxSeconds, NSString **error) {
    ExtAudioFileRef file = NULL;
    OSStatus status = ExtAudioFileOpenURL((__bridge CFURLRef)url, &file);
    if (status != noErr || !file) {
        *error = [NSString stringWithFormat:@"The file could not be opened (error %d). Pixie's Ogg files cannot be read here: set its export format to M4A.", (int)status];
        return nil;
    }
    AudioStreamBasicDescription source = {0};
    UInt32 size = sizeof(source);
    ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source);
    UInt32 channels = source.mChannelsPerFrame >= 2 ? 2 : 1;
    AudioStreamBasicDescription client = {0};
    client.mSampleRate = kSGSingRate;
    client.mFormatID = kAudioFormatLinearPCM;
    client.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    client.mBytesPerPacket = 4;
    client.mFramesPerPacket = 1;
    client.mBytesPerFrame = 4;
    client.mChannelsPerFrame = channels;
    client.mBitsPerChannel = 32;
    status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof(client), &client);
    if (status != noErr) {
        ExtAudioFileDispose(file);
        *error = [NSString stringWithFormat:@"The file's sound could not be converted (error %d).", (int)status];
        return nil;
    }
    SInt64 fileFrames = 0;
    size = sizeof(fileFrames);
    ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &fileFrames);
    double fileRate = source.mSampleRate > 0 ? source.mSampleRate : kSGSingRate;
    double duration = (double)fileFrames / fileRate;
    if (startSeconds >= duration - 5) startSeconds = 0;
    double seconds = MIN(maxSeconds, duration - startSeconds);
    uint64_t want = seconds > 0 ? (uint64_t)(seconds * kSGSingRate) : 0;
    if (want < kSGSingRate * 5) {
        ExtAudioFileDispose(file);
        *error = @"The file is too short: it needs at least 5 seconds of sound.";
        return nil;
    }
    SGCompareClip *clip = [SGCompareClip new];
    clip->left = calloc(want, sizeof(float));
    clip->right = calloc(want, sizeof(float));
    if (!clip->left || !clip->right) {
        ExtAudioFileDispose(file);
        *error = @"There is not enough memory for the clip. Pick a shorter one.";
        return nil;
    }
    if (startSeconds > 0) ExtAudioFileSeek(file, (SInt64)(startSeconds * fileRate));
    AudioBufferList *list = malloc(sizeof(AudioBufferList) + sizeof(AudioBuffer));
    uint64_t done = 0;
    while (done < want) {
        UInt32 frames = (UInt32)MIN((uint64_t)16384, want - done);
        list->mNumberBuffers = channels;
        list->mBuffers[0].mNumberChannels = 1;
        list->mBuffers[0].mDataByteSize = frames * sizeof(float);
        list->mBuffers[0].mData = clip->left + done;
        if (channels == 2) {
            list->mBuffers[1].mNumberChannels = 1;
            list->mBuffers[1].mDataByteSize = frames * sizeof(float);
            list->mBuffers[1].mData = clip->right + done;
        }
        status = ExtAudioFileRead(file, &frames, list);
        if (status != noErr || frames == 0) break;
        done += frames;
    }
    free(list);
    ExtAudioFileDispose(file);
    if (channels == 1) memcpy(clip->right, clip->left, done * sizeof(float));
    if (done < kSGSingRate * 5) {
        *error = @"The file's sound ended before 5 seconds could be read.";
        return nil;
    }
    clip->frames = done;
    return clip;
}

static void putLE32(uint8_t *at, uint32_t value) {
    at[0] = value & 0xff;
    at[1] = (value >> 8) & 0xff;
    at[2] = (value >> 16) & 0xff;
    at[3] = (value >> 24) & 0xff;
}

// 16-bit stereo WAV of `a`, less `b` when there is one (the backing is the clip less the vocals).
static BOOL writeWAV(NSURL *url, const float *aLeft, const float *aRight, const float *bLeft, const float *bRight, uint64_t frames) {
    FILE *file = fopen(url.fileSystemRepresentation, "wb");
    if (!file) return NO;
    uint32_t bytes = (uint32_t)(frames * 4);
    uint8_t header[44] = {'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'A', 'V', 'E', 'f', 'm', 't', ' ', 16, 0, 0, 0, 1, 0, 2, 0,
                          0, 0, 0, 0, 0, 0, 0, 0, 4, 0, 16, 0, 'd', 'a', 't', 'a', 0, 0, 0, 0};
    putLE32(header + 4, 36 + bytes);
    putLE32(header + 24, kSGSingRate);
    putLE32(header + 28, kSGSingRate * 4);
    putLE32(header + 40, bytes);
    BOOL ok = fwrite(header, 1, sizeof(header), file) == sizeof(header);
    enum { kBlock = 8192 };
    int16_t block[kBlock * 2];
    uint64_t at = 0;
    while (ok && at < frames) {
        uint64_t count = MIN((uint64_t)kBlock, frames - at);
        for (uint64_t i = 0; i < count; i++) {
            for (int c = 0; c < 2; c++) {
                float x = (c ? aRight : aLeft)[at + i];
                if (bLeft) x -= (c ? bRight : bLeft)[at + i];
                if (!isfinite(x)) x = 0;
                x = fmaxf(-1.0f, fminf(1.0f, x));
                block[i * 2 + c] = (int16_t)lrintf(x * 32767.0f);
            }
        }
        ok = fwrite(block, sizeof(int16_t), count * 2, file) == count * 2;
        at += count;
    }
    ok = fclose(file) == 0 && ok;
    return ok;
}

static NSString *safeName(NSString *name) {
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length && safe.length < 60; i++) {
        unichar c = [name characterAtIndex:i];
        [safe appendString:(c == '/' || c == ':' || c == '\\' || c == '"' || c == '?' || c == '*' || c < 32) ? @"_" : [NSString stringWithCharacters:&c length:1]];
    }
    NSString *trimmed = [safe stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return trimmed.length ? trimmed : @"clip";
}

static NSString *timeText(double seconds) {
    int whole = (int)seconds;
    return [NSString stringWithFormat:@"%d:%02d", whole / 60, whole % 60];
}

#pragma mark - Pixie

typedef void (*SGCompareExport)(NSString *uri, void (^progress)(NSString *), void (^completion)(NSArray<NSURL *> *files, NSString *error));

static SGCompareExport pixieExport(void) {
    static SGCompareExport function;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ function = (SGCompareExport)dlsym(RTLD_DEFAULT, "SAPExportAudioURI"); });
    return function;
}

#pragma mark - the page

static UIButton *makeButton(NSString *title, BOOL prominent) {
    UIButtonConfiguration *configuration = prominent ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration tintedButtonConfiguration];
    configuration.title = title;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    configuration.buttonSize = UIButtonConfigurationSizeLarge;
    return [UIButton buttonWithConfiguration:configuration primaryAction:nil];
}

static void setTitle(UIButton *button, NSString *title) {
    UIButtonConfiguration *configuration = button.configuration;
    configuration.title = title;
    button.configuration = configuration;
}

static UILabel *makeLabel(UIFont *font, UIColor *color) {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

@interface SGSingComparePage : UIViewController <UIDocumentPickerDelegate>
@property (nonatomic, strong) UILabel *modelsLabel, *sourceLabel, *statusLabel;
@property (nonatomic, strong) UIButton *fileButton, *pixieButton, *runButton, *shareButton;
@property (nonatomic, strong) UISegmentedControl *lengthControl, *startControl;
@property (nonatomic, strong) UISwitch *backingSwitch;
@property (nonatomic, strong) NSURL *sourceURL;
@property (nonatomic, copy) NSString *sourceName;
@property (nonatomic, strong) NSArray<NSURL *> *outputs;
@property (nonatomic) BOOL running, exporting;
@end

@implementation SGSingComparePage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Compare models";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-40],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-20],
    ]];

    UILabel *intro = makeLabel([UIFont systemFontOfSize:15], UIColor.lightGrayColor);
    intro.text = @"Runs one clip of a song through the 3 s, 3.5 s, 3.75 s and 4 s models, one after the other, and gives you each "
                 @"model's vocals as a WAV file to listen to side by side. Keep the iPhone awake with Vitrine in front while it runs; "
                 @"it stops by itself if the iPhone gets hot.";
    [stack addArrangedSubview:intro];
    self.modelsLabel = makeLabel([UIFont systemFontOfSize:13], UIColor.grayColor);
    [stack addArrangedSubview:self.modelsLabel];

    UILabel *songHead = makeLabel([UIFont systemFontOfSize:13 weight:UIFontWeightSemibold], UIColor.grayColor);
    songHead.text = @"THE SONG";
    [stack addArrangedSubview:songHead];
    self.sourceLabel = makeLabel([UIFont systemFontOfSize:17 weight:UIFontWeightMedium], UIColor.whiteColor);
    [stack addArrangedSubview:self.sourceLabel];
    self.fileButton = makeButton(@"Choose an audio file", NO);
    [self.fileButton addTarget:self action:@selector(chooseFile) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.fileButton];
    self.pixieButton = makeButton(@"Use the song playing now (Pixie)", NO);
    [self.pixieButton addTarget:self action:@selector(exportPlaying) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.pixieButton];

    UILabel *clipHead = makeLabel([UIFont systemFontOfSize:13 weight:UIFontWeightSemibold], UIColor.grayColor);
    clipHead.text = @"THE CLIP";
    [stack addArrangedSubview:clipHead];
    self.lengthControl = [[UISegmentedControl alloc] initWithItems:@[@"30 s", @"60 s", @"Whole song"]];
    self.lengthControl.selectedSegmentIndex = 1;
    [stack addArrangedSubview:self.lengthControl];
    UILabel *startHead = makeLabel([UIFont systemFontOfSize:13], UIColor.grayColor);
    startHead.text = @"Starts at (a whole song starts at 0:00 and stops at 8:00)";
    [stack addArrangedSubview:startHead];
    self.startControl = [[UISegmentedControl alloc] initWithItems:@[@"0:00", @"0:30", @"1:00"]];
    self.startControl.selectedSegmentIndex = 1;
    [stack addArrangedSubview:self.startControl];

    UIStackView *backingRow = [UIStackView new];
    backingRow.axis = UILayoutConstraintAxisHorizontal;
    backingRow.spacing = 12;
    backingRow.alignment = UIStackViewAlignmentCenter;
    UILabel *backingLabel = makeLabel([UIFont systemFontOfSize:15], UIColor.whiteColor);
    backingLabel.text = @"Also export the backing (the clip less the vocals)";
    self.backingSwitch = [UISwitch new];
    self.backingSwitch.on = YES;
    [self.backingSwitch setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [backingRow addArrangedSubview:backingLabel];
    [backingRow addArrangedSubview:self.backingSwitch];
    [stack addArrangedSubview:backingRow];

    self.runButton = makeButton(@"Run the four models", YES);
    [self.runButton addTarget:self action:@selector(run) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.runButton];
    self.statusLabel = makeLabel([UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular], UIColor.whiteColor);
    [stack addArrangedSubview:self.statusLabel];
    self.shareButton = makeButton(@"Share the files", YES);
    [self.shareButton addTarget:self action:@selector(share) forControlEvents:UIControlEventTouchUpInside];
    self.shareButton.hidden = YES;
    [stack addArrangedSubview:self.shareButton];
    [self refresh];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
}

- (void)refresh {
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (int i = 0; i < kCompareModels; i++) {
        if (!SGSingModelURLOfKind(kCompareKinds[i])) [missing addObject:compareName(i)];
    }
    self.modelsLabel.text = missing.count
        ? [NSString stringWithFormat:@"Not on this iPhone yet: %@. Choose each under Voice model so it downloads; the run skips them.", [missing componentsJoinedByString:@", "]]
        : @"All four models are on this iPhone.";
    self.sourceLabel.text = self.sourceName ?: @"No song chosen yet";
    BOOL pixie = pixieExport() != NULL;
    self.pixieButton.hidden = !pixie;
    self.pixieButton.enabled = !self.running && !self.exporting;
    self.fileButton.enabled = !self.running && !self.exporting;
    self.runButton.enabled = self.sourceURL && !self.running && !self.exporting && missing.count < kCompareModels;
    setTitle(self.runButton, self.running ? @"Running..." : @"Run the four models");
}

- (void)chooseFile {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    self.sourceURL = url;
    self.sourceName = url.lastPathComponent.stringByDeletingPathExtension;
    self.statusLabel.text = nil;
    self.shareButton.hidden = YES;
    [self refresh];
}

// Pixie's export of the song playing: a temporary Spotify download, turned into an M4A, copied here before Pixie cleans up.
- (void)exportPlaying {
    SGCompareExport exporter = pixieExport();
    SGShownTrack *track = SGShownTrackNow();
    NSString *uri = track.current ? track.uri : nil;
    if (!exporter) {
        self.statusLabel.text = @"This build has no Pixie export.";
        return;
    }
    if (![uri hasPrefix:@"spotify:track:"]) {
        self.statusLabel.text = @"Play a song in Spotify first: only a Spotify track can be exported.";
        return;
    }
    NSString *name = track.artist.length ? [NSString stringWithFormat:@"%@ - %@", track.title ?: @"Track", track.artist] : (track.title ?: @"Track");
    self.exporting = YES;
    self.shareButton.hidden = YES;
    self.statusLabel.text = [NSString stringWithFormat:@"Asking Pixie for %@...", name];
    [self refresh];
    __weak SGSingComparePage *weak = self;
    exporter(uri, ^(NSString *line) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SGSingComparePage *page = weak;
            if (page && page.exporting) page.statusLabel.text = [NSString stringWithFormat:@"Pixie: %@", line];
        });
    }, ^(NSArray<NSURL *> *files, NSString *error) {
        NSURL *copy = nil;
        NSString *failure = error;
        NSURL *file = files.firstObject;
        if (file) {
            NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"SGCompareSource"] isDirectory:YES];
            [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
            [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
            copy = [folder URLByAppendingPathComponent:file.lastPathComponent];
            NSError *copyError = nil;
            if (![NSFileManager.defaultManager copyItemAtURL:file toURL:copy error:&copyError]) {
                failure = [NSString stringWithFormat:@"Pixie made the file, but it could not be copied (%@).", copyError.localizedDescription];
                copy = nil;
            }
        } else if (!failure.length) {
            failure = @"Pixie gave no file.";
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            SGSingComparePage *page = weak;
            if (!page) return;
            page.exporting = NO;
            if (copy) {
                page.sourceURL = copy;
                page.sourceName = name;
                page.statusLabel.text = [NSString stringWithFormat:@"Pixie's export is ready (%@).", copy.pathExtension];
            } else {
                page.statusLabel.text = [NSString stringWithFormat:@"Pixie could not export it: %@", failure];
            }
            [page refresh];
        });
    });
}

- (void)share {
    if (!self.outputs.count) return;
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:self.outputs applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = self.shareButton;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)show:(NSString *)text {
    NSString *copy = [text copy];
    dispatch_async(dispatch_get_main_queue(), ^{ self.statusLabel.text = copy; });
}

- (void)run {
    if (self.running || !self.sourceURL) return;
    self.running = YES;
    self.shareButton.hidden = YES;
    self.outputs = nil;
    [self refresh];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    UIDevice.currentDevice.batteryMonitoringEnabled = YES;
    NSURL *source = self.sourceURL;
    NSString *name = self.sourceName ?: @"clip";
    NSInteger length = self.lengthControl.selectedSegmentIndex;
    BOOL whole = length == 2;
    double clipSeconds = whole ? kCompareWholeSongSeconds : length == 0 ? 30 : 60;
    double start = whole ? 0 : (double[]){0, 30, 60}[self.startControl.selectedSegmentIndex];
    BOOL backing = self.backingSwitch.on;
    if (SGSingLoaderCurrentState() != SGSingLoaderIdle) SGSingLoaderPurge(@"the compare page");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSURL *> *made = [self work:source name:name start:start seconds:clipSeconds backing:backing];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.running = NO;
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            self.outputs = made;
            self.shareButton.hidden = made.count == 0;
            [self refresh];
        });
    });
}

// The whole run, on a queue of its own. Returns the files made.
- (NSArray<NSURL *> *)work:(NSURL *)source name:(NSString *)name start:(double)start seconds:(double)seconds backing:(BOOL)backing {
    NSMutableString *log = [NSMutableString string];
    NSString *error = nil;
    [self show:@"Reading the song..."];
    SGCompareClip *clip = decodeClip(source, start, seconds, &error);
    if (!clip) {
        [self show:error ?: @"The song could not be read."];
        return @[];
    }
    uint64_t frames = clip->frames;
    NSString *base = safeName(name);
    NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"SGCompare"] isDirectory:YES];
    [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray<NSURL *> *made = [NSMutableArray array];
    NSURL *original = [folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@ original.wav", base]];
    if (writeWAV(original, clip->left, clip->right, NULL, NULL, frames)) [made addObject:original];
    [log appendFormat:@"%@\nClip: %@ to %@ of the song (%@ long), Low Power Mode %@\n", name, timeText(start), timeText(start + (double)frames / kSGSingRate),
                      timeText((double)frames / kSGSingRate), NSProcessInfo.processInfo.lowPowerModeEnabled ? @"on" : @"off"];
    if (seconds >= kCompareWholeSongSeconds && frames >= (uint64_t)kSGSingRate * kCompareWholeSongSeconds - kSGSingRate)
        [log appendString:@"A whole song is cut at 8:00.\n"];
    [log appendString:@"\n"];
    const double hopMS = 1000.0 * kSGSingEngineHop / kSGSingRate;

    for (int index = 0; index < kCompareModels; index++) {
        NSString *label = compareName(index);
        NSURL *modelURL = SGSingModelURLOfKind(kCompareKinds[index]);
        if (!modelURL) {
            [log appendFormat:@"%@: not on this iPhone, skipped\n", label];
            continue;
        }
        [self show:[log stringByAppendingFormat:@"%@: loading (the first load after an install compiles the model, up to a minute)...", label]];
        __block MLModel *model = nil;
        __block double warm = -1;
        __block NSString *loadError = nil;
        dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            MLModelConfiguration *configuration = [MLModelConfiguration new];
            configuration.computeUnits = MLComputeUnitsCPUAndNeuralEngine;
            NSError *modelError = nil;
            MLModel *made = [MLModel modelWithContentsOfURL:modelURL configuration:configuration error:&modelError];
            if (made) {
                double took = [SGSingSeparator warmUp:made error:&modelError];
                if (took >= 0) {
                    model = made;
                    warm = took;
                }
            }
            if (!model) loadError = modelError.localizedDescription ?: @"it did not load";
            dispatch_semaphore_signal(loaded);
        });
        if (dispatch_semaphore_wait(loaded, dispatch_time(DISPATCH_TIME_NOW, 240 * NSEC_PER_SEC)) != 0 || !model) {
            [log appendFormat:@"%@: did not load (%@), skipped\n", label, loadError ?: @"over 4 minutes"];
            continue;
        }
        SGSingSeparator *separator = [[SGSingSeparator alloc] initWithModel:model];
        const uint64_t window = (uint64_t)separator.windowFrames;
        float *vocalsLeft = calloc(frames, sizeof(float)), *vocalsRight = calloc(frames, sizeof(float));
        float *inLeft = calloc(window, sizeof(float)), *inRight = calloc(window, sizeof(float));
        float *outLeft = calloc(window, sizeof(float)), *outRight = calloc(window, sizeof(float));
        if (!vocalsLeft || !vocalsRight || !inLeft || !inRight || !outLeft || !outRight) {
            [log appendFormat:@"%@: not enough memory, skipped\n", label];
            free(vocalsLeft); free(vocalsRight); free(inLeft); free(inRight); free(outLeft); free(outRight);
            continue;
        }
        double total = 0, slowest = 0;
        int count = 0, expected = (int)((frames + kSGSingEngineHop - 1) / kSGSingEngineHop);
        NSString *stopped = nil;
        uint64_t previousEnd = 0;
        for (uint64_t at = 0;; at += kSGSingEngineHop) {
            NSProcessInfoThermalState heat = NSProcessInfo.processInfo.thermalState;
            if (heat >= NSProcessInfoThermalStateSerious) {
                stopped = [NSString stringWithFormat:@"stopped, the iPhone is hot (thermal %s)", SGSingThermalName()];
                break;
            }
            for (uint64_t i = 0; i < window; i++) {
                inLeft[i] = at + i < frames ? clip->left[at + i] : 0;
                inRight[i] = at + i < frames ? clip->right[at + i] : 0;
            }
            CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
            NSError *separateError = nil;
            BOOL separated;
            @autoreleasepool {
                separated = [separator separateLeft:inLeft right:inRight vocalsLeft:outLeft vocalsRight:outRight error:&separateError];
            }
            double took = (CFAbsoluteTimeGetCurrent() - began) * 1000;
            if (!separated) {
                stopped = [NSString stringWithFormat:@"failed (%@)", separateError.localizedDescription ?: @"the model failed"];
                break;
            }
            // The engine's join: the part this window shares with the one before is crossfaded in a straight line.
            for (uint64_t i = 0; i < window && at + i < frames; i++) {
                float l = isfinite(outLeft[i]) ? outLeft[i] : 0, r = isfinite(outRight[i]) ? outRight[i] : 0;
                uint64_t position = at + i;
                float a = position < previousEnd ? (float)(position - at) / (float)(previousEnd - at) : 1;
                vocalsLeft[position] = vocalsLeft[position] * (1 - a) + l * a;
                vocalsRight[position] = vocalsRight[position] * (1 - a) + r * a;
            }
            previousEnd = at + window;
            total += took;
            slowest = MAX(slowest, took);
            count++;
            [self show:[log stringByAppendingFormat:@"%@: window %d of %d, %.0f ms (thermal %s)", label, count, expected, took, SGSingThermalName()]];
            if (at + window >= frames) break;
        }
        double average = count ? total / count : 0;
        float level = UIDevice.currentDevice.batteryLevel;
        NSString *battery = level < 0 ? @"unknown" : [NSString stringWithFormat:@"%.0f%%", level * 100];
        NSString *line = [NSString stringWithFormat:@"%@: %d windows, average %.0f ms, slowest %.0f ms, busy %.0f%% of the %.0f ms hop, thermal %s, battery %@, warm-up %.1f s",
                          label, count, average, slowest, average / hopMS * 100, hopMS, SGSingThermalName(), battery, warm];
        if (stopped) line = [line stringByAppendingFormat:@"; %@", stopped];
        SGLog(@"sing: compare: %@", line);
        [log appendFormat:@"%@\n", line];
        // A model that stopped part way leaves its vocals partly empty, so nothing is written for it.
        if (!stopped) {
            NSURL *vocalsURL = [folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@ vocals %@.wav", base, compareTag(index)]];
            if (writeWAV(vocalsURL, vocalsLeft, vocalsRight, NULL, NULL, frames)) [made addObject:vocalsURL];
            if (backing) {
                NSURL *backingURL = [folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@ backing %@.wav", base, compareTag(index)]];
                if (writeWAV(backingURL, clip->left, clip->right, vocalsLeft, vocalsRight, frames)) [made addObject:backingURL];
            }
        }
        free(vocalsLeft); free(vocalsRight); free(inLeft); free(inRight); free(outLeft); free(outRight);
        separator = nil;
        model = nil;
        if (stopped && NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious) break;
    }
    [log appendFormat:@"\n%lu files ready to share.", (unsigned long)made.count];
    [self show:log];
    return made;
}

@end

UIViewController *SGSingCompareController(void) {
    return [SGSingComparePage new];
}
