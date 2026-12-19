#import "Localization.h"
#import "DownloadCompatibility.h"
#import "OfflineDevices.h"
#import "TrackExport.h"
#import "OfflineLibraryUI.h"
#import "NativeDownloadQuality.h"
#import "TrackDownload.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import "AudioProbeUI.h"
#import "Diagnostics.h"
#import "DiagnosticTrace.h"
#import "TrackJournal.h"
#import "GitHubIcon.h"
#import "PixiePageController.h"
#import "PixieFeedback.h"
#import "TrackDownload.h"
#include <math.h>

static NSString *const SAPUIChanged=@"SAPDownloadSettingsChanged";
static const void *SAPAttachmentKey=&SAPAttachmentKey;
static void *SAPContentSizeContext=&SAPContentSizeContext;
static void (*originalSettingsLoad)(id,SEL);
static void (*originalSettingsLayout)(id,SEL);
static id (*originalVitrinePageInit)(id,SEL,id,id,id,id);
static BOOL settingsInstalled;
static NSString *settingsInstallStatus=@"not_attempted";
NSDictionary *SAPDownloadSettingsInstallReport(void) {
    return @{@"installed":@(settingsInstalled),@"status":settingsInstallStatus};
}

// Resolve Spotify's bottom chrome once per page. Layout callbacks only read
// the cached views' current geometry; there is no timer or playback hook.
@interface SAPBottomChrome : NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,strong) NSHashTable<UIView *> *views;
- (CGFloat)coveredBottomOfScroll:(UIScrollView *)scroll;
@end
@implementation SAPBottomChrome
- (void)collect:(UIViewController *)controller depth:(unsigned)depth {
    if(depth>20 || !controller)return;
    NSString *name=NSStringFromClass(controller.class);
    if([name isEqual:@"NowPlaying_BarImpl.NowPlayingBarContainerViewController"] ||
       [name isEqual:@"NowPlaying_BarImpl.NowPlayingBarViewController"] ||
       [name isEqual:@"_TtC18NowPlaying_BarImpl36NowPlayingBarContainerViewController"] ||
       [name isEqual:@"_TtC18NowPlaying_BarImpl27NowPlayingBarViewController"])
        if(controller.isViewLoaded)[self.views addObject:controller.view];
    if([controller isKindOfClass:UITabBarController.class])
        [self.views addObject:((UITabBarController *)controller).tabBar];
    if([name isEqual:@"NavigationUI_TabBarImpl.TabBarContainerImpl"] ||
       [name isEqual:@"_TtC23NavigationUI_TabBarImpl19TabBarContainerImpl"]) {
        SEL selector=NSSelectorFromString(@"tabBarView");
        if([controller respondsToSelector:selector]) {
            id bar=((id(*)(id,SEL))objc_msgSend)(controller,selector);
            if([bar isKindOfClass:UIView.class])[self.views addObject:bar];
        }
    }
    for(UIViewController *child in controller.childViewControllers)[self collect:child depth:depth+1];
}
- (CGFloat)coveredBottomOfScroll:(UIScrollView *)scroll {
    UIWindow *window=scroll.window;if(!window)return 0;
    if(self.window!=window) {
        self.window=window;self.views=[NSHashTable weakObjectsHashTable];
        [self collect:window.rootViewController depth:0];
    }
    CGRect viewport=[scroll convertRect:scroll.bounds toView:window];
    CGFloat top=CGRectGetMaxY(window.bounds)-window.safeAreaInsets.bottom;
    for(UIView *view in self.views) {
        BOOL visible=view.window==window;
        for(UIView *parent=view;visible && parent;parent=parent.superview)
            if(parent.hidden || parent.alpha<0.01)visible=NO;
        if(!visible)continue;
        CGRect rect=[view convertRect:view.bounds toView:window];
        if(rect.size.width<viewport.size.width*0.5 || rect.size.height<=0 ||
           rect.size.height>window.bounds.size.height*0.45 ||
           CGRectGetMinY(rect)<CGRectGetMidY(window.bounds) ||
           !CGRectIntersectsRect(viewport,rect))continue;
        top=MIN(top,CGRectGetMinY(rect));
    }
    return MAX(0,CGRectGetMaxY(viewport)-top);
}
@end

static CGFloat SAPBottomInset(UIScrollView *scroll,SAPBottomChrome *chrome,CGFloat base) {
    CGFloat automatic=scroll.adjustedContentInset.bottom-scroll.contentInset.bottom;
    return MAX(base,[chrome coveredBottomOfScroll:scroll]+12-automatic);
}

static UIImage *SAPSettingsIcon(NSString *symbol,UIColor *color,UITraitCollection *traits) {
    static NSCache *cache;static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=64;});
    UIColor *resolved=[color resolvedColorWithTraitCollection:traits];
    NSString *key=[NSString stringWithFormat:@"%@|%@|%ld|%.2f",symbol,resolved,(long)traits.accessibilityContrast,traits.displayScale];
    UIImage *cached=[cache objectForKey:key];if(cached)return cached;
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat preferredFormat];if(traits.displayScale>0)format.scale=traits.displayScale;
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]initWithSize:CGSizeMake(30,30) format:format];
    UIImage *result=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context){
        UIBezierPath *shape=[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,30,30) cornerRadius:8];
        if([symbol isEqual:@"pixie.github"]) {
            [UIColor.whiteColor setFill];[shape fill];
            static UIImage *logo;static dispatch_once_t logoOnce;
            dispatch_once(&logoOnce,^{logo=[UIImage imageWithData:[NSData dataWithBytesNoCopy:(void *)SAPGitHubIconPNG length:sizeof(SAPGitHubIconPNG) freeWhenDone:NO]];});
            [logo drawInRect:CGRectMake(3,3,24,24)];return;
        }
        CGContextSaveGState(context.CGContext);[shape addClip];
        NSArray *colors=@[(id)[resolved colorWithAlphaComponent:0.85].CGColor,(id)resolved.CGColor];
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        CGGradientRef gradient=CGGradientCreateWithColors(space,(__bridge CFArrayRef)colors,NULL);
        CGContextDrawLinearGradient(context.CGContext,gradient,CGPointZero,CGPointMake(0,30),0);
        CGGradientRelease(gradient);CGColorSpaceRelease(space);CGContextRestoreGState(context.CGContext);
        UIImage *icon=[[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        CGSize size=icon.size;[icon drawInRect:CGRectMake((30-size.width)/2,(30-size.height)/2,size.width,size.height)];
    }];
    [cache setObject:result forKey:key];return result;
}
static UITableViewCell *SAPSettingsCell(UITableView *table,NSString *title,NSString *subtitle,NSString *symbol,UIColor *color,BOOL chevron) {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"SAPSettingsRow"];
    if(!cell){cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SAPSettingsRow"];
        [cell.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:64].active=YES;}
    UIListContentConfiguration *content=[UIListContentConfiguration subtitleCellConfiguration];
    content.text=title;content.secondaryText=subtitle;content.image=SAPSettingsIcon(symbol,color,table.traitCollection);
    content.textProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    content.textProperties.color=UIColor.labelColor;content.textProperties.numberOfLines=0;
    content.secondaryTextProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    content.secondaryTextProperties.color=UIColor.secondaryLabelColor;content.secondaryTextProperties.numberOfLines=0;
    content.imageToTextPadding=14;content.directionalLayoutMargins=NSDirectionalEdgeInsetsMake(12,20,12,20);
    content.imageProperties.reservedLayoutSize=CGSizeMake(30,30);
    cell.contentConfiguration=content;cell.accessoryType=chevron?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    cell.accessoryView=nil;
    // A read-only mode row may be reused for any action after reloadData.
    cell.userInteractionEnabled=YES;cell.selectionStyle=UITableViewCellSelectionStyleDefault;
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor;cell.accessibilityLabel=title;cell.accessibilityValue=subtitle;
    return cell;
}

@interface SAPSettingsTable : SAPPixiePageController
@property(nonatomic,strong) NSDictionary *snapshot;
@property(nonatomic,strong) id changeObserver;
@property(nonatomic,strong) SAPBottomChrome *bottomChrome;
@property(nonatomic) CGFloat baseBottom,appliedBottom;
- (void)refresh;
@end
@implementation SAPSettingsTable
- (instancetype)init {return [super initWithStyle:UITableViewStyleInsetGrouped];}
- (void)viewDidLoad {
    [super viewDidLoad];self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
    self.tableView.backgroundColor=UIColor.blackColor;self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=70;self.tableView.separatorInset=UIEdgeInsetsMake(0,64,0,20);
    self.bottomChrome=[SAPBottomChrome new];
    self.baseBottom=self.appliedBottom=self.tableView.contentInset.bottom;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"] style:UIBarButtonItemStylePlain target:self action:@selector(refresh)];
}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];[self updateBottomInset];}
- (void)viewDidAppear:(BOOL)animated {[super viewDidAppear:animated];SAP_TRACE("ui","pixie_page_appeared",0,@{@"title":self.title?:@"",@"controller":NSStringFromClass(self.class)});}
- (void)viewSafeAreaInsetsDidChange {[super viewSafeAreaInsetsDidChange];[self updateBottomInset];}
- (void)updateBottomInset {
    if(!self.tableView.window)return;
    UIEdgeInsets inset=self.tableView.contentInset;
    if(fabs(inset.bottom-self.appliedBottom)>0.5)self.baseBottom=inset.bottom;
    self.appliedBottom=SAPBottomInset(self.tableView,self.bottomChrome,self.baseBottom);
    if(fabs(inset.bottom-self.appliedBottom)>0.5) {
        inset.bottom=self.appliedBottom;self.tableView.contentInset=inset;
    }
    UIEdgeInsets indicator=self.tableView.verticalScrollIndicatorInsets;
    indicator.bottom=self.appliedBottom;if(!UIEdgeInsetsEqualToEdgeInsets(indicator,self.tableView.verticalScrollIndicatorInsets))self.tableView.verticalScrollIndicatorInsets=indicator;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];[self refresh];
    __weak typeof(self) weak=self;
    self.changeObserver=[NSNotificationCenter.defaultCenter addObserverForName:SAPUIChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){[weak refresh];}];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];if(self.changeObserver)[NSNotificationCenter.defaultCenter removeObserver:self.changeObserver];self.changeObserver=nil;
}
- (void)dealloc {if(_changeObserver)[NSNotificationCenter.defaultCenter removeObserver:_changeObserver];}
- (void)refresh {self.snapshot=[SAPSettingsActions snapshot];[self.tableView reloadData];}
- (void)tableView:(UITableView *)table willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *header=(id)view;
        header.textLabel.text=[self tableView:table titleForHeaderInSection:section];
        header.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];header.textLabel.textColor=UIColor.secondaryLabelColor;
    }
}
@end

static NSString *SAPObservedValue(id value) {
    if(!value||value==NSNull.null)return SAPT(@"Unavailable");
    if([value isKindOfClass:NSNumber.class])return [value stringValue];
    return [value isKindOfClass:NSString.class]&&[value length]?value:SAPT(@"Unavailable");
}
static UITableViewCell *SAPPlainSettingsCell(NSString *label,NSString *value) {
    UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text=label;cell.textLabel.numberOfLines=0;
    cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.text=value;cell.detailTextLabel.numberOfLines=0;
    cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor;cell.selectionStyle=UITableViewCellSelectionStyleNone;
    return cell;
}
@interface SAPDetailsSettings : SAPSettingsTable
@property(nonatomic) NSUInteger detailsGeneration;
@end
@implementation SAPDetailsSettings
- (void)viewDidLoad {[super viewDidLoad];self.title=SAPT(@"Audio diagnostics");self.tableView.separatorInset=UIEdgeInsetsMake(0,20,0,20);}
- (void)refresh {
    NSUInteger expected=++self.detailsGeneration;__weak typeof(self) weak=self;
    [SAPSettingsActions loadDetails:NO completion:^(NSDictionary *value){
        if(weak.detailsGeneration!=expected)return;weak.snapshot=value;[weak.tableView reloadData];
    }];
}
- (void)viewWillDisappear:(BOOL)animated {self.detailsGeneration++;[super viewWillDisappear:animated];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 4;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section==0?6:section==1?8:section==2?6:5;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return @[SAPT(@"Audio"),SAPT(@"Status"),SAPT(@"Offline checks"),SAPT(@"Hooks / traces")][section];}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==0)return [SAPT(@"This page shows what Pixie measured while Spotify played, to help find problems.") stringByAppendingFormat:@"\n\n%@",SAPDiagnosticsEnabled()?SAPT(@"Observed values only. Refresh reads the existing diagnostics snapshot."):SAPT(@"Diagnostics are off. Collection and polling are stopped. Retained observations may be stale; missing data is unavailable.")];
    if(section==1)return SAPT(@"Unique tracks by final observed state. This is the retained journal snapshot, not your entire library.");
    if(section==2)return SAPT(@"Native source: Spotify's in-process offline API. Refresh quotas and licenses in Download compatibility for a new explicit check.");
    return SAPT(@"Detailed events remain in Send log.");
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==2 && index.row==5)return SAPSettingsCell(table,SAPT(@"Check current track"),SAPT(@"Read this track's native offline status"),@"checkmark.circle.fill",UIColor.systemGreenColor,NO);
    NSDictionary *report=self.snapshot[@"report"]?:@{};NSString *label,*value;
    if(index.section==1) {
        NSArray *labels=@[SAPT(@"Downloaded"),SAPT(@"Downloading"),SAPT(@"Waiting"),SAPT(@"Paused"),SAPT(@"Errors"),SAPT(@"Limit reached"),SAPT(@"Not downloaded"),SAPT(@"Expired")];
        NSArray *keys=@[@"downloaded",@"downloading",@"waiting",@"awaiting_redownload",@"error",@"waiting_limit_exceeded",@"not_downloaded",@"expired"];
        NSDictionary *counts=report[@"track_journal"][@"state_counts"];
        label=labels[index.row];value=[counts isKindOfClass:NSDictionary.class]?SAPObservedValue(counts[keys[index.row]]?:@0):SAPT(@"Unavailable");
    }else if(index.section==0) {
        label=@[SAPT(@"PCM confirmed"),SAPT(@"Callbacks"),SAPT(@"Frames"),SAPT(@"PCM bytes"),SAPT(@"Format"),SAPT(@"Output")][index.row];
        if(index.row==4)value=report[@"sample_rate"]&&report[@"channels"]?[NSString stringWithFormat:SAPT(@"%@ Hz · %@ ch · %@ bit"),report[@"sample_rate"],report[@"channels"],SAPObservedValue(report[@"bits_per_channel"])]:SAPT(@"Unavailable");
        else value=SAPObservedValue(report[@[@"pcm_confirmed",@"callbacks",@"frames",@"pcm_bytes",@"format",@"route"][index.row]]);
    }else if(index.section==2) {
        NSDictionary *check=report[@"compatibility_check"],*sources=check[@"sources"],*license=sources[@"licenses"];
        label=@[SAPT(@"Native check"),SAPT(@"Free device slots"),SAPT(@"Offline playback"),SAPT(@"Local track quota"),SAPT(@"Local device read")][index.row];
        if(index.row==0) {
            NSString *status=check[@"status"];
            double age=NSDate.date.timeIntervalSince1970-[check[@"finished_at"]doubleValue];
            value=check[@"finished_at"]?[NSString stringWithFormat:@"%@ · %@",SAPObservedValue(status),age>90?SAPT(@"stale"):SAPT(@"recent snapshot")]:SAPObservedValue(status);
        }else if(index.row==1)value=[license[@"read_status"]isEqual:@"received"]&&license[@"free_licenses"]&&license[@"max_licenses"]?[NSString stringWithFormat:@"%@ / %@",license[@"free_licenses"],license[@"max_licenses"]]:SAPObservedValue(license[@"read_status"]);
        else if(index.row==2)value=[sources[@"playback"][@"read_status"]isEqual:@"received"]?([sources[@"playback"][@"allowed"]boolValue]?SAPT(@"Allowed"):SAPT(@"Not allowed")):SAPObservedValue(sources[@"playback"][@"read_status"]);
        else if(index.row==3)value=sources[@"native"][@"current_tracks"]&&sources[@"native"][@"music_limit"]?[NSString stringWithFormat:@"%@ / %@",sources[@"native"][@"current_tracks"],sources[@"native"][@"music_limit"]]:SAPObservedValue(sources[@"native"][@"read_status"]);
        else value=SAPObservedValue(sources[@"local_device"][@"read_status"]);
    }else {
        label=@[SAPT(@"AV hooks"),SAPT(@"AU calls"),SAPT(@"Callback errors"),SAPT(@"Trace active"),SAPT(@"Trace run")][index.row];
        value=index.row<3?SAPObservedValue(report[@[@"objc_hooks",@"au_set_calls",@"callback_errors"][index.row]]):SAPObservedValue(report[@"trace_coverage"][index.row==3?@"active":@"run_id"]);
    }
    return SAPPlainSettingsCell(label,value);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(index.section==2 && index.row==5)[SAPSettingsActions perform:SAPSettingsVerify];
}

@end

@interface SAPOfflineDevicesSettings : SAPSettingsTable
@property(nonatomic,strong) NSDictionary *plan;
@property(nonatomic,copy) NSArray *enabledDevices;
@property(nonatomic,copy) NSString *readError;
@property(nonatomic) BOOL busy;
@property(nonatomic) NSUInteger refreshGeneration;
@end
@implementation SAPOfflineDevicesSettings
@synthesize plan=_plan;
- (void)setPlan:(NSDictionary *)plan {
    _plan=plan;
    NSMutableArray *enabled=[NSMutableArray array];
    for(NSDictionary *device in plan[@"devices"])
        if([device[@"offline_enabled"]boolValue])[enabled addObject:device];
    self.enabledDevices=enabled;
}
- (void)viewDidLoad {[super viewDidLoad];self.title=SAPT(@"Offline devices");self.tableView.separatorInset=UIEdgeInsetsMake(0,20,0,20);}
- (void)refresh {
    if(self.busy)return;self.busy=YES;self.readError=nil;[self.tableView reloadData];
    NSUInteger expected=++self.refreshGeneration;
    SAPPreviewOfflineDeviceSlots(^(NSDictionary *plan,NSString *error){
        if(expected!=self.refreshGeneration)return;self.busy=NO;self.plan=plan;self.readError=error;[self.tableView reloadData];
    });
}
- (NSArray *)devices {return self.enabledDevices?:@[];}
- (BOOL)actionsAllowed {
    double age=NSDate.date.timeIntervalSince1970-[self.plan[@"created_at"]doubleValue];
    return !self.busy&&[self.plan[@"actions_allowed"]boolValue]&&age>=0&&age<=90;
}
- (NSDictionary *)currentDevice {for(NSDictionary *device in self.plan[@"devices"])if([device[@"is_current_device"]boolValue])return device;return nil;}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 3;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section==0?MAX(1,self.devices.count):section==1?1:3;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if(section==1) {
        NSDictionary *current=self.currentDevice;
        if(current)return [NSString stringWithFormat:SAPT(@"%@ (current)"),[current[@"name"]length]?current[@"name"]:SAPT(@"Spotify device")];
        return SAPT(@"Current device");
    }
    return section==0?SAPT(@"Devices"):SAPT(@"Source checks");
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==2) {
        if(self.busy)return SAPT(@"Refreshing native and direct sources…");
        double age=NSDate.date.timeIntervalSince1970-[self.plan[@"created_at"]doubleValue];
        if(self.plan&&age>90)return SAPT(@"This snapshot is stale. Refresh before changing registrations.");
        return self.readError?:self.plan[@"detail"]?:SAPT(@"Native and direct source states agree. Each change is sent once and verified by a fresh read.");
    }
    if(section==0)return [@[SAPT(@"Spotify keeps offline music on a limited number of devices. This page shows them and can free a slot."),
        SAPT(@"Only devices with offline access enabled are shown. Swipe left to disable offline access. Cached tracks on that copy may become unavailable.")] componentsJoinedByString:@"\n\n"];
    return SAPT(@"Play one track online on this device, then refresh if authentication or the local device identity is unavailable.");
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==2) {
        NSString *value=index.row==0?SAPObservedValue(self.plan[@"native_read_status"]):index.row==1?SAPObservedValue(self.plan[@"direct_read_status"]):self.plan[@"free_licenses"]?[NSString stringWithFormat:@"%@ / %@",self.plan[@"free_licenses"],self.plan[@"max_licenses"]]:SAPT(@"Unavailable");
        return SAPPlainSettingsCell(@[SAPT(@"Native source"),SAPT(@"Direct source"),[NSString stringWithFormat:SAPT(@"Free / maximum slots (%@)"),self.plan[@"quota_source"]?:SAPT(@"unavailable")]][index.row],value);
    }
    if(index.section==1) {
        BOOL enable=self.actionsAllowed&&self.currentDevice&&![self.currentDevice[@"offline_enabled"]boolValue];
        NSString *title=self.actionsAllowed&&[self.currentDevice[@"offline_enabled"]boolValue]?SAPT(@"Offline enabled on this device"):SAPT(@"Enable offline on this device");
        UITableViewCell *cell=SAPSettingsCell(table,title,self.busy?SAPT(@"Checking…"):self.actionsAllowed&&[self.currentDevice[@"offline_enabled"]boolValue]?SAPT(@"Offline enabled"):enable?SAPT(@"Uses one available slot"):SAPT(@"Refresh to confirm the current registration"),@"iphone.badge.play",UIColor.systemBlueColor,NO);
        cell.userInteractionEnabled=enable;cell.selectionStyle=enable?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;return cell;
    }
    if(!self.devices.count) {
        BOOL unavailable=!self.plan||self.readError;
        return SAPPlainSettingsCell(self.busy?SAPT(@"Offline devices"):unavailable?SAPT(@"Device list unavailable"):SAPT(@"No offline-enabled devices"),
            self.busy?SAPT(@"Loading…"):unavailable?SAPT(@"Refresh to read the current list"):SAPT(@"No active offline registrations in this snapshot"));
    }
    NSDictionary *device=self.devices[index.row];NSString *cache=device[@"cache_id"]?:@"";
    NSString *suffix=[cache substringFromIndex:cache.length>8?cache.length-8:0];
    NSString *identifier=device[@"device_id"]?:@"";NSString *deviceSuffix=[identifier substringFromIndex:identifier.length>8?identifier.length-8:0];
    NSString *name=[device[@"name"]length]?device[@"name"]:SAPT(@"Spotify device");
    NSString *subtitle=[device[@"registration_status"]isEqual:@"not_registered"]?SAPT(@"Not registered (not listed)"):[device[@"offline_enabled"]boolValue]?SAPT(@"Offline enabled"):SAPT(@"Offline disabled");
    NSUInteger matchingNames=0,matchingIdentifiers=0;
    for(NSDictionary *candidate in self.devices) {
        NSString *candidateName=[candidate[@"name"]length]?candidate[@"name"]:SAPT(@"Spotify device");
        if([candidateName isEqual:name]) {
            matchingNames++;if([candidate[@"device_id"]isEqual:identifier])matchingIdentifiers++;
        }
    }
    if(matchingNames>1)subtitle=[NSString stringWithFormat:SAPT(@"%@ · Device %@"),subtitle,deviceSuffix];
    if(matchingIdentifiers>1)subtitle=[NSString stringWithFormat:SAPT(@"%@ · Cache %@"),subtitle,suffix];
    UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    UIListContentConfiguration *content=[UIListContentConfiguration subtitleCellConfiguration];
    content.text=[device[@"is_current_device"]boolValue]?[NSString stringWithFormat:SAPT(@"%@ (current)"),name]:name;content.secondaryText=subtitle;
    content.textProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    content.secondaryTextProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    content.secondaryTextProperties.color=UIColor.secondaryLabelColor;content.secondaryTextProperties.numberOfLines=0;
    cell.contentConfiguration=content;cell.accessibilityLabel=content.text;
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor;cell.selectionStyle=UITableViewCellSelectionStyleNone;
    return cell;
}
- (void)enableCurrent {
    if(!self.actionsAllowed||!self.currentDevice||[self.currentDevice[@"offline_enabled"]boolValue])return;
    self.busy=YES;[self.tableView reloadData];
    SAPEnableOfflineOnCurrentDevice(^(NSDictionary *result,NSString *error){
        self.busy=NO;[self refresh];SAPShowBanner(error?:SAPT(@"Spotify turned on offline access for this iPhone."),error!=nil);
    });
}
- (void)confirmDisable:(NSDictionary *)device {
    if(!self.actionsAllowed)return;
    NSString *cache=device[@"cache_id"],*suffix=[cache substringFromIndex:cache.length>8?cache.length-8:0];
    NSString *identifier=device[@"device_id"];NSString *deviceSuffix=[identifier substringFromIndex:identifier.length>8?identifier.length-8:0];
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:SAPT(@"Turn Off Offline Access?") message:[@[[NSString stringWithFormat:SAPT(@"%@ · Device %@ · Cache %@"),device[@"name"]?:SAPT(@"Spotify device"),deviceSuffix,suffix],SAPT(@"Downloaded music on that device may stop playing offline. Pixie checks the slot again afterwards.")] componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Turn Off") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        if(!self.actionsAllowed)return;self.busy=YES;[self.tableView reloadData];
        SAPDisableOfflineDevice(self.plan[@"id"],device[@"selection_token"],^(NSDictionary *result,NSString *error){
            self.busy=NO;[self refresh];SAPShowBanner(error?:[NSString stringWithFormat:SAPT(@"Offline access turned off. Free device slots: %@ of %@."),result[@"free_licenses"],result[@"max_licenses"]],error!=nil);
        });
    }]];[self presentViewController:confirm animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section!=0||(NSUInteger)index.row>=self.devices.count||!self.actionsAllowed)return nil;
    NSDictionary *device=self.devices[index.row];if([device[@"synthetic_record"]boolValue]||![device[@"offline_enabled"]boolValue])return nil;
    UIContextualAction *action=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:SAPT(@"Remove") handler:^(UIContextualAction *action,UIView *view,void (^done)(BOOL)){done(YES);[self confirmDisable:device];}];
    UISwipeActionsConfiguration *configuration=[UISwipeActionsConfiguration configurationWithActions:@[action]];configuration.performsFirstActionWithFullSwipe=NO;return configuration;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {[table deselectRowAtIndexPath:index animated:YES];if(index.section==1)[self enableCurrent];}
@end

// Developer controls: request mode, quota check, offline devices and logging. Pushed from the main page.
@interface SAPTroubleshootingSettings : SAPSettingsTable
@property(nonatomic) BOOL checkingCompatibility;
@property(nonatomic,copy) NSString *modeResult;
@end
@implementation SAPTroubleshootingSettings
- (void)viewDidLoad {[super viewDidLoad];self.title=SAPT(@"Troubleshooting");}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 2;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section==0?3:4;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section==0?SAPT(@"Download compatibility"):SAPT(@"Diagnostics");
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==1)return SAPT(@"Turn on Diagnostics to record each download step. Send the log with a bug report.");
    NSDictionary *mode=self.snapshot[@"key_request_mode"];
    NSMutableArray *parts=[NSMutableArray array];
    if([mode[@"detail"]length])[parts addObject:mode[@"detail"]];
    if(self.modeResult.length)[parts addObject:self.modeResult];
    [parts addObject:SAPDownloadCompatibilityText(self.snapshot[@"compatibility_check"]?:@{})];
    return [parts componentsJoinedByString:@"\n\n"];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==1) {
        NSString *title=@[SAPT(@"Diagnostics"),SAPT(@"Audio diagnostics"),SAPT(@"Send log"),SAPT(@"Reset log")][index.row];
        NSString *symbol=@[@"slider.horizontal.3",@"waveform.path.ecg",@"square.and.arrow.up",@"trash.fill"][index.row];
        UITableViewCell *cell=SAPSettingsCell(table,title,index.row==3?SAPT(@"Delete the saved log and start a new one"):nil,symbol,
            index.row==3?UIColor.systemGrayColor:UIColor.systemTealColor,index.row==1);
        if(index.row==0) {
            UISwitch *toggle=[UISwitch new];toggle.on=SAPDiagnosticsEnabled();
            toggle.accessibilityLabel=SAPT(@"Diagnostics");toggle.accessibilityIdentifier=@"SpotifyDiagnosticsSwitch";
            [toggle addTarget:self action:@selector(diagnosticsChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;
        }
        return cell;
    }
    if(index.row==2)return SAPSettingsCell(table,SAPT(@"Offline devices"),SAPT(@"See which devices keep offline music"),@"externaldrive.badge.person.crop",UIColor.systemOrangeColor,YES);
    if(index.row==1)return SAPSettingsCell(table,SAPT(@"Refresh quotas and licenses"),self.checkingCompatibility?SAPT(@"Checking…"):SAPT(@"Only reads. Nothing is reset or downloaded."),@"arrow.clockwise",UIColor.systemBlueColor,NO);
    NSDictionary *mode=self.snapshot[@"key_request_mode"];
    NSInteger configured=[mode[@"configured_mode"]integerValue];
    NSNumber *last=mode[@"last_selector_returned_mode"];
    NSString *subtitle=self.checkingCompatibility?SAPT(@"Checking quotas and licenses…"):([mode[@"configuration_source"]isEqual:@"verified_direct_instruction"]||[mode[@"configuration_source"]isEqual:@"verified_static_trace_argument"])?SAPT(@"Verified fixed argument in the executable"):
        (last && last.integerValue>=0?[NSString stringWithFormat:SAPT(@"Last selector returned %@ · authorization unconfirmed"),last]:SAPT(@"No selector invocation observed this launch"));
    UITableViewCell *cell=SAPSettingsCell(table,SAPT(@"Configured request mode"),subtitle,@"arrow.triangle.2.circlepath",UIColor.systemOrangeColor,YES);
    UILabel *status=[UILabel new];
    status.font=[[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody]scaledFontForFont:[UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightBold]];
    status.adjustsFontForContentSizeCategory=YES;
    status.text=configured<0?@"?":configured==0?@"0":@"1";
    status.accessibilityLabel=configured<0?SAPT(@"Mode unknown"):[NSString stringWithFormat:SAPT(@"Mode %@"),status.text];
    status.textColor=configured==0?UIColor.systemGreenColor:configured==1?UIColor.systemRedColor:UIColor.secondaryLabelColor;
    [status sizeToFit];cell.accessoryView=status;
    BOOL restore=[mode[@"restore_zero_supported"]boolValue];
    cell.selectionStyle=restore?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.userInteractionEnabled=restore;
    return cell;
}
- (void)applyDiagnostics:(BOOL)enabled {
    BOOL before=SAPDiagnosticsEnabled();SAPDiagnosticsSetEnabled(enabled);
    SAP_JOURNAL_ACTION(@"diagnostics_changed",@{@"before":@(before),@"after":@(SAPDiagnosticsEnabled())});[self refresh];
}
- (void)requestDiagnostics:(BOOL)enabled {
    if(enabled==SAPDiagnosticsEnabled() || self.presentedViewController)return;
    if(!enabled){[self applyDiagnostics:NO];return;}
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:SAPT(@"Turn On Detailed Logging?") message:SAPT(@"Pixie records each download step so you can send a log with a bug report. Leave it off otherwise.") preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Turn On") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){[self applyDiagnostics:YES];}]];
    [self presentViewController:confirm animated:YES completion:nil];
}
- (void)diagnosticsChanged:(UISwitch *)toggle {
    BOOL requested=toggle.on;[toggle setOn:SAPDiagnosticsEnabled() animated:YES];[self requestDiagnostics:requested];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    SAP_TRACE("ui","pixie_menu_selection",0,@{@"title":self.title?:@"",@"section":@(index.section),@"row":@(index.row)});
    if(index.section==1) {
        if(index.row==0)[self requestDiagnostics:!SAPDiagnosticsEnabled()];
        else if(index.row==1)[self.navigationController pushViewController:[SAPDetailsSettings new] animated:YES];
        else [SAPSettingsActions perform:index.row==2?SAPSettingsSendLog:SAPSettingsResetJournal];
        return;
    }
    if(self.checkingCompatibility)return;
    if(index.row==2){[self.navigationController pushViewController:[SAPOfflineDevicesSettings new] animated:YES];return;}
    if(index.row==1) {
        self.checkingCompatibility=YES;[self.tableView reloadData];
        [SAPSettingsActions refreshDownloadCompatibility:^(NSDictionary *result){
            self.checkingCompatibility=NO;[self refresh];
            BOOL complete=[result[@"status"]isEqual:@"complete"];
            SAPShowBanner(complete?SAPT(@"Check finished. The results are below."):SAPT(@"Some answers did not arrive. The results below are incomplete."),!complete);
        }];return;
    }
    NSDictionary *mode=self.snapshot[@"key_request_mode"];
    if(![mode[@"restore_zero_supported"]boolValue])return;
    UIAlertController *choice=[UIAlertController alertControllerWithTitle:SAPT(@"Restore Mode 0?") message:SAPT(@"Spotify's selector was seen returning 1. Pixie checks quotas and licenses first, then restores mode 0. Downloads may still fail.") preferredStyle:UIAlertControllerStyleAlert];
    [choice addAction:[UIAlertAction actionWithTitle:SAPT(@"Restore Mode 0") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        self.checkingCompatibility=YES;[self.tableView reloadData];
        [SAPSettingsActions setKeyRequestMode:0 completion:^(BOOL changed,NSString *reason){
            self.checkingCompatibility=NO;self.modeResult=changed?nil:reason;[self refresh];
            SAPShowBanner(changed?SAPT(@"Mode 0 restored."):SAPT(@"Mode not changed. The reason is below."),!changed);
        }];
    }]];
    [choice addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:choice animated:YES completion:nil];
}
@end

@interface SAPDownloadsSettings : SAPSettingsTable
@property(nonatomic) BOOL qualityOffer;
@property(nonatomic,strong) UIView *qualityHeader;
@property(nonatomic,strong) id qualityObserver;
@property(nonatomic) NSInteger trackState;
@property(nonatomic,copy) NSString *stateRequest;
@end
@implementation SAPDownloadsSettings
// The playing song's state, so its Download row says when it is already downloaded or on its way.
- (void)refresh {
    [super refresh];
    NSString *uri=SAPCurrentTrackURI();
    if(!uri.length){self.trackState=-1;return;}
    self.stateRequest=uri;
    __weak typeof(self) weak=self;
    SAPReadTrackOfflineState(uri,^(NSInteger state){
        if(![weak.stateRequest isEqual:uri]||weak.trackState==state)return;
        weak.trackState=state;[weak.tableView reloadData];
    });
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=SAPT(@"Pixie Download Manager");
    [self updateQualityOffer];
    __weak typeof(self) weak=self;
    self.qualityObserver=[NSNotificationCenter.defaultCenter addObserverForName:SAPNativeDownloadQualityOfferDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){[weak updateQualityOffer];}];
}
- (void)dealloc {if(_qualityObserver)[NSNotificationCenter.defaultCenter removeObserver:_qualityObserver];}
- (void)updateQualityOffer {
    self.qualityOffer=SAPShouldOfferNativeDownloadQuality();[self layoutQualityOffer];
}
- (void)qualityOfferTapped {
    // Persist suppression and remove the header before native navigation starts.
    SAPDismissNativeDownloadQualityOfferAndOpenSettings();
}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];[self layoutQualityOffer];}
- (void)layoutQualityOffer {
    if(!self.qualityOffer) {
        // Avoid assigning nil to an already empty table header on every layout.
        if(self.qualityHeader && self.tableView.tableHeaderView==self.qualityHeader)self.tableView.tableHeaderView=nil;
        self.qualityHeader=nil;return;
    }
    if(!self.qualityHeader) {
        UIView *header=UIView.new;
        UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
        UIButtonConfiguration *configuration=[UIButtonConfiguration plainButtonConfiguration];
        configuration.title=SAPT(@"Downloads use Normal quality. Tap to choose High in Spotify's settings.");
        configuration.baseForegroundColor=UIColor.systemGreenColor;
        configuration.contentInsets=NSDirectionalEdgeInsetsMake(12,0,12,0);
        configuration.titleTextAttributesTransformer=^NSDictionary *(NSDictionary *attributes){NSMutableDictionary *result=attributes.mutableCopy;result[NSFontAttributeName]=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];return result;};
        button.configuration=configuration;button.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;
        button.titleLabel.numberOfLines=0;button.titleLabel.adjustsFontForContentSizeCategory=YES;
        [button addTarget:self action:@selector(qualityOfferTapped) forControlEvents:UIControlEventTouchUpInside];
        button.translatesAutoresizingMaskIntoConstraints=NO;[header addSubview:button];
        [NSLayoutConstraint activateConstraints:@[[button.leadingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.leadingAnchor],[button.trailingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.trailingAnchor],[button.topAnchor constraintEqualToAnchor:header.topAnchor],[button.bottomAnchor constraintEqualToAnchor:header.bottomAnchor]]];
        self.qualityHeader=header;
    }
    CGFloat width=self.tableView.bounds.size.width;if(width<=0)return;
    self.qualityHeader.directionalLayoutMargins=self.tableView.directionalLayoutMargins;
    CGSize size=[self.qualityHeader systemLayoutSizeFittingSize:CGSizeMake(width,UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGRect frame=CGRectMake(0,0,width,ceil(size.height));
    BOOL resized=!CGRectEqualToRect(self.qualityHeader.frame,frame);
    if(resized)self.qualityHeader.frame=frame;
    if(self.tableView.tableHeaderView!=self.qualityHeader || resized)self.tableView.tableHeaderView=self.qualityHeader;
}
// 0 Downloaded tracks · 1 Download · 2 Export format · 3 Troubleshooting · 4 About
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 5;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if(section==1)return [self.snapshot[@"download_active"]boolValue]?3:2;
    return section==4?2:1;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return @[@"",SAPT(@"Download"),SAPT(@"Export"),@"",SAPT(@"About")][section];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==1) {
        NSDictionary *startup=self.snapshot[@"jailbreak_bootstrap"];
        if(startup&&![startup[@"native_patches_ready"]boolValue])return SAPT(@"Pixie could not set up downloads for this Spotify version. Send a log from Troubleshooting.");
        return SAPT(@"Downloads stay in Spotify and play offline there.");
    }
    if(section==2)return SAPT(@"Export saves downloaded songs as files you can keep in Files or share. Use Spotify's Share as file option. The format applies to future exports.");
    if(section==4) {
        NSString *version=NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
        return [NSString stringWithFormat:SAPT(@"Spotify %@ · Vitrine-Pixie v1.4"),version.length?version:SAPT(@"unknown version")];
    }
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==0)return SAPSettingsCell(table,SAPT(@"Downloaded tracks"),SAPT(@"Browse the music Spotify keeps offline"),@"music.note.list",UIColor.systemGreenColor,YES);
    if(index.section==2) {
        UITableViewCell *cell=SAPSettingsCell(table,SAPT(@"Use Ogg format"),nil,@"waveform",UIColor.systemBlueColor,NO);
        UISwitch *toggle=[UISwitch new];toggle.on=[SAPAudioExportFormat()isEqual:@"ogg"];toggle.accessibilityLabel=SAPT(@"Use Ogg format");
        [toggle addTarget:self action:@selector(oggFormatChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;
        cell.selectionStyle=UITableViewCellSelectionStyleNone;return cell;
    }
    if(index.section==3)return SAPSettingsCell(table,SAPT(@"Troubleshooting"),SAPT(@"Request mode, quotas, offline devices and logs"),@"wrench.and.screwdriver.fill",UIColor.systemGrayColor,YES);
    if(index.section==4)return SAPSettingsCell(table,index.row==0?@"GitHub":SAPT(@"Telegram channel"),index.row==0?@"Glongq/Vitrine-Pixie":@"@glongqforks",
        index.row==0?@"pixie.github":@"paperplane.fill",index.row==0?UIColor.whiteColor:UIColor.systemBlueColor,YES);
    BOOL active=[self.snapshot[@"download_active"]boolValue];
    NSString *title=@[active?SAPT(@"Download in progress"):SAPT(@"Download current track"),SAPT(@"Download current track's album"),SAPT(@"Cancel download")][index.row];
    NSString *subtitle=nil;
    if(index.row==0 && active)subtitle=[self.snapshot[@"download_status"]length]?self.snapshot[@"download_status"]:SAPT(@"Tap to update the status.");
    else if(index.row==0 && self.trackState==3)subtitle=SAPT(@"Downloaded");
    else if(index.row==0 && self.trackState>=4)subtitle=SAPT(@"Downloading…");
    if(index.row==1 && [self.snapshot[@"album_pending"]boolValue])subtitle=SAPT(@"Starting the album download…");
    return SAPSettingsCell(table,title,subtitle,@[@"arrow.down.circle.fill",@"square.stack.fill",@"xmark.circle.fill"][index.row],
        index.row==2?UIColor.systemOrangeColor:UIColor.systemGreenColor,NO);
}
- (void)oggFormatChanged:(UISwitch *)toggle {
    [NSUserDefaults.standardUserDefaults setObject:toggle.on?@"ogg":@"m4a" forKey:@"PixieExportFormat"];
}
- (void)confirmCancelDownload {
    if(!SAPTrackDownloadActive()){[self refresh];return;}
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:SAPT(@"Stop the Download?") message:SAPT(@"Pixie stops this download and asks Spotify to remove what it saved.") preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Keep Downloading") style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Stop Download") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){
        [SAPSettingsActions perform:SAPSettingsCancelDownload];[self refresh];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    SAP_TRACE("ui","pixie_menu_selection",0,@{@"title":self.title?:@"",@"section":@(index.section),@"row":@(index.row)});
    if(index.section==0){SAPShowOfflineLibrary(self);return;}
    if(index.section==3){[self.navigationController pushViewController:[SAPTroubleshootingSettings new] animated:YES];return;}
    if(index.section==4) {
        NSURL *url=[NSURL URLWithString:index.row==0?@"https://github.com/Glongq/Vitrine-Pixie":@"https://t.me/glongqforks"];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];return;
    }
    if(index.section!=1)return;
    if(index.row==2){[self confirmCancelDownload];return;}
    [SAPSettingsActions perform:index.row==0?SAPSettingsDownload:SAPSettingsDownloadAlbum];
}
@end

// Embedded footer is a view/data source, not a child view controller. The
// existing SwiftUI hosting controller retains sole ownership of its view tree.
@interface SAPDownloadsEntry : NSObject <UITableViewDataSource,UITableViewDelegate>
@property(nonatomic,weak) UIViewController *settingsHost;
@property(nonatomic,strong) UITableView *view;
@end
@implementation SAPDownloadsEntry
- (instancetype)init {
    if((self=[super init])) {
        self.view=[[UITableView alloc]initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
        self.view.dataSource=self;self.view.delegate=self;
        self.view.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
        self.view.rowHeight=UITableViewAutomaticDimension;self.view.estimatedRowHeight=76;
        self.view.scrollEnabled=NO;self.view.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
        self.view.backgroundColor=UIColor.clearColor;self.view.accessibilityIdentifier=@"SpotifyTrackDownloadsSection";
    }
    return self;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 1;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return 1;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return SAPT(@"Pixie Download Manager");}
- (void)tableView:(UITableView *)table willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *header=(id)view;
        header.textLabel.text=SAPT(@"Pixie Download Manager");
        header.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        header.textLabel.textColor=UIColor.secondaryLabelColor;
    }
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    return SAPSettingsCell(table,SAPT(@"Manage downloads"),SAPT(@"Download songs and albums, and see their status"),@"arrow.down.circle.fill",UIColor.systemGreenColor,YES);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(index.row==0)[self.settingsHost.navigationController pushViewController:[SAPDownloadsSettings new] animated:YES];
}
@end

@interface SAPSettingsAttachment : NSObject
@property(nonatomic,weak) UIViewController *host;
@property(nonatomic,weak) UIScrollView *scroll;
@property(nonatomic,strong) SAPDownloadsEntry *entry;
@property(nonatomic,strong) SAPBottomChrome *bottomChrome;
@property(nonatomic) CGFloat baseBottom,appliedBottom;
@property(nonatomic) BOOL observing,updating;
- (void)layout;
@end
@implementation SAPSettingsAttachment
- (void)dealloc {
    if(_observing && _scroll)[_scroll removeObserver:self forKeyPath:@"contentSize" context:SAPContentSizeContext];
}
- (void)layout {
    if(self.updating || !self.scroll || !self.host.view.window)return;
    self.updating=YES;
    UIScrollView *scroll=self.scroll;
    // Size the embedded table to its own content: lay it out at the list's width, then read its height.
    UITableView *entryTable=self.entry.view;
    if(fabs(entryTable.frame.size.width-scroll.bounds.size.width)>0.5 || entryTable.frame.size.height<1) {
        entryTable.frame=CGRectMake(0,entryTable.frame.origin.y,scroll.bounds.size.width,[[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody]scaledValueForValue:232]);
        [entryTable layoutIfNeeded];
    }
    CGFloat height=ceil(entryTable.contentSize.height);
    if(fabs(scroll.contentInset.bottom-self.appliedBottom)>0.5)self.baseBottom=scroll.contentInset.bottom;
    // Eevee ends its SwiftUI List with a separate, empty Spacer section.
    // Start after the final real footer, before that reserved blank space.
    CGFloat start=scroll.contentSize.height;
    if([scroll isKindOfClass:UICollectionView.class]) {
        UICollectionView *list=(id)scroll;
        for(NSInteger section=list.numberOfSections-1;section>=0;section--) {
            UICollectionViewLayoutAttributes *footer=[list.collectionViewLayout layoutAttributesForSupplementaryViewOfKind:UICollectionElementKindSectionFooter atIndexPath:[NSIndexPath indexPathForItem:0 inSection:section]];
            if(footer && footer.frame.size.height>1){start=CGRectGetMaxY(footer.frame);break;}
        }
    }else if([scroll isKindOfClass:UITableView.class]) {
        UITableView *list=(id)scroll;
        for(NSInteger section=list.numberOfSections-1;section>=0;section--) {
            CGRect footer=[list rectForFooterInSection:section];
            if(footer.size.height>1){start=CGRectGetMaxY(footer);break;}
        }
    }
    CGRect frame=CGRectMake(0,start,scroll.bounds.size.width,height);
    if(!CGRectEqualToRect(self.entry.view.frame,frame))self.entry.view.frame=frame;
    if(self.entry.view.superview!=scroll)[scroll addSubview:self.entry.view];
    if(scroll.subviews.lastObject!=self.entry.view)[scroll bringSubviewToFront:self.entry.view];
    CGFloat extension=MAX(0,start+height-scroll.contentSize.height);
    UIEdgeInsets inset=scroll.contentInset;
    self.appliedBottom=SAPBottomInset(scroll,self.bottomChrome,self.baseBottom)+extension;
    if(fabs(inset.bottom-self.appliedBottom)>0.5){inset.bottom=self.appliedBottom;scroll.contentInset=inset;}
    UIEdgeInsets indicator=scroll.verticalScrollIndicatorInsets;
    indicator.bottom=MAX(self.baseBottom,self.appliedBottom-extension);
    if(!UIEdgeInsetsEqualToEdgeInsets(indicator,scroll.verticalScrollIndicatorInsets))scroll.verticalScrollIndicatorInsets=indicator;
    self.updating=NO;
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if(context!=SAPContentSizeContext){[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];return;}
    if(NSThread.isMainThread)[self layout];else dispatch_async(dispatch_get_main_queue(),^{[self layout];});
}
@end
static UIScrollView *SAPSettingsList(UIView *root,CGFloat width,unsigned depth) {
    if(depth>12)return nil;
    if([root isKindOfClass:UIScrollView.class] && root.bounds.size.width>width*0.65 &&
        ([root isKindOfClass:UITableView.class] || [root isKindOfClass:UICollectionView.class]))return (id)root;
    for(UIView *view in root.subviews){UIScrollView *found=SAPSettingsList(view,width,depth+1);if(found)return found;}
    return nil;
}
static void SAPAttachSettings(UIViewController *host) {
    if(![host.title isEqual:@"EeveeSpotify"])return;
    SAPSettingsAttachment *attachment=objc_getAssociatedObject(host,SAPAttachmentKey);
    if(attachment){[attachment layout];return;}
    UIScrollView *list=SAPSettingsList(host.view,host.view.bounds.size.width,0);if(!list)return;
    attachment=[SAPSettingsAttachment new];attachment.host=host;attachment.scroll=list;
    attachment.bottomChrome=[SAPBottomChrome new];
    attachment.baseBottom=list.contentInset.bottom;attachment.appliedBottom=list.contentInset.bottom;
    SAPDownloadsEntry *entry=[SAPDownloadsEntry new];entry.settingsHost=host;attachment.entry=entry;
    [list addSubview:entry.view];
    objc_setAssociatedObject(host,SAPAttachmentKey,attachment,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [list addObserver:attachment forKeyPath:@"contentSize" options:NSKeyValueObservingOptionNew context:SAPContentSizeContext];attachment.observing=YES;
    [attachment layout];
}
static void SAPSettingsLoaded(id self,SEL selector) {originalSettingsLoad(self,selector);SAPAttachSettings(self);}
static void SAPSettingsLayout(id self,SEL selector) {originalSettingsLayout(self,selector);SAPAttachSettings(self);}
static id SAPVitrinePageInit(id self,SEL selector,NSString *title,NSString *intro,NSArray *sections,NSString *footer) {
    if([title isEqualToString:@"Vitrine"]) {
        id (*pageRow)(NSString *,UIViewController *(^)(void))=dlsym(RTLD_DEFAULT,"SGPageRow");
        id (*withTile)(id,NSString *,UIColor *)=dlsym(RTLD_DEFAULT,"SGWithTile");
        id (*section)(NSString *,NSArray *)=dlsym(RTLD_DEFAULT,"SGSection");
        if(pageRow && withTile && section) {
            id row=pageRow(SAPT(@"Pixie Download Manager"),^UIViewController *{return [SAPDownloadsSettings new];});
            row=withTile(row,@"arrow.down.circle.fill",UIColor.systemGreenColor);
            id group=section(nil,@[row]);
            if(group){sections=[sections arrayByAddingObject:group];SAP_TRACE("ui","pixie_rows_added_to_vitrine",0,@{@"added_rows":@1,@"root_title":title});}
        }else {
            settingsInstallStatus=@"vitrine_row_factories_unavailable";
        }
    }
    return originalVitrinePageInit(self,selector,title,intro,sections,footer);
}
void SAPInstallDownloadSettings(void) {
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{SAPInstallDownloadSettings();});return;}
    if(settingsInstalled)return;
    Class vitrine=NSClassFromString(@"SGModPage");
    SEL init=NSSelectorFromString(@"initWithTitle:intro:sections:footer:");
    Method method=vitrine?class_getInstanceMethod(vitrine,init):NULL;
    if(method&&method_getNumberOfArguments(method)==6) {
        originalVitrinePageInit=(void *)method_getImplementation(method);
        class_replaceMethod(vitrine,init,(IMP)SAPVitrinePageInit,method_getTypeEncoding(method));
        settingsInstalled=YES;settingsInstallStatus=@"vitrine_page_hook_installed";return;
    }
        #ifdef SAP_UI_FIXTURE
        Class cls=NSClassFromString(@"SAPFixtureEeveeSettingsViewController");
#else
        Class cls=NSClassFromString(@"EeveeSpotify.EeveeSettingsViewController");
#endif
        if(!cls)cls=NSClassFromString(@"_TtC12EeveeSpotify27EeveeSettingsViewController");
        if(!cls){settingsInstallStatus=vitrine?@"vitrine_page_signature_unavailable":@"settings_host_not_loaded";return;}
        SEL load=@selector(viewDidLoad),layout=@selector(viewDidLayoutSubviews);
        Method lm=class_getInstanceMethod(cls,load),dm=class_getInstanceMethod(cls,layout);
        if(!lm || !dm || method_getNumberOfArguments(lm)!=2 || method_getNumberOfArguments(dm)!=2){settingsInstallStatus=@"settings_host_signature_mismatch";return;}
        originalSettingsLoad=(void *)method_getImplementation(lm);originalSettingsLayout=(void *)method_getImplementation(dm);
        // Add overrides only to Eevee's existing controller; inherited UIKit methods are not changed.
        class_replaceMethod(cls,load,(IMP)SAPSettingsLoaded,method_getTypeEncoding(lm));
        class_replaceMethod(cls,layout,(IMP)SAPSettingsLayout,method_getTypeEncoding(dm));
        settingsInstalled=YES;settingsInstallStatus=@"settings_host_hook_installed";
}
