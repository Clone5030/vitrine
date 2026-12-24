#import "OfflineLibraryUI.h"
#import "OfflineLibraryCatalog.h"
#import "OfflineLibraryExport.h"
#import "OfflineLibraryDelete.h"
#import "SpotifyCacheClear.h"
#import "TrackExport.h"
#import "OfflineLibraryPackage.h"
#import "../Artwork/ArtistArtworkLoader.h"
#import "OfflineLibrarySelection.h"
#import "OfflineLibraryChrome.h"
#import "OfflineLibraryProgress.h"
#import "OfflineBackup.h"
#import "DiagnosticTrace.h"
#import "../UI/ArtistDownloadComponents.h"
#import "../UI/ArtistListAppearance.h"
#import "PixiePageController.h"
#import "VitrineLook.h"
#import "Localization.h"
#import "PixieFeedback.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const SAPOfflineUnknownArtist = @"Unknown artist";
#ifdef SAP_TESTING
// The refresh fixture runs this file's state methods on the host without Vitrine's tables or haptics.
static NSString *SAPT(NSString *english) {return english;}
static void SAPPlayResultFeedback(BOOL failure) {}
#endif
static NSString * const SAPOfflineUnknownAlbum = @"Unknown album";
static NSString *SAPOfflineString(id value, NSString *fallback) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : fallback;
}
// The unknown names double as grouping keys, so they are translated only when shown.
static NSString *SAPOfflineShownName(NSString *name) {
    return [name isEqual:SAPOfflineUnknownArtist] || [name isEqual:SAPOfflineUnknownAlbum] ? SAPT(name) : name;
}
static NSString *SAPOfflineArtistKey(NSDictionary *row) {
    NSString *uri = SAPOfflineString(row[@"artist_uri"], @"");
    return uri.length ? uri : [NSString stringWithFormat:@"%@|%@", SAPOfflineString(row[@"artist_name"], SAPOfflineUnknownArtist), SAPOfflineString(row[@"uri"], @"")];
}
static NSString *SAPOfflineReleaseKey(NSDictionary *row) {
    NSString *uri = SAPOfflineString(row[@"album_uri"], @"");
    return uri.length ? uri : [NSString stringWithFormat:@"%@|%@", SAPOfflineString(row[@"album_name"], SAPOfflineUnknownAlbum), SAPOfflineString(row[@"uri"], @"")];
}

@class SAPOfflineLibraryController,SAPOfflineArtworkCell;
// Delete and export fall back to the URI when a track has no name; never show one.
static NSString *SAPOfflineTrackName(id name) {
    NSString *text=SAPOfflineString(name,@"");
    return text.length && ![text hasPrefix:@"spotify:"] ? text : SAPT(@"Unknown track");
}
// Category names double as section keys, so they are translated only when shown.
static NSString *SAPOfflineShownCategory(NSString *category) {
    return [@[@"Albums",@"EPs",@"Singles",@"Compilations"]containsObject:category] ? SAPT(category) : category;
}
static NSString *SAPOfflineTrackCount(NSUInteger count) {
    return count==1 ? SAPT(@"1 track") : [NSString stringWithFormat:SAPT(@"%lu tracks"),(unsigned long)count];
}
@interface SAPOfflineLibraryState : NSObject <UIDocumentPickerDelegate>
@property(nonatomic,weak) SAPOfflineLibraryController *root;
@property(nonatomic) BOOL originalToolbarHidden;
@property(nonatomic) NSUInteger loadCompleted,loadTotal;
@property(nonatomic,weak) UINavigationController *navigation;
@property(nonatomic,copy) NSArray<NSDictionary *> *tracks;
@property(nonatomic,copy) NSArray<NSDictionary *> *artists;
@property(nonatomic,strong) NSMutableSet<NSString *> *selectedURIs,*selectedArtistKeys;
@property(nonatomic,copy) dispatch_block_t catalogCancel;
@property(nonatomic,strong) NSProgress *exportProgress;
@property(nonatomic,strong) NSProgress *deleteProgress;
@property(nonatomic,copy) NSDictionary *deleteEvent;
@property(nonatomic,strong) NSURL *pendingPackage;
@property(nonatomic,strong) SAPOfflineLibraryProgress *progressModel;
@property(nonatomic,copy) NSArray<NSDictionary *> *pendingFailures;
@property(nonatomic) BOOL pendingSave;
@property(nonatomic) BOOL selecting;
@property(nonatomic) BOOL dismissed;
@property(nonatomic) BOOL exportCancelled;
@property(nonatomic) NSUInteger catalogGeneration;
- (void)load;
- (void)refresh;
- (void)beginExport:(NSArray<NSDictionary *> *)rows zip:(BOOL)zip save:(BOOL)save;
- (void)appendExportRows:(NSArray<NSDictionary *> *)rows;
- (void)deleteRows:(NSArray<NSDictionary *> *)rows;
- (void)cancelWork;
- (void)refreshSelection;
- (void)refreshProgress;
- (void)reviewPackage;
- (void)releasePendingPackage;
@end

@interface SAPOfflineLibraryController : SAPPixiePageController
+ (NSArray<NSDictionary *> *)artistRowsForTracks:(NSArray<NSDictionary *> *)tracks;
@property(nonatomic,strong) SAPOfflineLibraryState *state;
@property(nonatomic,copy) NSArray<NSDictionary *> *scope;
@property(nonatomic,copy) NSString *pageTitle;
@property(nonatomic) NSInteger level; // 0 artists, 1 artist releases grouped by category, 2 tracks
@property(nonatomic,copy) NSString *category;
@property(nonatomic,copy) NSString *artistKey;
@property(nonatomic,copy) NSString *releaseKey;
@property(nonatomic,copy) NSArray<NSDictionary *> *releaseSections;
@property(nonatomic,strong) UIBarButtonItem *selectButton,*exportButton;
@property(nonatomic,strong) UIBarButtonItem *deleteButton;
@property(nonatomic,strong) UIMenu *exportMenu;
@property(nonatomic,strong) UIView *loadingBackground;
@property(nonatomic,strong) UIToolbar *exportToolbar;
@property(nonatomic,strong) NSLayoutConstraint *exportToolbarBottom;
@property(nonatomic,strong) NSArray<NSLayoutConstraint *> *exportToolbarConstraints;
@property(nonatomic,strong) SAPOfflineLibraryChrome *bottomChrome;
@property(nonatomic) CGFloat baseBottomInset,appliedBottomInset;
@property(nonatomic) BOOL updatingBottomControls,updatingProgressPanel;
@property(nonatomic,strong) UIView *progressHeader,*progressPanel;
@property(nonatomic,strong) UILabel *progressTitle,*progressDetail;
@property(nonatomic,strong) UIProgressView *progressBar;
@property(nonatomic,weak) SAPOfflineLibraryProgress *displayedProgressModel;
@property(nonatomic,strong) UIButton *progressAction,*progressShareAction;
@property(nonatomic,strong) UIStackView *progressButtons;
@property(nonatomic,copy) NSString *progressMeasureKey;
@property(nonatomic) CGFloat progressHeight;
@property(nonatomic,strong) UILabel *loadingLabel;
@property(nonatomic,strong) UIActivityIndicatorView *loadingSpinner;
@property(nonatomic,strong) UITableViewDiffableDataSource<NSString *,NSString *> *catalogDataSource;
@property(nonatomic,copy) NSDictionary<NSString *,NSDictionary *> *catalogItems;
@property(nonatomic,copy) NSDictionary<NSString *,NSString *> *catalogCategories;
@property(nonatomic) NSUInteger snapshotGeneration;
- (void)applyCatalogSnapshot;
- (UITableViewCell *)catalogCellForTable:(UITableView *)table identifier:(NSString *)identifier;
- (void)configureCell:(SAPArtistReleaseCell *)base identifier:(NSString *)identifier;
- (void)updateToolbar;
- (void)updateBottomControls;
- (void)updateProgressPanel;
- (void)layoutProgressPanel:(BOOL)insert;
- (void)refreshSelection;
- (NSArray<NSDictionary *> *)newExportRows;
- (void)updateLoading;
- (void)configureCell:(SAPArtistReleaseCell *)cell atIndexPath:(NSIndexPath *)path;
- (void)configureIndicator:(SAPOfflineArtworkCell *)cell rows:(NSArray<NSDictionary *> *)rows;
- (NSArray<NSDictionary *> *)buildReleaseSections;
@end

@interface SAPOfflineArtworkCell : SAPArtistReleaseCell
@property(nonatomic,copy) NSString *imageIdentity,*artworkURL;
@end
@implementation SAPOfflineArtworkCell
- (void)prepareForReuse {
    [super prepareForReuse];self.imageIdentity=nil;self.artworkURL=nil;
}
@end

@implementation SAPOfflineLibraryState
- (instancetype)init {
    if ((self = [super init])) {
        self.selectedURIs = NSMutableSet.set;self.selectedArtistKeys=NSMutableSet.set;
        self.tracks=SAPOfflineLibraryCachedTracks();
        if(self.tracks)self.artists=[SAPOfflineLibraryController artistRowsForTracks:self.tracks];
    }
    return self;
}
- (void)load {
    self.dismissed = NO; self.loadCompleted=0;self.loadTotal=0;
    if (self.catalogCancel) { self.catalogCancel(); self.catalogCancel = nil; }
    NSUInteger generation = ++self.catalogGeneration;
    SAPOfflineLibraryController *root=self.root;
    root.title=SAPT(@"Downloaded tracks");
    __weak typeof(self) weakSelf = self;
    self.catalogCancel = SAPFetchOfflineLibrary(^(NSUInteger done, NSUInteger total) {
        SAPOfflineLibraryState *self = weakSelf; if (!self || self.dismissed || generation != self.catalogGeneration) return;
        self.loadCompleted=done;self.loadTotal=total;if(!self.tracks)[self.root updateLoading];
    }, ^(NSArray<NSDictionary *> *tracks, NSString *error) {
        SAPOfflineLibraryState *self = weakSelf; if (!self || self.dismissed || generation != self.catalogGeneration) return;
        self.catalogCancel = nil;
        self.root.title=SAPT(@"Downloaded tracks");
        if (!tracks) {
            [self refresh];
            [self showMessage:SAPT(@"Couldn’t load your downloaded tracks.") detail:nil];
            return;
        }
        BOOL changed=![self.tracks isEqualToArray:tracks];
        self.tracks = tracks;
        if(changed)self.artists = [SAPOfflineLibraryController artistRowsForTracks:tracks];
        NSMutableSet *available = NSMutableSet.set;
        for (NSDictionary *row in tracks) if ([row[@"uri"] isKindOfClass:NSString.class]) [available addObject:row[@"uri"]];
        [self.selectedURIs intersectSet:available];
        if(self.selecting)for(NSDictionary *row in tracks)if([self.selectedArtistKeys containsObject:SAPOfflineArtistKey(row)])[self.selectedURIs addObject:row[@"uri"]];
        if(changed)[self refresh];else{[self.root updateLoading];[self refreshSelection];}
        if (error.length) [self showMessage:SAPT(@"Some track details couldn’t be loaded.") detail:nil];
    });
    [root updateLoading];
}
// The library's pages: those on the stack, and the root while it stands inside another page.
- (NSArray<UIViewController *> *)pages {
    NSArray *stack=self.navigation.viewControllers?:@[];
    return self.root && ![stack containsObject:self.root]?[stack arrayByAddingObject:self.root]:stack;
}
- (void)refresh {
    NSMutableDictionary *byURI=NSMutableDictionary.dictionary,*byArtist=NSMutableDictionary.dictionary;
    for(NSDictionary *row in self.tracks)byURI[row[@"uri"]]=row;
    for(NSDictionary *artist in self.artists)byArtist[artist[@"key"]]=artist;
    for(UIViewController *controller in self.pages) {
        if([controller isKindOfClass:SAPOfflineLibraryController.class]) {
            SAPOfflineLibraryController *page=(id)controller;
            if(page.level>0&&self.tracks) {
                NSDictionary *artist=byArtist[page.artistKey],*survivor=nil;
                for(NSDictionary *old in page.scope) {
                    NSDictionary *row=byURI[old[@"uri"]];
                    if(row && (!artist || [SAPOfflineArtistKey(row)isEqual:page.artistKey])){survivor=row;break;}
                }
                // A cached metadata failure used a per-track fallback identity.
                // Follow the surviving track when hydration recovers its real
                // artist/release instead of blanking the page the user opened.
                if(!artist && survivor){page.artistKey=SAPOfflineArtistKey(survivor);artist=byArtist[page.artistKey];}
                if(page.level==2 && survivor) {
                    BOOL releaseExists=NO;
                    for(NSDictionary *row in artist[@"tracks"])if([SAPOfflineReleaseKey(row)isEqual:page.releaseKey]){releaseExists=YES;break;}
                    if(!releaseExists)page.releaseKey=SAPOfflineReleaseKey(survivor);
                }
                NSMutableArray *scope=NSMutableArray.array;
                for(NSDictionary *row in artist[@"tracks"])if(page.level==1||[SAPOfflineReleaseKey(row)isEqual:page.releaseKey])[scope addObject:row];
                page.scope=scope;
                if(page.level==1){page.releaseSections=[page buildReleaseSections];if(artist)page.pageTitle=artist[@"name"];}
                else if(scope.count)page.pageTitle=scope.firstObject[@"album_name"];
                if(page.pageTitle.length)page.title=SAPOfflineShownName(page.pageTitle);
            }
            if(page.isViewLoaded){[page applyCatalogSnapshot];[page updateLoading];[page updateToolbar];}
        }
    }
}
- (void)refreshSelection {
    for(UIViewController *controller in self.pages)
        if([controller isKindOfClass:SAPOfflineLibraryController.class] && controller.isViewLoaded)[(SAPOfflineLibraryController *)controller refreshSelection];
}
- (void)refreshProgress {
    for(UIViewController *controller in self.pages)
        if([controller isKindOfClass:SAPOfflineLibraryController.class] && controller.isViewLoaded) {
            SAPOfflineLibraryController *page=(id)controller;[page updateToolbar];
            if(page.level==2)for(NSIndexPath *path in page.tableView.indexPathsForVisibleRows)
                if(path.row>=0&&(NSUInteger)path.row<page.scope.count)[page configureIndicator:(id)[page.tableView cellForRowAtIndexPath:path] rows:@[page.scope[path.row]]];
        }
}
// A failure with nothing to choose: a banner, not an alert. `detail` is a second sentence, already in the app language.
- (void)showMessage:(NSString *)title detail:(NSString *)detail {
    if(self.dismissed || !self.navigation.topViewController.viewIfLoaded.window)return;
    SAPShowBanner(detail.length?[NSString stringWithFormat:@"%@ %@",title,detail]:title,YES);
}
// After a deletion Spotify keeps the files of removed downloads in its cache. The button runs Spotify's
// own "Clear cache" (Storage.DeleteUnlockedItems); downloads that are still active are never touched.
// This offer is the only way into it, so choosing the button is the confirmation.
- (void)showDeleted:(NSString *)title detail:(NSString *)detail {
    if(self.dismissed || !self.navigation.topViewController.viewIfLoaded.window)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf=self;
    [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"Not now") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"Clear Spotify cache") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){[weakSelf clearSpotifyCache];}]];
    alert.preferredAction=alert.actions.lastObject;
    SAPPresentAlert(self.navigation.topViewController,alert);
}
- (void)clearSpotifyCache {
    __weak typeof(self) weakSelf=self;
    SAPClearSpotifyCache(^(NSDictionary *result,NSString *error){
        SAPOfflineLibraryState *self=weakSelf;if(!self||self.dismissed)return;
        if(error.length){[self showMessage:SAPT(@"Couldn’t clear Spotify’s cache.") detail:SAPT(error)];return;}
        unsigned long long freed=[result[@"freed_bytes"]unsignedLongLongValue];
        NSString *text=!result[@"freed_bytes"]?SAPT(@"Cleared Spotify’s cache."):!freed?SAPT(@"Spotify’s cache was already clear."):
            [NSString stringWithFormat:SAPT(@"Cleared Spotify’s cache and freed %@."),[NSByteCountFormatter stringFromByteCount:(long long)freed countStyle:NSByteCountFormatterCountStyleFile]];
        SAPShowBanner(text,NO);
    });
}
- (void)cancelWork {
    self.dismissed = YES;
    self.catalogGeneration++;
    if (self.catalogCancel) { self.catalogCancel(); self.catalogCancel = nil; }
    if (self.exportProgress && !self.exportProgress.finished) [self.exportProgress cancel];
    [self.deleteProgress cancel];
    [self releasePendingPackage];
}
- (void)appendExportRows:(NSArray<NSDictionary *> *)rows {
    if(self.dismissed || self.exportCancelled || !self.exportProgress || self.deleteProgress || self.pendingPackage)return;
    NSUInteger added=SAPAppendOfflineLibrarySelection(self.exportProgress,rows);
    if(!added)return;
    SAP_TRACE("offline_library","library_export_extended",0,(@{@"added_tracks":@(added)}));
    self.selecting=NO;[self.selectedURIs removeAllObjects];[self.selectedArtistKeys removeAllObjects];[self refreshSelection];[self refreshProgress];
}
- (void)beginExport:(NSArray<NSDictionary *> *)rows zip:(BOOL)zip save:(BOOL)save {
    if(self.exportProgress || self.deleteProgress)return;
    // A finished export waits for Done only so its package can still be shared or
    // saved. Starting the next selection is the same decision as pressing Done.
    if(self.pendingPackage)[self releasePendingPackage];
    self.exportCancelled=NO;self.selecting=NO;[self.selectedURIs removeAllObjects];[self.selectedArtistKeys removeAllObjects];
    self.pendingSave=save;self.progressModel=[[SAPOfflineLibraryProgress alloc]initWithTracks:rows];
    SAP_TRACE("offline_library","library_export_started",0,(@{@"tracks":@(rows.count),@"zip":@(zip),@"save_to_files":@(save),@"format":SAPAudioExportFormat()}));
    [self refreshSelection];[self refreshProgress];
    __weak typeof(self) weakSelf=self;
    self.exportProgress=SAPExportOfflineLibrarySelectionWithEvents(rows,zip,^(NSDictionary *event){
        SAPOfflineLibraryState *self=weakSelf;if(!self || self.dismissed)return;
        SAP_TRACE("offline_library","library_export_event",0,event);
        if(self.exportCancelled)return;
        [self.progressModel applyEvent:event];[self refreshProgress];
    },^(NSURL *package,NSArray<NSDictionary *> *failures,NSString *error){
        SAPOfflineLibraryState *self=weakSelf;if(!self){if(package)SAPReleaseOfflineLibraryPackage(package);return;}
        self.exportProgress=nil;
        if(self.exportCancelled || self.dismissed){if(package)SAPReleaseOfflineLibraryPackage(package);self.exportCancelled=NO;[self refreshProgress];return;}
        if(!package){[self refreshProgress];[self showMessage:SAPT(@"Export failed.") detail:SAPT(error.length?error:@"No files could be prepared.")];return;}
        self.pendingPackage=package;self.pendingFailures=failures;[self refreshProgress];SAPPlayResultFeedback(failures.count>0);
        if(!self.navigation.topViewController.presentedViewController)[self reviewPackage];
    });
    [self refreshProgress];
}
- (void)reviewPackage {
    if(self.deleteProgress)return;
    NSURL *package=self.pendingPackage;if(!package || self.navigation.topViewController.presentedViewController)return;
    if(self.pendingFailures.count) {
        NSMutableArray *names=NSMutableArray.array;
        for(NSDictionary *failure in [self.pendingFailures subarrayWithRange:NSMakeRange(0,MIN((NSUInteger)5,self.pendingFailures.count))])
            [names addObject:SAPOfflineTrackName(failure[@"name"])];
        NSUInteger count=self.pendingFailures.count;
        NSString *title=count==1?SAPT(@"1 track couldn’t be exported"):[NSString stringWithFormat:SAPT(@"%lu tracks couldn’t be exported"),(unsigned long)count];
        NSString *detail=[NSString stringWithFormat:@"%@%@\n\n%@",[names componentsJoinedByString:@", "],count>5?@", …":@"",SAPT(@"Continue with the other tracks?")];
        UIAlertController *summary=[UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];__weak UIAlertController *weakSummary=summary;
        [summary addAction:[UIAlertAction actionWithTitle:SAPT(@"Continue") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){
            dispatch_block_t deliver=^{self.pendingFailures=nil;[self deliverPackage:package save:self.pendingSave];};
            if(weakSummary.presentingViewController)[weakSummary dismissViewControllerAnimated:YES completion:deliver];else deliver();
        }]];
        [summary addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a){[self releasePendingPackage];}]];
        SAPPresentAlert(self.navigation.topViewController,summary);
    }else[self deliverPackage:package save:self.pendingSave];
}
- (void)deliverPackage:(NSURL *)package save:(BOOL)save {
    SAP_TRACE("offline_library","library_delivery_presented",0,(@{@"save_to_files":@(save)}));
    if (save) {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[package] asCopy:YES];
        picker.delegate = self;
        [self.navigation.topViewController presentViewController:picker animated:YES completion:nil];
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[package] applicationActivities:nil];
    activity.completionWithItemsHandler = ^(__unused UIActivityType type, __unused BOOL completed, __unused NSArray *items, __unused NSError *error) { [self refreshProgress]; };
    UIPopoverPresentationController *popover = activity.popoverPresentationController;
    popover.sourceView=self.navigation.topViewController.view;
    CGRect bounds=popover.sourceView.bounds;popover.sourceRect=CGRectMake(CGRectGetMidX(bounds),CGRectGetMaxY(bounds)-popover.sourceView.safeAreaInsets.bottom-1,1,1);
    [self.navigation.topViewController presentViewController:activity animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { [self refreshProgress]; }
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { [self refreshProgress]; }
- (void)releasePendingPackage {
    if(self.pendingPackage)SAPReleaseOfflineLibraryPackage(self.pendingPackage);
    self.pendingPackage=nil;self.pendingFailures=nil;self.progressModel=nil;[self refreshProgress];
}
- (void)deleteRows:(NSArray<NSDictionary *> *)rows {
    if(!rows.count||self.deleteProgress||self.exportProgress||self.dismissed)return;
    // A scan started before deletion must not restore removed rows.
    self.catalogGeneration++;
    if(self.catalogCancel){self.catalogCancel();self.catalogCancel=nil;}
    NSArray *selection=[rows copy];__weak typeof(self) weakSelf=self;self.deleteEvent=nil;
    self.deleteProgress=SAPDeleteOfflineLibrarySelection(selection,^(NSDictionary *event){
        SAPOfflineLibraryState *self=weakSelf;if(!self||self.dismissed)return;
        self.deleteEvent=event;[self refreshProgress];
    },^(NSArray<NSDictionary *> *results,NSString *error){
        SAPOfflineLibraryState *self=weakSelf;if(!self)return;self.deleteProgress=nil;self.deleteEvent=nil;if(self.dismissed)return;
        if([error isEqual:SAPOfflineLibraryDeleteBusyError]) {
            // Nothing was sent to Spotify and nothing changed: keep the list and selection for a retry.
            [self refreshProgress];
            [self showMessage:SAPT(@"Some of these tracks are still downloading.") detail:SAPT(@"Wait for the download to finish, or cancel it, then try again.")];
            return;
        }
        // The results' detail is for the trace. The user gets counts and one reason per kind of track kept.
        NSUInteger deleted=0,held=0,unconfirmed=0;
        for(NSDictionary *result in results) {
            if([result[@"offline_removed"]isEqual:@YES])deleted++;else if([result[@"held_by_collection"]isEqual:@YES])held++;else unconfirmed++;
        }
        self.tracks=SAPOfflineLibraryRemainingTracks(self.tracks,selection,results);SAPUpdateOfflineLibraryCachedTracks(self.tracks);self.artists=[SAPOfflineLibraryController artistRowsForTracks:self.tracks];
        self.selecting=NO;[self.selectedURIs removeAllObjects];[self.selectedArtistKeys removeAllObjects];[self refresh];
        NSString *cache=SAPT(@"Spotify keeps their files in its cache until you clear it.");
        if(deleted==selection.count&&!error.length){
            [self showDeleted:deleted==1?SAPT(@"1 track deleted"):[NSString stringWithFormat:SAPT(@"%lu tracks deleted"),(unsigned long)deleted] detail:cache];return;
        }
        NSString *title=[NSString stringWithFormat:SAPT(@"Deleted %lu of %lu tracks"),(unsigned long)deleted,(unsigned long)selection.count];
        NSMutableArray *reasons=NSMutableArray.array;
        if(held)[reasons addObject:held==1?SAPT(@"1 track was kept because its album or playlist download also has tracks you didn’t select."):
            [NSString stringWithFormat:SAPT(@"%lu tracks were kept because their album or playlist download also has tracks you didn’t select."),(unsigned long)held]];
        // A failure before Spotify was asked returns no results: every selected track counts as not removed.
        if(selection.count>deleted+held+unconfirmed)unconfirmed=selection.count-deleted-held;
        if(unconfirmed)[reasons addObject:unconfirmed==1?SAPT(@"Spotify didn’t confirm that 1 track was removed."):
            [NSString stringWithFormat:SAPT(@"Spotify didn’t confirm that %lu tracks were removed."),(unsigned long)unconfirmed]];
        // Nothing left Spotify's downloads, so there is no cache to clear: a banner with the first reason (it shows 3 lines).
        if(!deleted){[self showMessage:SAPT(@"No tracks were deleted.") detail:reasons.firstObject];return;}
        [reasons addObject:cache];
        [self showDeleted:title detail:[reasons componentsJoinedByString:@" "]];
    });
    [self refreshProgress];
}
@end

@implementation SAPOfflineLibraryController
+ (NSArray<NSDictionary *> *)artistRowsForTracks:(NSArray<NSDictionary *> *)tracks {
    NSMutableDictionary<NSString *, NSMutableArray *> *groups = NSMutableDictionary.dictionary;
    for (NSDictionary *row in tracks) { NSString *key = SAPOfflineArtistKey(row); if (!groups[key]) groups[key] = NSMutableArray.array; [groups[key] addObject:row]; }
    NSMutableArray *result = NSMutableArray.array;
    for (NSString *key in [[groups allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [SAPOfflineString(groups[a].firstObject[@"artist_name"], SAPOfflineUnknownArtist) localizedCaseInsensitiveCompare:SAPOfflineString(groups[b].firstObject[@"artist_name"], SAPOfflineUnknownArtist)]; }]) {
        NSDictionary *first = groups[key].firstObject;
        NSString *artistCover = @"";
        for (NSDictionary *row in groups[key]) { NSString *candidate = SAPOfflineString(row[@"artist_cover_url"], @""); if (candidate.length) { artistCover = candidate; break; } }
        [result addObject:@{@"key":key,@"name":SAPOfflineString(first[@"artist_name"], SAPOfflineUnknownArtist),@"artist_cover_url":artistCover,@"tracks":[groups[key] copy]}];
    }
    return result;
}
- (NSArray<NSDictionary *> *)buildReleaseSections {
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSMutableArray *> *> *categories = NSMutableDictionary.dictionary;
    NSMutableDictionary<NSString *, NSMutableDictionary *> *releaseByKey = NSMutableDictionary.dictionary;
    for (NSDictionary *row in self.scope) {
        NSString *category = SAPOfflineString(row[@"category"], @"Albums"), *key = SAPOfflineReleaseKey(row);
        if (!categories[category]) categories[category] = NSMutableDictionary.dictionary;
        if (!categories[category][key]) {
            categories[category][key] = NSMutableArray.array;
            releaseByKey[key] = [@{@"key":key,@"name":SAPOfflineString(row[@"album_name"], SAPOfflineUnknownAlbum),@"cover_url":SAPOfflineString(row[@"cover_url"], @""),@"tracks":categories[category][key]} mutableCopy];
        }
        [categories[category][key] addObject:row];
    }
    for (NSDictionary *category in categories.allValues) {
        for (NSMutableArray *tracks in category.allValues) {
            [tracks sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                NSUInteger aDisc = [a[@"disc"] unsignedIntegerValue], bDisc = [b[@"disc"] unsignedIntegerValue];
                if (aDisc != bDisc) return aDisc < bDisc ? NSOrderedAscending : NSOrderedDescending;
                NSUInteger aNumber = [a[@"number"] unsignedIntegerValue], bNumber = [b[@"number"] unsignedIntegerValue];
                if (aNumber != bNumber) return aNumber < bNumber ? NSOrderedAscending : NSOrderedDescending;
                NSComparisonResult name = [SAPOfflineString(a[@"name"], @"") localizedStandardCompare:SAPOfflineString(b[@"name"], @"")];
                if (name != NSOrderedSame) return name;
                return [SAPOfflineString(a[@"uri"], @"") compare:SAPOfflineString(b[@"uri"], @"")];
            }];
        }
    }
    NSDictionary *categoryGroups = [categories copy];
    NSArray *preferred = @[@"Albums", @"EPs", @"Singles", @"Compilations"];
    NSMutableArray *categoryNames = NSMutableArray.array;
    for (NSString *category in preferred) if (categoryGroups[category]) [categoryNames addObject:category];
    NSMutableSet *other = [NSMutableSet setWithArray:categoryGroups.allKeys]; [other minusSet:[NSSet setWithArray:categoryNames]];
    [categoryNames addObjectsFromArray:[[other allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]];
    NSMutableArray *sections = NSMutableArray.array;
    for (NSString *category in categoryNames) {
        NSMutableArray *releases = NSMutableArray.array;
        for (NSString *key in [categoryGroups[category] keysSortedByValueUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
            return [SAPOfflineString(a.firstObject[@"album_name"], SAPOfflineUnknownAlbum) localizedCaseInsensitiveCompare:SAPOfflineString(b.firstObject[@"album_name"], SAPOfflineUnknownAlbum)];
        }]) [releases addObject:releaseByKey[key]];
        [sections addObject:@{@"category":category,@"releases":[releases copy]}];
    }
    return sections;
}
- (instancetype)init {return [super initWithStyle:UITableViewStyleInsetGrouped];}
- (void)viewDidLoad {
    [super viewDidLoad];self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
    self.tableView.backgroundColor=UIColor.blackColor;self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=76;
    const SAPVitrine *look=SAPVitrineLook();if(look)look->SGDressTable(self.tableView);
    self.tableView.sectionHeaderHeight=UITableViewAutomaticDimension;self.tableView.estimatedSectionHeaderHeight=52;
    if(@available(iOS 16.0,*))self.tableView.selfSizingInvalidation=UITableViewSelfSizingInvalidationEnabled;
    self.loadingBackground=[UIView new];self.loadingBackground.backgroundColor=UIColor.blackColor;self.tableView.backgroundView=self.loadingBackground;
    self.bottomChrome=SAPOfflineLibraryChrome.new;__weak typeof(self) weakSelf=self;
    self.bottomChrome.changed=^{[weakSelf updateBottomControls];};
    self.baseBottomInset=self.appliedBottomInset=self.tableView.contentInset.bottom;
    self.exportToolbar=UIToolbar.new;self.exportToolbar.translatesAutoresizingMaskIntoConstraints=NO;
    self.exportToolbar.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
    UIToolbarAppearance *appearance=UIToolbarAppearance.new;[appearance configureWithTransparentBackground];
    self.exportToolbar.standardAppearance=appearance;self.exportToolbar.compactAppearance=appearance;
    if(@available(iOS 15.0,*))self.exportToolbar.scrollEdgeAppearance=appearance;
    self.loadingLabel=[UILabel new];self.loadingLabel.numberOfLines=0;self.loadingLabel.textAlignment=NSTextAlignmentCenter;
    self.loadingLabel.textColor=SAPSubtitleColor();self.loadingLabel.font=SAPTitleFont(UIFontTextStyleBody);self.loadingLabel.adjustsFontForContentSizeCategory=YES;
    self.loadingSpinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];self.loadingSpinner.hidesWhenStopped=YES;
    UIStackView *loading=[[UIStackView alloc]initWithArrangedSubviews:@[self.loadingLabel,self.loadingSpinner]];
    loading.axis=UILayoutConstraintAxisVertical;loading.alignment=UIStackViewAlignmentCenter;loading.spacing=12;loading.translatesAutoresizingMaskIntoConstraints=NO;
    [self.loadingBackground addSubview:loading];
    [NSLayoutConstraint activateConstraints:@[[loading.centerXAnchor constraintEqualToAnchor:self.loadingBackground.centerXAnchor],[loading.centerYAnchor constraintEqualToAnchor:self.loadingBackground.centerYAnchor],[loading.widthAnchor constraintEqualToAnchor:self.loadingBackground.widthAnchor constant:-48],[self.loadingLabel.widthAnchor constraintEqualToAnchor:loading.widthAnchor]]];
    self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
    self.selectButton=[[UIBarButtonItem alloc]initWithTitle:SAPT(@"Select") style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelection)];self.selectButton.tintColor=UIColor.whiteColor;
    self.exportButton=[[UIBarButtonItem alloc]initWithTitle:SAPT(@"Export") style:UIBarButtonItemStylePlain target:self action:nil];self.exportButton.tintColor=UIColor.whiteColor;
    self.exportMenu=[self buildExportMenu];
    self.deleteButton=[[UIBarButtonItem alloc]initWithTitle:SAPT(@"Delete") style:UIBarButtonItemStylePlain target:self action:@selector(deleteSelection)];self.deleteButton.tintColor=UIColor.systemRedColor;
    if(self.level==0) {
        UIBarButtonItem *refresh=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshCatalog)];
        self.navigationItem.rightBarButtonItems=@[self.selectButton,refresh];
    }else self.navigationItem.rightBarButtonItem=self.selectButton;
    self.catalogDataSource=[[UITableViewDiffableDataSource alloc]initWithTableView:self.tableView cellProvider:^UITableViewCell *(UITableView *table,NSIndexPath *path,NSString *identifier){
        return [weakSelf catalogCellForTable:table identifier:identifier];
    }];
    [self applyCatalogSnapshot];[self updateToolbar];[self updateLoading];
}
- (void)applyCatalogSnapshot {
    if(!self.catalogDataSource)return;
    NSDiffableDataSourceSnapshot<NSString *,NSString *> *snapshot=NSDiffableDataSourceSnapshot.new;
    NSMutableDictionary *items=NSMutableDictionary.dictionary,*categories=NSMutableDictionary.dictionary;
    if(self.level==1) {
        for(NSDictionary *section in self.releaseSections) {
            NSString *category=section[@"category"];[snapshot appendSectionsWithIdentifiers:@[category]];
            for(NSDictionary *release in section[@"releases"]) {
                // A partial metadata row may temporarily put the same album in
                // different categories. Section-scoped identities remain unique.
                NSString *identity=[NSString stringWithFormat:@"%@|%@",category,release[@"key"]];
                items[identity]=release;categories[identity]=category;[snapshot appendItemsWithIdentifiers:@[identity] intoSectionWithIdentifier:category];
            }
        }
    }else {
        NSArray *rows=self.level==0?self.state.artists:self.scope;
        if(rows.count)[snapshot appendSectionsWithIdentifiers:@[@"library"]];
        for(NSDictionary *row in rows) {
            NSString *identity=row[self.level==0?@"key":@"uri"];items[identity]=row;
            [snapshot appendItemsWithIdentifiers:@[identity] intoSectionWithIdentifier:@"library"];
        }
    }
    NSDiffableDataSourceSnapshot *previous=self.catalogDataSource.snapshot;
    NSMutableArray *retained=NSMutableArray.array;
    for(NSString *identity in previous.itemIdentifiers)if(items[identity])[retained addObject:identity];
    if(@available(iOS 15.0,*))[snapshot reconfigureItemsWithIdentifiers:retained];
    else [snapshot reloadItemsWithIdentifiers:retained];
    // Preserve a surviving visible row's position when rows above it change.
    NSString *anchor=nil;CGFloat relativeY=0;CGPoint oldOffset=self.tableView.contentOffset;
    for(NSIndexPath *path in [self.tableView.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *identity=[self.catalogDataSource itemIdentifierForIndexPath:path];
        if(identity && items[identity]){anchor=identity;relativeY=[self.tableView rectForRowAtIndexPath:path].origin.y-oldOffset.y;break;}
    }
    self.catalogItems=items;self.catalogCategories=categories;
    NSUInteger generation=++self.snapshotGeneration;
    __weak typeof(self) weakSelf=self;
    [self.catalogDataSource applySnapshot:snapshot animatingDifferences:NO completion:^{
        SAPOfflineLibraryController *self=weakSelf;if(!self || generation!=self.snapshotGeneration)return;
        [self.tableView layoutIfNeeded];
        if(!self.tableView.dragging && !self.tableView.decelerating) {
            NSIndexPath *path=anchor?[self.catalogDataSource indexPathForItemIdentifier:anchor]:nil;
            CGFloat y=path?[self.tableView rectForRowAtIndexPath:path].origin.y-relativeY:oldOffset.y;
            CGFloat minimum=-self.tableView.adjustedContentInset.top;
            CGFloat maximum=MAX(minimum,self.tableView.contentSize.height-self.tableView.bounds.size.height+self.tableView.adjustedContentInset.bottom);
            [self.tableView setContentOffset:CGPointMake(oldOffset.x,MIN(maximum,MAX(minimum,y))) animated:NO];
        }
        [self refreshSelection];
    }];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];[self.navigationController setToolbarHidden:YES animated:NO];[self refreshSelection];
}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];[self updateBottomControls];[self layoutProgressPanel:NO];}
- (void)viewSafeAreaInsetsDidChange {[super viewSafeAreaInsetsDidChange];[self updateBottomControls];}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {[self updateBottomControls];}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];[self.bottomChrome detach];self.exportToolbar.hidden=YES;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];[self updateBottomControls];[self updateProgressPanel];
    // A second library, opened from the page this one stands in, may have deleted tracks since.
    NSArray *cached=SAPOfflineLibraryCachedTracks();
    if(self.level==0 && !self.state.catalogCancel && (!self.state.catalogGeneration || (cached && ![cached isEqualToArray:self.state.tracks])))[self.state load];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];[self.bottomChrome detach];
    [NSLayoutConstraint deactivateConstraints:self.exportToolbarConstraints?:@[]];self.exportToolbarConstraints=nil;
    [self.exportToolbar removeFromSuperview];
    // A cancelled interactive back gesture must leave the current work intact.
    // Stack removal is handled by didMoveToParentViewController:nil below.
    if(self.navigationController.isBeingDismissed) {
        [self.state cancelWork];[self.navigationController setToolbarHidden:self.state.originalToolbarHidden animated:NO];
    }
}
- (void)dealloc {[_bottomChrome detach];[_exportToolbar removeFromSuperview];if(_level==0)[_state cancelWork];}
- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    if(!parent && self.level==0) {
        [self.state cancelWork];
        [self.state.navigation setToolbarHidden:self.state.originalToolbarHidden animated:NO];
    }
}
- (void)updateLoading {
    if(!self.loadingLabel)return;
    BOOL empty=self.level==0 && !self.state.tracks.count;
    BOOL loading=empty && !self.state.tracks && self.state.catalogCancel!=nil;
    NSString *title=nil,*detail=nil;
    if(loading){title=SAPT(@"Loading downloaded tracks…");if(self.state.loadTotal)detail=[NSString stringWithFormat:SAPT(@"%lu of %lu"),(unsigned long)self.state.loadCompleted,(unsigned long)self.state.loadTotal];}
    else if(empty && self.state.tracks){title=SAPT(@"No downloaded tracks");detail=SAPT(@"Tracks you download in Spotify show up here, sorted by artist and album. To add some, download an album or a playlist in Spotify.");}
    else if(empty)title=SAPT(@"Tap Refresh to load your downloaded tracks.");
    self.loadingLabel.text=detail?[NSString stringWithFormat:@"%@\n%@",title,detail]:title;
    self.loadingLabel.hidden=!empty;
    if(loading)[self.loadingSpinner startAnimating];else[self.loadingSpinner stopAnimating];
#ifndef SAP_TESTING
    if(@available(iOS 17.0,*)) {
        UIContentUnavailableConfiguration *state=nil;
        if(empty) {
            state=loading?UIContentUnavailableConfiguration.loadingConfiguration:UIContentUnavailableConfiguration.emptyConfiguration;
            state.text=title;state.secondaryText=detail;
            if(!loading)state.image=[UIImage systemImageNamed:@"arrow.down.circle"];
        }
        self.contentUnavailableConfiguration=state;
        self.loadingLabel.hidden=YES;[self.loadingSpinner stopAnimating];
    }
#endif
}
- (void)toggleSelection {
    if(self.state.deleteProgress)return;
    self.state.selecting=!self.state.selecting;
    if(!self.state.selecting){[self.state.selectedURIs removeAllObjects];[self.state.selectedArtistKeys removeAllObjects];}
    else if(self.state.exportProgress && !self.state.exportCancelled)[self.state load];
    [self.state refreshSelection];
}
- (void)refreshCatalog {
    if(self.state.deleteProgress)return;
    [self.state load];
}
- (NSArray<NSDictionary *> *)selectedRows {
    return SAPOfflineLibrarySelection(self.scope?:self.state.tracks,self.state.selectedURIs,self.state.selecting);
}
- (NSArray<NSDictionary *> *)newExportRows {
    NSArray *rows=[self selectedRows];if(!self.state.exportProgress)return rows;
    NSMutableArray *newRows=NSMutableArray.array;
    for(NSDictionary *row in rows)if(![self.state.progressModel stateForTrackURI:row[@"uri"]])[newRows addObject:row];
    return newRows;
}
- (void)updateToolbar {
    self.selectButton.title=self.state.selecting?SAPT(@"Cancel"):SAPT(@"Select");self.selectButton.enabled=!self.state.deleteProgress&&(self.scope?:self.state.tracks).count>0;
    NSUInteger count=[self newExportRows].count;BOOL appending=self.state.exportProgress!=nil;
    self.exportButton.title=[NSString stringWithFormat:@"%@ · %lu",appending?SAPT(@"Add to export"):SAPT(@"Export"),(unsigned long)count];
    // A running export takes more tracks on a plain tap; otherwise the tap opens the destination and format menu.
    UIMenu *menu=appending?nil:self.exportMenu;
    if(self.exportButton.menu!=menu)self.exportButton.menu=menu;
    // Outside the check: a page opened during an export starts with no menu, and still needs the action.
    self.exportButton.target=appending?self:nil;self.exportButton.action=appending?@selector(exportSelection):NULL;
    self.exportButton.enabled=count>0 && !self.state.exportCancelled && !self.state.deleteProgress;
    self.deleteButton.title=self.state.deleteProgress?SAPT(@"Deleting…"):SAPT(@"Delete");self.deleteButton.enabled=count>0&&!self.state.exportProgress&&!self.state.deleteProgress;
    if(self.exportToolbar.items.firstObject!=self.deleteButton)self.exportToolbar.items=@[self.deleteButton,[UIBarButtonItem flexibleSpaceItem],self.exportButton];
    [self updateBottomControls];[self updateProgressPanel];
}
// On screen as the top page, or inside it (Spotify's Download Center, which hides the view around it).
- (BOOL)isOnTopPage {
    for(UIView *view=self.view;view;view=view.superview)if(view.hidden)return NO;
    UIViewController *page=self,*top=self.navigationController.topViewController;
    while(page && page!=top)page=page.parentViewController;
    return page!=nil;
}
- (void)updateBottomControls {
    if(self.updatingBottomControls || !self.isViewLoaded || !self.view.window || !self.isOnTopPage)return;
    self.updatingBottomControls=YES;
    UIView *host=self.navigationController.view;[self.bottomChrome attachToView:host];
    BOOL visible=self.state.selecting;
    if(visible && self.exportToolbar.superview!=host) {
        [NSLayoutConstraint deactivateConstraints:self.exportToolbarConstraints?:@[]];[self.exportToolbar removeFromSuperview];[host addSubview:self.exportToolbar];
        self.exportToolbarBottom=[self.exportToolbar.bottomAnchor constraintEqualToAnchor:host.bottomAnchor];
        self.exportToolbarConstraints=@[[self.exportToolbar.leadingAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.leadingAnchor constant:16],[self.exportToolbar.trailingAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.trailingAnchor constant:-16],[self.exportToolbar.heightAnchor constraintEqualToConstant:44],self.exportToolbarBottom];
        [NSLayoutConstraint activateConstraints:self.exportToolbarConstraints];
    }
    self.exportToolbar.hidden=!visible;
    CGFloat clearance=[self.bottomChrome coverageInView:host]+12;
    if(visible && fabs(self.exportToolbarBottom.constant+clearance)>.5) {
        self.exportToolbarBottom.constant=-clearance;
        // Player layout events occur inside Vitrine's own animation transaction.
        // Laying out here joins that transaction, rather than starting a timer.
        [host layoutIfNeeded];
    }
    UIEdgeInsets inset=self.tableView.contentInset;
    if(fabs(inset.bottom-self.appliedBottomInset)>.5)self.baseBottomInset=inset.bottom;
    CGFloat automatic=self.tableView.adjustedContentInset.bottom-inset.bottom;
    CGFloat covered=[self.bottomChrome coverageInView:self.tableView]+12+(visible?44:0);
    self.appliedBottomInset=MAX(self.baseBottomInset,covered-automatic);
    if(fabs(inset.bottom-self.appliedBottomInset)>.5){inset.bottom=self.appliedBottomInset;self.tableView.contentInset=inset;}
    UIEdgeInsets indicators=self.tableView.verticalScrollIndicatorInsets;indicators.bottom=self.appliedBottomInset;
    if(!UIEdgeInsetsEqualToEdgeInsets(indicators,self.tableView.verticalScrollIndicatorInsets))self.tableView.verticalScrollIndicatorInsets=indicators;
    self.updatingBottomControls=NO;
}
- (void)progressActionTapped {
    if(self.state.deleteProgress)return;
    if(self.state.exportProgress){
        self.state.exportCancelled=YES;[self.state.exportProgress cancel];
        // Dismiss the session immediately; worker cancellation can finish later.
        [self.state releasePendingPackage];
    }
    else [self.state releasePendingPackage];
}
- (void)progressShareTapped {
    if(self.state.deleteProgress || self.state.exportProgress || !self.state.pendingPackage)return;
    self.state.pendingSave=NO;[self.state reviewPackage];
}
- (void)updateProgressPanel {
    if(self.updatingProgressPanel || !self.isViewLoaded || !self.view.window || !self.isOnTopPage)return;
    self.updatingProgressPanel=YES;
    NSDictionary *snapshot=[self.state.progressModel snapshotForTracks:self.level==0?nil:self.scope];
    BOOL deleting=self.state.deleteProgress!=nil,visible=deleting||[snapshot[@"visible"]boolValue];
    if(!visible) {
        self.displayedProgressModel=nil;
        if(self.progressHeader && self.tableView.tableHeaderView==self.progressHeader)self.tableView.tableHeaderView=nil;
        self.updatingProgressPanel=NO;return;
    }
    if(!self.progressHeader) {
        self.progressHeader=UIView.new;self.progressHeader.autoresizingMask=UIViewAutoresizingFlexibleWidth;
        const SAPVitrine *look=SAPVitrineLook();
        self.progressPanel=UIView.new;self.progressPanel.backgroundColor=look?look->SGCardBackground():[UIColor colorWithWhite:1 alpha:0.1008];self.progressPanel.translatesAutoresizingMaskIntoConstraints=NO;
        self.progressPanel.layer.cornerRadius=look?*look->SGCardRadius:24;self.progressPanel.layer.cornerCurve=kCACornerCurveContinuous;
        self.progressTitle=UILabel.new;self.progressTitle.font=SAPTitleFont(UIFontTextStyleFootnote);self.progressTitle.textColor=UIColor.labelColor;self.progressTitle.adjustsFontForContentSizeCategory=YES;
        self.progressTitle.numberOfLines=1;self.progressTitle.lineBreakMode=NSLineBreakByTruncatingTail;
        self.progressDetail=UILabel.new;self.progressDetail.font=SAPSubtitleFont(UIFontTextStyleCaption1);self.progressDetail.textColor=SAPSubtitleColor();self.progressDetail.adjustsFontForContentSizeCategory=YES;
        self.progressDetail.numberOfLines=1;self.progressDetail.lineBreakMode=NSLineBreakByTruncatingMiddle;
        for(UILabel *label in @[self.progressTitle,self.progressDetail]) {
            label.translatesAutoresizingMaskIntoConstraints=NO;[label setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        }
        self.progressBar=[[UIProgressView alloc]initWithProgressViewStyle:UIProgressViewStyleDefault];self.progressBar.progressTintColor=SAPAccentColor();self.progressBar.translatesAutoresizingMaskIntoConstraints=NO;
        // The buttons take their size from their titles at the reader's text size; the title label gives way.
        UIButtonConfiguration *button=[UIButtonConfiguration filledButtonConfiguration];button.buttonSize=UIButtonConfigurationSizeSmall;button.baseForegroundColor=UIColor.whiteColor;button.baseBackgroundColor=UIColor.systemGray4Color;button.cornerStyle=UIButtonConfigurationCornerStyleCapsule;
        if(look)button.titleTextAttributesTransformer=^NSDictionary *(NSDictionary *attributes){NSMutableDictionary *result=[attributes mutableCopy];result[NSFontAttributeName]=look->SGSubtitleFont();return result;};
        self.progressAction=[UIButton buttonWithConfiguration:button primaryAction:nil];[self.progressAction addTarget:self action:@selector(progressActionTapped) forControlEvents:UIControlEventTouchUpInside];
        self.progressShareAction=[UIButton buttonWithConfiguration:[button copy] primaryAction:nil];[self.progressShareAction addTarget:self action:@selector(progressShareTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.progressShareAction setTitle:SAPT(@"Share") forState:UIControlStateNormal];
        self.progressButtons=[[UIStackView alloc]initWithArrangedSubviews:@[self.progressShareAction,self.progressAction]];
        self.progressButtons.axis=UILayoutConstraintAxisHorizontal;self.progressButtons.spacing=8;self.progressButtons.alignment=UIStackViewAlignmentCenter;self.progressButtons.translatesAutoresizingMaskIntoConstraints=NO;
        [self.progressButtons setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.progressButtons setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.progressHeader addSubview:self.progressPanel];
        for(UIView *child in @[self.progressTitle,self.progressDetail,self.progressBar,self.progressButtons])[self.progressPanel addSubview:child];
        [NSLayoutConstraint activateConstraints:@[
            [self.progressPanel.leadingAnchor constraintEqualToAnchor:self.progressHeader.layoutMarginsGuide.leadingAnchor],
            [self.progressPanel.trailingAnchor constraintEqualToAnchor:self.progressHeader.layoutMarginsGuide.trailingAnchor],
            [self.progressPanel.topAnchor constraintEqualToAnchor:self.progressHeader.topAnchor constant:8],
            [self.progressPanel.bottomAnchor constraintEqualToAnchor:self.progressHeader.bottomAnchor constant:-8],
            [self.progressButtons.topAnchor constraintEqualToAnchor:self.progressPanel.topAnchor constant:10],
            [self.progressButtons.trailingAnchor constraintEqualToAnchor:self.progressPanel.trailingAnchor constant:-14],
            [self.progressTitle.leadingAnchor constraintEqualToAnchor:self.progressPanel.leadingAnchor constant:16],
            [self.progressTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.progressButtons.leadingAnchor constant:-12],
            [self.progressTitle.centerYAnchor constraintEqualToAnchor:self.progressButtons.centerYAnchor],
            [self.progressTitle.topAnchor constraintGreaterThanOrEqualToAnchor:self.progressPanel.topAnchor constant:10],
            [self.progressDetail.leadingAnchor constraintEqualToAnchor:self.progressPanel.leadingAnchor constant:16],
            [self.progressDetail.trailingAnchor constraintEqualToAnchor:self.progressPanel.trailingAnchor constant:-16],
            [self.progressDetail.topAnchor constraintGreaterThanOrEqualToAnchor:self.progressButtons.bottomAnchor constant:8],
            [self.progressDetail.topAnchor constraintGreaterThanOrEqualToAnchor:self.progressTitle.bottomAnchor constant:8],
            [self.progressBar.leadingAnchor constraintEqualToAnchor:self.progressPanel.leadingAnchor constant:16],
            [self.progressBar.trailingAnchor constraintEqualToAnchor:self.progressPanel.trailingAnchor constant:-16],
            [self.progressBar.topAnchor constraintEqualToAnchor:self.progressDetail.bottomAnchor constant:10],
            [self.progressBar.heightAnchor constraintEqualToConstant:4],
            [self.progressBar.bottomAnchor constraintEqualToAnchor:self.progressPanel.bottomAnchor constant:-14]]];
        // The detail sits as high as the taller of the title and the buttons allow.
        NSLayoutConstraint *detailTop=[self.progressDetail.topAnchor constraintEqualToAnchor:self.progressButtons.bottomAnchor constant:8];detailTop.priority=UILayoutPriorityDefaultLow;detailTop.active=YES;
    }
    NSString *title,*detail;float fraction;SAPOfflineLibraryProgress *model=deleting?nil:self.state.progressModel;
    if(deleting) {
        // Deletion reports each track it removes from downloads; checking and verifying have no count.
        NSDictionary *event=self.state.deleteEvent;NSString *phase=event[@"phase"];NSUInteger index=[event[@"completed"]unsignedIntegerValue],total=[event[@"total"]unsignedIntegerValue];
        BOOL removing=[phase isEqual:@"removing"]&&total;
        title=removing?[NSString stringWithFormat:SAPT(@"Deleting %lu of %lu"),(unsigned long)MIN(index+1,total),(unsigned long)total]:SAPT(@"Deleting…");
        detail=removing?SAPOfflineTrackName(event[@"name"]):[phase isEqual:@"verifying"]?SAPT(@"Checking that Spotify removed them…"):SAPT(@"Checking your downloads…");
        fraction=removing?(float)index/total:[phase isEqual:@"verifying"]?1:0;
    }else {
        NSString *phase=snapshot[@"phase"];NSUInteger done=[snapshot[@"completed"]unsignedIntegerValue],total=[snapshot[@"total"]unsignedIntegerValue],failed=[snapshot[@"failed"]unsignedIntegerValue];
        if([phase isEqual:@"packaging"])title=[NSString stringWithFormat:SAPT(@"Packaging selection · %.0f%%"),[snapshot[@"fraction"]doubleValue]*100];
        else if([phase isEqual:@"ready"])title=SAPT(@"Files ready");
        else if([phase isEqual:@"cancelled"])title=SAPT(@"Export cancelled");
        else if([phase isEqual:@"failed"])title=SAPT(@"Export failed");
        else title=[NSString stringWithFormat:SAPT(@"Preparing files · %lu of %lu"),(unsigned long)done,(unsigned long)total];
        // The progress messages are fixed English sentences, a track name, or the converting count.
        NSUInteger converting=[snapshot[@"converting"]unsignedIntegerValue];
        detail=converting?[NSString stringWithFormat:SAPT(@"Converting to M4A · %lu active"),(unsigned long)converting]:[snapshot[@"message_is_name"]boolValue]?snapshot[@"message"]:SAPT(snapshot[@"message"]);
        if(![phase isEqual:@"preparing"])detail=[NSString stringWithFormat:SAPT(@"%lu of %lu files processed · %@"),(unsigned long)done,(unsigned long)total,detail];
        if(failed)detail=[NSString stringWithFormat:SAPT(@"%lu failed · %@"),(unsigned long)failed,detail];
        fraction=[snapshot[@"fraction"]floatValue];
    }
    self.progressTitle.text=title;self.progressDetail.text=detail.length?detail:@" ";
    BOOL animate=self.displayedProgressModel==model && self.progressBar.window!=nil &&
        fraction>self.progressBar.progress && !UIAccessibilityIsReduceMotionEnabled();
    // Equal targets arrive with status-only updates: leave the running UIKit
    // animation alone. A new operation always establishes its own initial value.
    if(self.displayedProgressModel!=model || fraction!=self.progressBar.progress || UIAccessibilityIsReduceMotionEnabled())
        [self.progressBar setProgress:fraction animated:animate];
    self.displayedProgressModel=model;
    BOOL shareReady=!self.state.exportProgress&&self.state.pendingPackage!=nil;
    if(self.progressShareAction.hidden==shareReady)self.progressShareAction.hidden=!shareReady;
    [self.progressAction setTitle:self.state.exportProgress?SAPT(@"Cancel"):SAPT(@"Done") forState:UIControlStateNormal];
    // Deletion can't be stopped from here: its buttons step aside but keep the panel's height.
    self.progressButtons.alpha=deleting?0:1;self.progressButtons.userInteractionEnabled=!deleting;self.progressButtons.accessibilityElementsHidden=deleting;
    [self layoutProgressPanel:YES];
    self.updatingProgressPanel=NO;
}
- (void)layoutProgressPanel:(BOOL)insert {
    if(!self.progressHeader || (!insert && self.tableView.tableHeaderView!=self.progressHeader))return;
    CGFloat width=self.tableView.bounds.size.width;UIEdgeInsets margins=self.tableView.layoutMargins;
    UIEdgeInsets headerMargins=UIEdgeInsetsMake(0,MAX(16,margins.left),0,MAX(16,margins.right));
    if(!UIEdgeInsetsEqualToEdgeInsets(headerMargins,self.progressHeader.layoutMargins))self.progressHeader.layoutMargins=headerMargins;
    // One-line labels: the height follows the width, the text size and the buttons, never the progress text.
    // Measured only when one of those changes, since this also runs on every layout pass while scrolling.
    NSString *key=[NSString stringWithFormat:@"%.1f|%@|%d",width,self.traitCollection.preferredContentSizeCategory,self.progressShareAction.hidden];
    if(![key isEqual:self.progressMeasureKey]) {
        self.progressMeasureKey=key;
        self.progressHeight=ceil([self.progressHeader systemLayoutSizeFittingSize:CGSizeMake(width,0) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height);
    }
    CGFloat height=self.progressHeight;
    CGSize size=CGSizeMake(width,height);BOOL resized=!CGSizeEqualToSize(self.progressHeader.bounds.size,size);
    if(resized)self.progressHeader.frame=(CGRect){CGPointZero,size};
    if(self.tableView.tableHeaderView!=self.progressHeader || resized)self.tableView.tableHeaderView=self.progressHeader;
}
- (void)refreshSelection {
    for(NSIndexPath *path in self.tableView.indexPathsForVisibleRows)[self configureCell:(id)[self.tableView cellForRowAtIndexPath:path] atIndexPath:path];
    for(NSInteger section=0;section<[self numberOfSectionsInTableView:self.tableView];section++) {
        SAPArtistCategoryHeader *header=(id)[self.tableView headerViewForSection:section];if(header)[self configureHeader:header section:section];
    }
    [self updateToolbar];
}
- (void)exportSelection {
    NSArray *rows=[self newExportRows];if(rows.count && self.state.exportProgress)[self.state appendExportRows:rows];
}
// Built when it opens, so a single track skips the ZIP or folder choice.
- (UIMenu *)buildExportMenu {
    __weak typeof(self) weakSelf=self;
    UIDeferredMenuElement *items=[UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        SAPOfflineLibraryController *self=weakSelf;NSMutableArray *menus=NSMutableArray.array;
        BOOL single=[self newExportRows].count==1;
        for(NSNumber *save in @[@NO,@YES]) {
            NSString *title=save.boolValue?SAPT(@"Save to Files"):SAPT(@"Share");UIImage *image=[UIImage systemImageNamed:save.boolValue?@"folder":@"square.and.arrow.up"];
            if(single){[menus addObject:[UIAction actionWithTitle:title image:image identifier:nil handler:^(__unused UIAction *action){[weakSelf exportZip:NO save:save.boolValue];}]];continue;}
            NSMutableArray *formats=NSMutableArray.array;
            for(NSNumber *zip in @[@NO,@YES])[formats addObject:[UIAction actionWithTitle:zip.boolValue?SAPT(@"ZIP archive"):SAPT(@"Folder") image:[UIImage systemImageNamed:zip.boolValue?@"doc.zipper":@"folder"] identifier:nil handler:^(__unused UIAction *action){[weakSelf exportZip:zip.boolValue save:save.boolValue];}]];
            [menus addObject:[UIMenu menuWithTitle:title image:image identifier:nil options:0 children:formats]];
        }
        completion(menus);
    }];
    return [UIMenu menuWithChildren:@[items]];
}
- (void)exportZip:(BOOL)zip save:(BOOL)save {
    NSArray *rows=[self newExportRows];if(!rows.count || self.state.exportProgress || self.state.deleteProgress)return;
    [self.state beginExport:rows zip:zip && rows.count>1 save:save];
}
- (void)deleteSelection {
    NSArray *rows=[self selectedRows];if(!rows.count||self.state.exportProgress||self.state.deleteProgress)return;
    NSString *title=rows.count==1?SAPT(@"Delete 1 track?"):[NSString stringWithFormat:SAPT(@"Delete %lu tracks?"),(unsigned long)rows.count];
    NSString *message=[@[SAPT(@"They are removed from your downloads on this device. Your Library stays as it is."),SAPT(@"Albums and playlists that also have tracks you didn’t select are kept."),SAPT(@"Files you saved outside Spotify stay.")]componentsJoinedByString:@" "];
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf=self;__weak UIAlertController *weakConfirm=confirm;
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Delete") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){[weakSelf afterDialog:weakConfirm perform:^{[weakSelf.state deleteRows:rows];}];}]];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SAPPresentAlert(self,confirm);
}
- (void)afterDialog:(UIAlertController *)dialog perform:(dispatch_block_t)action {
    if(dialog.presentingViewController)[dialog dismissViewControllerAnimated:YES completion:action];else if(action)action();
}
- (NSArray<NSDictionary *> *)artists {
    return self.state.artists ?: @[];
}
- (NSArray<NSDictionary *> *)releases {
    return self.releaseSections ?: @[];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if(self.level==0)return self.state.artists.count?1:0;
    return self.level==1?self.releaseSections.count:(self.scope.count?1:0);
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if(self.level==0)return self.state.artists.count;
    if(self.level==1)return [self.releaseSections[section][@"releases"]count];return self.scope.count;
}
- (NSArray<NSDictionary *> *)rowsInSection:(NSInteger)section {
    if(self.level!=1)return self.scope?:self.state.tracks;
    NSMutableArray *rows=NSMutableArray.array;for(NSDictionary *release in self.releaseSections[section][@"releases"])[rows addObjectsFromArray:release[@"tracks"]];return rows;
}
- (void)configureHeader:(SAPArtistCategoryHeader *)header section:(NSInteger)section {
    NSString *title=self.level==0?SAPT(@"Artists"):self.level==1?SAPOfflineShownCategory(self.releaseSections[section][@"category"]):SAPT(@"Tracks");
    header.categoryTitle.text=[NSString stringWithFormat:@"%@ (%ld)",title,(long)[self tableView:self.tableView numberOfRowsInSection:section]];
    header.catalogProgressLabel.hidden=YES;header.selectionButton.hidden=!self.state.selecting;header.selectionButton.tag=section;
    NSArray *rows=[self rowsInSection:section];header.selectionButton.selected=rows.count>0 && SAPOfflineLibrarySelection(rows,self.state.selectedURIs,YES).count==rows.count;
    [header.selectionButton removeTarget:self action:@selector(toggleSection:) forControlEvents:UIControlEventTouchUpInside];
    [header.selectionButton addTarget:self action:@selector(toggleSection:) forControlEvents:UIControlEventTouchUpInside];
    header.selectionButton.accessibilityLabel=[NSString stringWithFormat:SAPT(@"Select all %@"),title];
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    SAPArtistCategoryHeader *header=(id)[tableView dequeueReusableHeaderFooterViewWithIdentifier:@"OfflineCategory"];
    if(!header){
        header=[[SAPArtistCategoryHeader alloc]initWithReuseIdentifier:@"OfflineCategory"];
        header.categoryTitle.font=SAPTitleFont(UIFontTextStyleHeadline);header.categoryTitle.textColor=SAPSubtitleColor();
        header.selectionButton.tintColor=SAPAccentColor();
    }
    [self configureHeader:header section:section];return header;
}
- (void)toggleSection:(UIButton *)button {
    if(self.state.deleteProgress||!self.state.selecting)return;NSArray *rows=[self rowsInSection:button.tag];BOOL all=rows.count>0 && SAPOfflineLibrarySelection(rows,self.state.selectedURIs,YES).count==rows.count;
    if(self.level==0)for(NSDictionary *artist in self.state.artists) {
        if(all)[self.state.selectedArtistKeys removeObject:artist[@"key"]];else[self.state.selectedArtistKeys addObject:artist[@"key"]];
    }else for(NSDictionary *row in rows)[self.state.selectedArtistKeys removeObject:SAPOfflineArtistKey(row)];
    for(NSDictionary *row in rows)if(all)[self.state.selectedURIs removeObject:row[@"uri"]];else[self.state.selectedURIs addObject:row[@"uri"]];
    [self.state refreshSelection];
}
- (void)configureCell:(SAPArtistReleaseCell *)base atIndexPath:(NSIndexPath *)path {
    NSString *identifier=[self.catalogDataSource itemIdentifierForIndexPath:path];
    if(identifier)[self configureCell:base identifier:identifier];
}
- (void)configureCell:(SAPArtistReleaseCell *)base identifier:(NSString *)identifier {
    SAPOfflineArtworkCell *cell=(id)base;if(![cell isKindOfClass:SAPOfflineArtworkCell.class])return;
    NSDictionary *item=self.catalogItems[identifier];if(!item)return;
    NSArray *rows;BOOL artist=self.level==0;NSString *title,*subtitle,*url,*identity;
    if(artist){rows=item[@"tracks"];title=SAPOfflineShownName(item[@"name"]);subtitle=SAPOfflineTrackCount(rows.count);url=item[@"artist_cover_url"];identity=item[@"key"];}
    else if(self.level==1){rows=item[@"tracks"];title=SAPOfflineShownName(item[@"name"]);NSDictionary *first=rows.firstObject;NSString *year=[first[@"year"]integerValue]?[first[@"year"]stringValue]:nil;
        subtitle=[NSString stringWithFormat:@"%@%@%@ · %@",year?:@"",year?@" · ":@"",SAPReleaseKindTitle(self.catalogCategories[identifier]),SAPOfflineTrackCount(rows.count)];url=item[@"cover_url"];identity=item[@"key"];}
    else {rows=@[item];title=SAPOfflineTrackName(item[@"name"]);subtitle=SAPOfflineShownName(SAPOfflineString(item[@"artist_name"],SAPOfflineUnknownArtist));url=item[@"cover_url"];identity=item[@"uri"];}
    UIListContentConfiguration *old=(id)cell.contentConfiguration;
    BOOL same=[cell.imageIdentity isEqual:identity] && [cell.artworkURL?:@"" isEqual:url?:@""];
    UIListContentConfiguration *content=same && [old isKindOfClass:UIListContentConfiguration.class]?[old copy]:[UIListContentConfiguration subtitleCellConfiguration];
    if(!same) {
        [cell cancelArtworkLoad];cell.imageIdentity=identity;cell.artworkURL=url?:@"";
        NSDirectionalEdgeInsets margins=content.directionalLayoutMargins;margins.trailing+=52;content.directionalLayoutMargins=margins;
        content.image=artist?[UIImage systemImageNamed:@"person.crop.circle.fill"]:SAPArtistArtworkPlaceholder();
        content.imageProperties.maximumSize=CGSizeMake(52,52);content.imageProperties.reservedLayoutSize=CGSizeMake(52,52);content.imageProperties.cornerRadius=artist?26:8;
        content.textProperties.numberOfLines=0;content.secondaryTextProperties.numberOfLines=0;
    }
    content.text=title;content.secondaryText=subtitle;
    const SAPVitrine *look=SAPVitrineLook();
    if(look){content.textProperties.font=look->SGTitleFont();content.secondaryTextProperties.font=look->SGSubtitleFont();content.secondaryTextProperties.color=look->SGGrey();}
    cell.contentConfiguration=content;SAPApplyArtistListRowBackground(cell);
    if(look){UIBackgroundConfiguration *card=cell.backgroundConfiguration;card.backgroundColor=look->SGCardBackground();cell.backgroundConfiguration=card;}
    [self configureIndicator:cell rows:rows];
    if(!same && url.length) {
        __weak SAPOfflineArtworkCell *weakCell=cell;
        cell.cancelArtwork=[[SAPArtistArtworkLoader shared]loadURL:url completion:^(UIImage *image){
            SAPOfflineArtworkCell *cell=weakCell;if(!cell || ![cell.imageIdentity isEqual:identity] || ![cell.artworkURL isEqual:url])return;
            cell.cancelArtwork=nil;if(!image)return;UIListContentConfiguration *updated=(id)cell.contentConfiguration;updated.image=image;
            [UIView performWithoutAnimation:^{cell.contentConfiguration=updated;[cell installIndicatorLayout];}];
        }];
    }
}
- (void)configureIndicator:(SAPOfflineArtworkCell *)cell rows:(NSArray<NSDictionary *> *)rows {
    if(![cell isKindOfClass:SAPOfflineArtworkCell.class])return;
    const SAPVitrine *look=SAPVitrineLook();
    BOOL selected=rows.count>0 && SAPOfflineLibrarySelection(rows,self.state.selectedURIs,YES).count==rows.count;
    NSString *symbol=nil,*label=nil;UIColor *color=SAPSubtitleColor();
    if(self.state.selecting){symbol=selected?@"checkmark.circle.fill":@"circle";label=selected?SAPT(@"Selected"):SAPT(@"Not selected");if(selected)color=SAPAccentColor();}
    else if(self.level<2){symbol=@"chevron.right";label=SAPT(@"Open");}
    else {
        NSString *status=[self.state.progressModel stateForTrackURI:rows.firstObject[@"uri"]];
        if([status isEqual:@"queued"]){symbol=@"clock";label=SAPT(@"Queued for export");}
        else if([status isEqual:@"preparing"]){symbol=@"arrow.up.circle";label=SAPT(@"Preparing export");color=SAPAccentColor();}
        else if([status isEqual:@"converting"]){symbol=@"arrow.triangle.2.circlepath";label=SAPT(@"Converting to M4A");color=SAPAccentColor();}
        else if([status isEqual:@"prepared"]){symbol=@"checkmark.circle";label=SAPT(@"Prepared");color=SAPAccentColor();}
        else if([status isEqual:@"failed"]){symbol=@"exclamationmark.circle";label=SAPT(@"Export failed");color=look?look->SGRed():UIColor.systemRedColor;}
        else if([status isEqual:@"cancelled"]){symbol=@"stop.circle";label=SAPT(@"Export cancelled");color=UIColor.systemOrangeColor;}
        else if([status isEqual:@"not_exported"]){symbol=@"minus.circle";label=SAPT(@"Not exported");}
    }
    BOOL created=!cell.staticIndicator;
    if(created)cell.staticIndicator=SAPArtistStateIcon(@"circle",UIColor.secondaryLabelColor,SAPT(@"Not selected"));
    if(created||![(label?:@"")isEqual:cell.staticIndicator.accessibilityLabel?:@""]) {
        UIImageView *chevron=look && !self.state.selecting && self.level<2?look->SGChevronView():nil;
        cell.staticIndicator.image=chevron?chevron.image:symbol?[UIImage systemImageNamed:symbol]:nil;cell.staticIndicator.tintColor=chevron?chevron.tintColor:color;
        cell.staticIndicator.contentMode=chevron?UIViewContentModeCenter:UIViewContentModeScaleAspectFit;cell.staticIndicator.accessibilityLabel=label;
        cell.staticIndicator.hidden=symbol==nil;[cell setDownloadIndicator:cell.staticIndicator];cell.accessoryType=UITableViewCellAccessoryNone;
        cell.accessibilityTraits=UIAccessibilityTraitButton|(self.state.selecting&&selected?UIAccessibilityTraitSelected:0);
    }
}
- (UITableViewCell *)catalogCellForTable:(UITableView *)tableView identifier:(NSString *)identifier {
    SAPOfflineArtworkCell *cell=(id)[tableView dequeueReusableCellWithIdentifier:@"OfflineRelease"];
    if(!cell)cell=[[SAPOfflineArtworkCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"OfflineRelease"];
    [self configureCell:cell identifier:identifier];return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(self.state.deleteProgress)return;
    if (self.level == 0 && !self.state.tracks) return;
    if (self.level == 0 && [self artists].count == 0) return;
    if (self.state.selecting) {
        NSArray *rows = nil;
        if (self.level == 0) rows = [self artists][indexPath.row][@"tracks"];
        else if (self.level == 1) rows = self.releaseSections[indexPath.section][@"releases"][indexPath.row][@"tracks"];
        else if (self.level == 2) rows = @[self.scope[indexPath.row]];
        BOOL all = YES; for (NSDictionary *row in rows) if (![self.state.selectedURIs containsObject:row[@"uri"]]) { all = NO; break; }
        if(self.level==0) {
            NSString *key=[self artists][indexPath.row][@"key"];
            if(all)[self.state.selectedArtistKeys removeObject:key];else[self.state.selectedArtistKeys addObject:key];
        }else for(NSDictionary *row in rows)[self.state.selectedArtistKeys removeObject:SAPOfflineArtistKey(row)];
        for (NSDictionary *row in rows) { NSString *uri = row[@"uri"]; if (all) [self.state.selectedURIs removeObject:uri]; else if (uri) [self.state.selectedURIs addObject:uri]; }
        [self.state refreshSelection];return;
    }
    SAPOfflineLibraryController *next = SAPOfflineLibraryController.new; next.state = self.state;next.artistKey=self.artistKey;
    if (self.level == 0) { NSDictionary *artist = [self artists][indexPath.row]; next.level = 1; next.pageTitle = artist[@"name"]; next.artistKey = artist[@"key"]; next.scope = artist[@"tracks"]; next.releaseSections = [next buildReleaseSections]; }
    else if (self.level == 1) { NSDictionary *release = self.releaseSections[indexPath.section][@"releases"][indexPath.row]; next.level = 2; next.pageTitle = release[@"name"]; next.releaseKey = release[@"key"]; next.scope = release[@"tracks"]; }
    else return;
    next.title = SAPOfflineShownName(next.pageTitle); [self.navigationController pushViewController:next animated:YES];
}
@end

static SAPOfflineLibraryController *SAPOfflineLibraryRoot(UINavigationController *navigation) {
    SAPOfflineLibraryState *state=SAPOfflineLibraryState.new;state.navigation=navigation;state.originalToolbarHidden=navigation.toolbarHidden;
    SAPOfflineLibraryController *root=SAPOfflineLibraryController.new;root.state=state;root.level=0;root.title=SAPT(@"Downloaded tracks");state.root=root;
    return root;
}
UIViewController *SAPCreateOfflineLibrary(UINavigationController *navigation) {
    return navigation && SAPOfflineAccessLastState()!=0?SAPOfflineLibraryRoot(navigation):nil;
}
void SAPShowOfflineLibrary(UIViewController *presenter) {
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{SAPShowOfflineLibrary(presenter);});return;}
    UINavigationController *navigation=presenter.navigationController;
    if(!navigation || presenter.presentedViewController)return;
    [navigation pushViewController:SAPOfflineLibraryRoot(navigation) animated:YES];
}
