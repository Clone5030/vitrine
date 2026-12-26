// The files are in Application Support/Vitrine/Logos (SGRLogoPicture.h), named by the id; artists and albums share the
// folder and the settings, as Spotify's ids do not repeat between them.
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "SGRLogoEditor.h"
#import "SGRLogoMotion.h"

static SGRLogoFiles *filesOf(NSString *itemID) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[SGRLogoFiles alloc] initWithFolder:[support URLByAppendingPathComponent:@"Vitrine/Logos" isDirectory:YES] name:itemID];
}

BOOL SGRHasLogo(NSString *itemID) {
    return [NSFileManager.defaultManager fileExistsAtPath:filesOf(itemID).picture.path];
}

#pragma mark - the looks

static NSString *const kLooksKey = @"spotifyglass.redesign.logo.looks";
// The ids a version before the editor drew in white; one of them with no look of its own still is.
static NSString *const kWhiteKey = @"spotifyglass.redesign.artist.logo.white";

static SGRLogoLook lookOf(NSString *itemID) {
    NSDictionary *stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:kLooksKey][itemID];
    SGRLogoLook look = SGRLogoLookFrom(stored);
    if (!stored && [SGArray(kWhiteKey) containsObject:itemID]) look.color = 0xFFFFFF;
    return look;
}

// nil forgets it.
static void setLook(NSString *itemID, NSDictionary *look) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *looks = [[store dictionaryForKey:kLooksKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    looks[itemID] = look.count ? look : nil;
    [store setObject:looks.count ? looks : nil forKey:kLooksKey];
    NSArray *white = SGArray(kWhiteKey);
    if ([white containsObject:itemID]) {
        NSMutableArray *others = [white mutableCopy];
        [others removeObject:itemID];
        [store setObject:others.count ? others : nil forKey:kWhiteKey];
    }
    SGPrefsChanged();
}

#pragma mark - in the header

void SGRLoadLogo(NSString *itemID, void (^done)(SGRLogo *logo)) {
    SGRLogoFiles *files = filesOf(itemID);
    SGRLogoLook look = lookOf(itemID);
    UIColor *accent = SGRAccent();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SGRLogo *logo = SGRLogoMake(files, look, accent);
        dispatch_async(dispatch_get_main_queue(), ^{ done(logo); });
    });
}

// The header the editor draws in, where an answer the page still waited for (Apple Music's logo) would take its place.
static __weak SGRHeaderInfo *sg_edited;

void SGRShowLogo(SGRHeaderInfo *info, SGRLogo *logo) {
    if (info != sg_edited) SGRDrawLogo(info, logo);
}

void SGRDrawLogo(SGRHeaderInfo *info, SGRLogo *logo) {
    if (!info) return;
    if (!logo) {
        // The image view is made for a first logo; without one there is nothing to stop.
        if ([info.titleView isKindOfClass:UIImageView.class]) SGRPlayLogo(info.titleImageView, nil, nil);
        return [info showTitleImage:nil];
    }
    info.titleImageScale = logo.size;
    info.titleImagePlace = logo.place;
    [info showTitleImage:logo.still];
    SGRPlayLogo(info.titleImageView, logo.frames, logo.still);
}

#pragma mark - picking

static __weak UIViewController *sg_editor;   // the one there is at a time
static NSUInteger sg_asked;                  // counts the picks and edits: a pick Photos is still fetching is dropped by a later one

static void edit(NSString *itemID, SGRHeaderInfo *info, SGRLogoFiles *files, SGRLogoLook look, void (^closed)(SGRLogoLook, BOOL)) {
    sg_asked++;
    sg_edited = info;
    sg_editor = SGRPresentLogoEditor(info, files, look, ^(SGRLogoLook kept, BOOL keep) {
        sg_edited = nil;
        closed(kept, keep);
    });
}

static UIAlertController *notice(NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Picture Not Used") message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    return alert;
}

// Reads the picked file into files of its own, in the temporary folder, with the editor already up and waiting for them.
// The logo there is stays until the editor's checkmark.
static void take(NSURL *picked, NSString *itemID, SGRHeaderInfo *info, void (^changed)(void)) {
    SGRLogoFiles *files = [SGRLogoFiles temporary];
    static BOOL swept;
    BOOL sweep = !swept;   // what a launch that ended with the editor open left
    swept = YES;
    __block BOOL closed = NO;   // main thread; read off it between frames, where a late answer costs one frame
    edit(itemID, info, nil, SGRLogoPlainLook, ^(SGRLogoLook look, BOOL keep) {
        closed = YES;
        BOOL kept = keep && [files moveTo:filesOf(itemID)];
        if (kept) setLook(itemID, SGRLogoLookStored(look));
        else [files removeLater];
        if (keep && !kept) SGPresentAfterMenu(notice(SGL(@"The logo could not be saved. Free some space on this device and try again.")));
        changed();
    });
    __weak UIViewController *editor = sg_editor;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (sweep) [NSFileManager.defaultManager removeItemAtURL:files.picture.URLByDeletingLastPathComponent error:nil];
        SGRLogoFault fault = SGRLogoImport(picked, files, ^BOOL { return closed; });
        [NSFileManager.defaultManager removeItemAtURL:picked error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (closed) return [files removeLater];
            SGRLogoEditorTake(editor, fault ? nil : files, fault == SGRLogoFaultTooLarge
                ? SGL(@"This picture is too large, or moves for too long. Pick a smaller or a shorter one.")
                : SGL(@"This file could not be read as a picture. Pick another one."));
        });
    });
}

@interface SGRLogoPicker : NSObject <PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^picked)(NSURL *file);   // a copy that is the receiver's to remove
@end

@implementation SGRLogoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    // The first type is the file's own; asked for any picture, Photos may hand over a still copy.
    NSString *type = UTTypeImage.identifier;
    for (NSString *each in provider.registeredTypeIdentifiers) {
        if (![[UTType typeWithIdentifier:each] conformsToType:UTTypeImage]) continue;
        type = each;
        break;
    }
    void (^picked)(NSURL *) = self.picked;
    [provider loadFileRepresentationForTypeIdentifier:type completionHandler:^(NSURL *file, NSError *error) {
        // The file is there only inside this handler.
        NSURL *own = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (!file || ![NSFileManager.defaultManager copyItemAtURL:file toURL:own error:nil]) {
            SGLog(@"redesign logo: pick not read: %@ %ld", error.domain, (long)error.code);
            dispatch_async(dispatch_get_main_queue(), ^{
                SGPresentAfterMenu(notice(SGL(@"This file could not be read as a picture. Pick another one.")));
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ picked(own); });
    }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.firstObject) self.picked(urls.firstObject);
}

@end

static void pick(BOOL fromFiles, void (^picked)(NSURL *file)) {
    sg_asked++;
    static SGRLogoPicker *delegate;
    if (!delegate) delegate = [SGRLogoPicker new];
    delegate.picked = picked;
    UIViewController *controller;
    if (fromFiles) {
        UIDocumentPickerViewController *documents = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];
        documents.delegate = delegate;
        controller = documents;
    } else {
        PHPickerConfiguration *configuration = [PHPickerConfiguration new];
        configuration.filter = PHPickerFilter.imagesFilter;
        configuration.selectionLimit = 1;
        configuration.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
        PHPickerViewController *photos = [[PHPickerViewController alloc] initWithConfiguration:configuration];
        photos.delegate = delegate;
        controller = photos;
    }
    SGPresentDark(controller);
    SGPresentAfterMenu(controller);
}

UIMenu *SGRLogoMenu(NSString *itemID, SGRHeaderInfo *info, void (^changed)(void)) {
    if (sg_editor) return nil;
    __weak SGRHeaderInfo *weakInfo = info;
    // Photos can take its time over a picture from iCloud: by then the page may be gone, or the user on to something else.
    void (^(^wanted)(void))(NSURL *) = ^{
        NSUInteger asked = sg_asked + 1;
        return ^(NSURL *file) {
            if (asked == sg_asked && !sg_editor && weakInfo.window) take(file, itemID, weakInfo, changed);
            else [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        };
    };
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    BOOL has = SGRHasLogo(itemID);
    if (has) {
        [actions addObject:[UIAction actionWithTitle:SGL(@"Edit logo") image:[UIImage systemImageNamed:@"slider.horizontal.3"] identifier:nil handler:^(UIAction *action) {
            edit(itemID, weakInfo, filesOf(itemID), lookOf(itemID), ^(SGRLogoLook look, BOOL keep) {
                if (keep) setLook(itemID, SGRLogoLookStored(look));
                changed();
            });
        }]];
    }
    [actions addObject:[UIAction actionWithTitle:SGL(@"Choose logo") image:[UIImage systemImageNamed:@"photo"] identifier:nil
                                         handler:^(UIAction *action) { pick(NO, wanted()); }]];
    [actions addObject:[UIAction actionWithTitle:SGL(@"Choose logo from Files") image:[UIImage systemImageNamed:@"folder"] identifier:nil
                                         handler:^(UIAction *action) { pick(YES, wanted()); }]];
    if (has) {
        UIAction *remove = [UIAction actionWithTitle:SGL(@"Remove logo") image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
            [filesOf(itemID) discard];
            setLook(itemID, nil);
            changed();
        }];
        remove.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:remove];
    }
    return [UIMenu menuWithChildren:actions];
}
