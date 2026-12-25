#import "Localization.h"
#import "DownloadCompatibility.h"
#import "OfflineDevices.h"
#import "TrackExport.h"
#import "OfflineLibraryUI.h"
#import "OfflineLibraryCatalog.h"
#import "NativeDownloadQuality.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import "AudioProbeUI.h"
#import "Diagnostics.h"
#import "DiagnosticTrace.h"
#import "TrackJournal.h"
#import "TargetProfile.h"
#import "GitHubIcon.h"
#import "PixiePageController.h"
#import "OfflineBackup.h"
#import "PixieFeedback.h"
#import "TrackDownload.h"
#import "VitrineLook.h"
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

// Without Vitrine, turning Offline access off asks the way Spotify's own switch does: a short glass bottom sheet in Spotify's fonts
// with a green Turn off pill and Cancel, plus the explicit warning that every download is removed.
static UIFont *SAPSpotifyFont(NSString *name,NSString *cyrillic,CGFloat size,UIFontWeight fallback) {
    UIFont *font=[UIFont fontWithName:name size:size];
    if(!font)return [UIFont systemFontOfSize:size weight:fallback];
    UIFontDescriptor *cyr=[UIFontDescriptor fontDescriptorWithName:cyrillic size:size];
    return [UIFont fontWithDescriptor:[font.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorCascadeListAttribute:@[cyr]}] size:size];
}
@interface SAPOfflineAccessOffSheet : UIViewController
@property(nonatomic,copy) dispatch_block_t confirmed;
@property(nonatomic,strong) UIStackView *stack;
@end
@implementation SAPOfflineAccessOffSheet
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.clearColor;
    UIVisualEffect *effect;
    if(@available(iOS 26.0,*))effect=[UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    else effect=[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
    UIVisualEffectView *material=[[UIVisualEffectView alloc]initWithEffect:effect];
    material.frame=self.view.bounds;material.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:material];
    UILabel *title=[UILabel new];title.text=SAPT(@"Turn off offline access?");
    title.font=SAPSpotifyFont(@"SpotifyMixUITitleVar-Bold",@"SpotifyMixUITitleCyrillic-Bold",20,UIFontWeightBold);
    title.textColor=UIColor.whiteColor;title.textAlignment=NSTextAlignmentCenter;title.numberOfLines=0;
    UILabel *message=[UILabel new];message.text=SAPT(@"You won't be able to play content when you're offline on this device. All your downloads will be removed.");
    message.font=SAPSpotifyFont(@"SpotifyMixUI-Regular",@"SpotifyMixUICyrillic-Regular",14,UIFontWeightRegular);
    message.textColor=[UIColor colorWithWhite:1 alpha:.7];message.textAlignment=NSTextAlignmentCenter;message.numberOfLines=0;
    UIFont *buttonFont=SAPSpotifyFont(@"SpotifyMixUI-Bold",@"SpotifyMixUICyrillic-Bold",16,UIFontWeightBold);
    UIButton *turnOff=[UIButton buttonWithType:UIButtonTypeSystem];
    [turnOff setTitle:SAPT(@"Turn off") forState:UIControlStateNormal];
    [turnOff setTitleColor:UIColor.blackColor forState:UIControlStateNormal];turnOff.titleLabel.font=buttonFont;
    turnOff.backgroundColor=[UIColor colorWithRed:30/255. green:215/255. blue:96/255. alpha:1];
    turnOff.layer.cornerRadius=24;turnOff.contentEdgeInsets=UIEdgeInsetsMake(0,24,0,24);
    [turnOff addTarget:self action:@selector(turnOff) forControlEvents:UIControlEventTouchUpInside];
    UIButton *cancel=[UIButton buttonWithType:UIButtonTypeSystem];
    [cancel setTitle:SAPT(@"Cancel") forState:UIControlStateNormal];
    [cancel setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];cancel.titleLabel.font=buttonFont;
    [cancel addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *stack=[[UIStackView alloc]initWithArrangedSubviews:@[title,message,turnOff,cancel]];
    stack.axis=UILayoutConstraintAxisVertical;stack.alignment=UIStackViewAlignmentCenter;
    [stack setCustomSpacing:10 afterView:title];[stack setCustomSpacing:24 afterView:message];[stack setCustomSpacing:12 afterView:turnOff];
    stack.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:stack];self.stack=stack;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:36],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:28],[stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-28],
        [title.widthAnchor constraintEqualToAnchor:stack.widthAnchor],[message.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
        [turnOff.heightAnchor constraintEqualToConstant:48],[cancel.heightAnchor constraintEqualToConstant:44],
    ]];
}
// The sheet is exactly as tall as its content, like Spotify's.
- (CGFloat)contentHeightForWidth:(CGFloat)width {
    [self loadViewIfNeeded];
    CGSize size=[self.stack systemLayoutSizeFittingSize:CGSizeMake(MAX(width-56,1),UILayoutFittingCompressedSize.height)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    return 36+size.height+12;
}
- (void)turnOff {dispatch_block_t confirmed=self.confirmed;self.confirmed=nil;[self dismissViewControllerAnimated:YES completion:confirmed];}
- (void)cancel {self.confirmed=nil;[self dismissViewControllerAnimated:YES completion:nil];}
@end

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

static UIImage *SAPGitHubLogo(void) {
    static UIImage *logo;static dispatch_once_t once;
    dispatch_once(&once,^{logo=[UIImage imageWithData:[NSData dataWithBytesNoCopy:(void *)SAPGitHubIconPNG length:sizeof(SAPGitHubIconPNG) freeWhenDone:NO]];});
    return logo;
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
            [SAPGitHubLogo() drawInRect:CGRectMake(3,3,24,24)];return;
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
// What a tap on a row does. It says how the row ends, and on Vitrine's pages the color of its title.
typedef NS_ENUM(NSInteger,SAPRowTap) {SAPRowStays,SAPRowOpensPage,SAPRowLeaves,SAPRowActs,SAPRowErases};
// Vitrine's square with the row's symbol, or with GitHub's logo, which is no symbol.
static UIImage *SAPVitrineTile(const SAPVitrine *look,NSString *symbol,UIColor *color) {
    if(![symbol isEqual:@"pixie.github"])return look->SGTileImageTinted(symbol,color);
    UIImage *square=look->SGTileImageTinted(@"",color);CGRect box={CGPointZero,square.size};
    UIImage *tile=[[[UIGraphicsImageRenderer alloc]initWithSize:box.size]imageWithActions:^(UIGraphicsImageRendererContext *context){
        [square drawInRect:box];[SAPGitHubLogo() drawInRect:CGRectInset(box,3,3)];
    }];
    return [tile imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
static UITableViewCell *SAPVitrineCell(const SAPVitrine *look,UITableView *table,NSString *title,NSString *subtitle,NSString *symbol,UIColor *color,SAPRowTap tap) {
    UITableViewCell *cell=look->SGDequeueCell(table,@"SAPVitrineRow");
    UIColor *ink=tap==SAPRowErases?look->SGRed():tap==SAPRowActs||tap==SAPRowLeaves?look->SGAccentMark():nil;
    look->SGFillCell(cell,title,subtitle,ink,symbol);
    if(symbol) {
        UIListContentConfiguration *content=(id)cell.contentConfiguration;
        content.image=SAPVitrineTile(look,symbol,color);cell.contentConfiguration=content;
        look->SGSeparatorFrom(cell,*look->SGTileRowInset);
    }
    if(tap==SAPRowOpensPage)cell.accessoryView=look->SGChevronView();
    if(tap==SAPRowLeaves)cell.accessoryView=look->SGOutsideArrow();
    cell.userInteractionEnabled=YES;cell.selectionStyle=tap==SAPRowStays?UITableViewCellSelectionStyleNone:UITableViewCellSelectionStyleDefault;
    cell.accessibilityLabel=title;cell.accessibilityValue=nil;
    cell.accessibilityTraits=tap==SAPRowStays?UIAccessibilityTraitNone:UIAccessibilityTraitButton;
    return cell;
}
// `symbol` nil: a row with no square, on Vitrine's pages only.
static UITableViewCell *SAPSettingsCell(UITableView *table,NSString *title,NSString *subtitle,NSString *symbol,UIColor *color,SAPRowTap tap) {
    const SAPVitrine *look=SAPVitrineLook();if(look)return SAPVitrineCell(look,table,title,subtitle,symbol,color,tap);
    BOOL chevron=tap==SAPRowOpensPage||tap==SAPRowLeaves;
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
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor;cell.accessibilityLabel=title;
    return cell;
}
// A gray value at the end of a row. On Vitrine's pages it goes under the title when it needs more than half of the row, and at
// the accessibility text sizes.
static void SAPEndWithValue(UITableView *table,UITableViewCell *cell,NSString *value) {
    const SAPVitrine *look=SAPVitrineLook();
    if(!look) {
        UILabel *label=[UILabel new];label.text=value;label.textColor=UIColor.secondaryLabelColor;
        label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];[label sizeToFit];cell.accessoryView=label;return;
    }
    cell.accessibilityValue=value;
    UILabel *label=look->SGValueLabel(value);
    CGFloat row=table.bounds.size.width-table.layoutMargins.left-table.layoutMargins.right;
    if(!look->SGAccessibilityTextSize() && label.bounds.size.width<=row/2){cell.accessoryView=label;return;}
    UIListContentConfiguration *content=(id)cell.contentConfiguration;
    content.secondaryText=content.secondaryText.length?[NSString stringWithFormat:@"%@\n%@",value,content.secondaryText]:value;
    cell.contentConfiguration=content;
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
    [super viewDidLoad];
    const SAPVitrine *look=SAPVitrineLook();
    if(look)look->SGPageLoads(self);
    else {
        self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
        self.tableView.backgroundColor=UIColor.blackColor;self.tableView.rowHeight=UITableViewAutomaticDimension;
        self.tableView.estimatedRowHeight=70;self.tableView.separatorInset=UIEdgeInsetsMake(0,64,0,20);
    }
    self.bottomChrome=[SAPBottomChrome new];
    self.baseBottom=self.appliedBottom=self.tableView.contentInset.bottom;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"] style:UIBarButtonItemStylePlain target:self action:@selector(refresh)];
}
- (void)viewWillLayoutSubviews {[super viewWillLayoutSubviews];const SAPVitrine *look=SAPVitrineLook();if(look)look->SGFitPageColumn(self);}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];[self updateBottomInset];}
- (void)viewDidAppear:(BOOL)animated {[super viewDidAppear:animated];SAP_TRACE("ui","pixie_page_appeared",0,@{@"title":self.title?:@"",@"controller":NSStringFromClass(self.class)});}
- (void)viewSafeAreaInsetsDidChange {[super viewSafeAreaInsetsDidChange];[self updateBottomInset];}
- (void)updateBottomInset {
    if(!self.tableView.window)return;
    const SAPVitrine *look=SAPVitrineLook();if(look){look->SGInsetForBars(self.tableView);return;}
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
    const SAPVitrine *look=SAPVitrineLook();if(look)look->SGPageAppears(self);
    __weak typeof(self) weak=self;
    self.changeObserver=[NSNotificationCenter.defaultCenter addObserverForName:SAPUIChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){[weak refresh];}];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];if(self.changeObserver)[NSNotificationCenter.defaultCenter removeObserver:self.changeObserver];self.changeObserver=nil;
    const SAPVitrine *look=SAPVitrineLook();if(look)look->SGPageGoes(self);
}
// Vitrine's fonts are read as a row is made.
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if(SAPVitrineLook() && ![previous.preferredContentSizeCategory isEqual:self.traitCollection.preferredContentSizeCategory])[self.tableView reloadData];
}
- (void)dealloc {if(_changeObserver)[NSNotificationCenter.defaultCenter removeObserver:_changeObserver];}
- (void)refresh {self.snapshot=[SAPSettingsActions snapshot];[self.tableView reloadData];}
// Vitrine's headings and notes. Without it these return what a table without the methods does.
- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    const SAPVitrine *look=SAPVitrineLook();NSString *title=look?[self tableView:table titleForHeaderInSection:section]:nil;
    return title.length?look->SGSectionHeaderAsIs(table,title):nil;
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    const SAPVitrine *look=SAPVitrineLook();if(!look)return UITableViewAutomaticDimension;
    return [self tableView:table titleForHeaderInSection:section].length?look->SGSectionHeaderHeight():*look->SGSectionGap;
}
- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    const SAPVitrine *look=SAPVitrineLook();NSString *note=look?[self tableView:table titleForFooterInSection:section]:nil;
    return note.length?look->SGSectionFooter(table,note):nil;
}
- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    const SAPVitrine *look=SAPVitrineLook();if(!look)return UITableViewAutomaticDimension;
    NSString *note=[self tableView:table titleForFooterInSection:section];
    return note.length?look->SGSectionFooterHeight(table,note):CGFLOAT_MIN;
}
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
    return [value isKindOfClass:NSString.class]&&[value length]?SAPT(value):SAPT(@"Unavailable");
}
static UITableViewCell *SAPPlainSettingsCell(UITableView *table,NSString *label,NSString *value) {
    if(SAPVitrineLook()){UITableViewCell *row=SAPSettingsCell(table,label,nil,nil,nil,SAPRowStays);SAPEndWithValue(table,row,value);return row;}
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
@property(nonatomic) BOOL checkingCompatibility;
@end
@implementation SAPDetailsSettings
- (void)viewDidLoad {[super viewDidLoad];self.title=SAPT(@"Download status");self.tableView.separatorInset=UIEdgeInsetsMake(0,20,0,20);}
- (void)refresh {
    NSUInteger expected=++self.detailsGeneration;__weak typeof(self) weak=self;
    [SAPSettingsActions loadDetails:NO completion:^(NSDictionary *value){
        if(weak.detailsGeneration!=expected)return;weak.snapshot=value;[weak.tableView reloadData];
    }];
}
- (void)viewWillDisappear:(BOOL)animated {self.detailsGeneration++;[super viewWillDisappear:animated];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 2;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section==0?8:7;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return @[SAPT(@"Status"),SAPT(@"Offline checks")][section];}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==0)return SAPDiagnosticsEnabled()?SAPT(@"Unique tracks by final observed state. This is the retained journal snapshot, not your entire library."):SAPT(@"Diagnostics are off. These are retained observations and may be stale. Enable Diagnostics to collect new download status.");
    return SAPT(@"Native source: Spotify's in-process offline API. Use Refresh quotas and licenses below for a new explicit check.");
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==1 && index.row==6) {
        UITableViewCell *cell=SAPSettingsCell(table,SAPT(@"Refresh quotas and licenses"),self.checkingCompatibility?SAPT(@"Checking Spotify…"):SAPT(@"Read current native quotas and device license status"),@"arrow.clockwise.circle.fill",UIColor.systemOrangeColor,self.checkingCompatibility?SAPRowStays:SAPRowActs);
        cell.userInteractionEnabled=!self.checkingCompatibility;return cell;
    }
    if(index.section==1 && index.row==5)return SAPSettingsCell(table,SAPT(@"Check current track"),SAPT(@"Read this track's native offline status"),@"checkmark.circle.fill",UIColor.systemGreenColor,SAPRowActs);
    NSDictionary *report=self.snapshot[@"report"]?:@{};NSString *label,*value;
    if(index.section==0) {
        NSArray *labels=@[SAPT(@"Downloaded"),SAPT(@"Downloading"),SAPT(@"Waiting"),SAPT(@"Paused"),SAPT(@"Errors"),SAPT(@"Limit reached"),SAPT(@"Not downloaded"),SAPT(@"Expired")];
        NSArray *keys=@[@"downloaded",@"downloading",@"waiting",@"awaiting_redownload",@"error",@"waiting_limit_exceeded",@"not_downloaded",@"expired"];
        NSDictionary *counts=report[@"track_journal"][@"state_counts"];
        label=labels[index.row];value=[counts isKindOfClass:NSDictionary.class]?SAPObservedValue(counts[keys[index.row]]?:@0):SAPT(@"Unavailable");
    }else if(index.section==1) {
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
    }
    return SAPPlainSettingsCell(table,label,value);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(index.section==1 && index.row==5)[SAPSettingsActions perform:SAPSettingsVerify];
    if(index.section==1 && index.row==6 && !self.checkingCompatibility) {
        self.checkingCompatibility=YES;[self.tableView reloadData];
        __weak typeof(self) weak=self;
        [SAPSettingsActions refreshDownloadCompatibility:^(NSDictionary *result){
            typeof(self) page=weak;if(!page)return;
            page.checkingCompatibility=NO;[page refresh];
            if(!page.viewIfLoaded.window || page.presentedViewController)return;
            UIAlertController *status=[UIAlertController alertControllerWithTitle:SAPT(@"Quota and license check") message:SAPDownloadCompatibilityText(result) preferredStyle:UIAlertControllerStyleAlert];
            [status addAction:[UIAlertAction actionWithTitle:SAPT(@"OK") style:UIAlertActionStyleCancel handler:nil]];
            SAPPresentAlert(page,status);
        }];
    }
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
    if(section==0)return SAPT(@"Only devices with offline access enabled are shown. Swipe left to disable offline access. Cached tracks on that copy may become unavailable.");
    return SAPT(@"Play one track online on this device, then refresh if authentication or the local device identity is unavailable.");
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==2) {
        NSString *value=index.row==0?SAPObservedValue(self.plan[@"native_read_status"]):index.row==1?SAPObservedValue(self.plan[@"direct_read_status"]):self.plan[@"free_licenses"]?[NSString stringWithFormat:@"%@ / %@",self.plan[@"free_licenses"],self.plan[@"max_licenses"]]:SAPT(@"Unavailable");
        return SAPPlainSettingsCell(table,@[SAPT(@"Native source"),SAPT(@"Direct source"),[NSString stringWithFormat:SAPT(@"Free / maximum slots (%@)"),self.plan[@"quota_source"]?:@"unavailable"]][index.row],value);
    }
    if(index.section==1) {
        BOOL enable=self.actionsAllowed&&self.currentDevice&&![self.currentDevice[@"offline_enabled"]boolValue];
        NSString *title=self.actionsAllowed&&[self.currentDevice[@"offline_enabled"]boolValue]?SAPT(@"Offline enabled on this device"):SAPT(@"Enable offline on this device");
        UITableViewCell *cell=SAPSettingsCell(table,title,self.busy?SAPT(@"Checking…"):self.actionsAllowed&&[self.currentDevice[@"offline_enabled"]boolValue]?SAPT(@"Offline enabled"):enable?SAPT(@"Uses one available slot"):SAPT(@"Refresh to confirm the current registration"),@"iphone.badge.play",UIColor.systemBlueColor,enable?SAPRowActs:SAPRowStays);
        cell.userInteractionEnabled=enable;cell.selectionStyle=enable?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;return cell;
    }
    if(!self.devices.count) {
        BOOL unavailable=!self.plan||self.readError;
        return SAPPlainSettingsCell(table,self.busy?SAPT(@"Offline devices"):unavailable?SAPT(@"Device list unavailable"):SAPT(@"No offline-enabled devices"),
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
    if(SAPVitrineLook())return SAPSettingsCell(table,[device[@"is_current_device"]boolValue]?[name stringByAppendingString:SAPT(@" (current)")]:name,subtitle,nil,nil,SAPRowStays);
    UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    UIListContentConfiguration *content=[UIListContentConfiguration subtitleCellConfiguration];
    content.text=[device[@"is_current_device"]boolValue]?[name stringByAppendingString:SAPT(@" (current)")]:name;content.secondaryText=subtitle;
    content.textProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    content.secondaryTextProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    content.secondaryTextProperties.color=UIColor.secondaryLabelColor;content.secondaryTextProperties.numberOfLines=0;
    cell.contentConfiguration=content;cell.accessibilityLabel=content.text;
    cell.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor;cell.selectionStyle=UITableViewCellSelectionStyleNone;
    return cell;
}
- (void)showResult:(NSString *)title message:(NSString *)message {
    if(!self.view.window)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"OK") style:UIAlertActionStyleCancel handler:nil]];SAPPresentAlert(self,alert);
}
- (void)enableCurrent {
    if(!self.actionsAllowed||!self.currentDevice||[self.currentDevice[@"offline_enabled"]boolValue])return;
    self.busy=YES;[self.tableView reloadData];
    SAPEnableOfflineOnCurrentDevice(^(NSDictionary *result,NSString *error){
        self.busy=NO;[self refresh];[self showResult:error?SAPT(@"Enable not confirmed"):SAPT(@"Offline registration confirmed") message:error?:SAPT(@"Spotify confirms offline access for this exact device. Audio playback has not been tested.")];
    });
}
- (void)confirmDisable:(NSDictionary *)device {
    if(!self.actionsAllowed)return;
    NSString *cache=device[@"cache_id"],*suffix=[cache substringFromIndex:cache.length>8?cache.length-8:0];
    NSString *identifier=device[@"device_id"];NSString *deviceSuffix=[identifier substringFromIndex:identifier.length>8?identifier.length-8:0];
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:SAPT(@"Disable offline access?") message:[NSString stringWithFormat:SAPT(@"%@ · Device %@ · Cache %@\n\nCached tracks on this copy may become unavailable offline. The registration and free slot will be verified after the command."),device[@"name"]?:SAPT(@"Spotify device"),deviceSuffix,suffix] preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Disable offline access") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        if(!self.actionsAllowed)return;self.busy=YES;[self.tableView reloadData];
        SAPDisableOfflineDevice(self.plan[@"id"],device[@"selection_token"],^(NSDictionary *result,NSString *error){
            self.busy=NO;[self refresh];[self showResult:error?SAPT(@"Disable not confirmed"):SAPT(@"Offline access disabled") message:error?:[NSString stringWithFormat:SAPT(@"Free device slots: %@ / %@."),result[@"free_licenses"],result[@"max_licenses"]]];
        });
    }]];SAPPresentAlert(self,confirm);
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section!=0||(NSUInteger)index.row>=self.devices.count||!self.actionsAllowed)return nil;
    NSDictionary *device=self.devices[index.row];if([device[@"synthetic_record"]boolValue]||![device[@"offline_enabled"]boolValue])return nil;
    UIContextualAction *action=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:SAPT(@"Remove") handler:^(UIContextualAction *action,UIView *view,void (^done)(BOOL)){done(YES);[self confirmDisable:device];}];
    UISwipeActionsConfiguration *configuration=[UISwipeActionsConfiguration configurationWithActions:@[action]];configuration.performsFirstActionWithFullSwipe=NO;return configuration;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {[table deselectRowAtIndexPath:index animated:YES];if(index.section==1)[self enableCurrent];}
@end

// The host owns the lyrics sources, queue and store: Vitrine's SGPixieLyricsBridge (its own lyrics sources), or
// EeveeSpotify's downloader. The companion only presents controls and obtains a fresh, validated native catalog
// for the explicit backfill action.
static Class SAPLyricsBridge(void) {return NSClassFromString(@"SGPixieLyricsBridge")?:NSClassFromString(@"EeveeOfflineLyricsDownloader");}
static NSDictionary *SAPLyricsSnapshot(void) {
    Class cls=SAPLyricsBridge();SEL selector=NSSelectorFromString(@"settingsSnapshot");
    return [cls respondsToSelector:selector]?((id(*)(id,SEL))objc_msgSend)(cls,selector):@{};
}
// Counts wrap only after a "·" separator, so a label never splits from its number.
static NSString *SAPLyricsCountsText(NSString *text) {
    NSString *glued=[text stringByReplacingOccurrencesOfString:@" " withString:@" "];
    return [glued stringByReplacingOccurrencesOfString:@" · " withString:@" · "];
}
// The native catalog read belongs to the download action, not to a page's lifetime.
static dispatch_block_t SAPLyricsCatalogCancel;
static id SAPLyricsCatalogObserver;
@interface SAPLyricsSettings : SAPSettingsTable
@property(nonatomic,strong) NSDictionary *lyrics;
@property(nonatomic,strong) id lyricsObserver;
@property(nonatomic) BOOL scanning,clearing;
@property(nonatomic) NSUInteger scanCompleted,scanTotal;
@property(nonatomic,strong) UIView *progressHeader,*progressPanel;
@property(nonatomic,strong) UILabel *progressTitle,*progressDetail;
@property(nonatomic,strong) UIProgressView *progressBar;
@property(nonatomic,strong) UIButton *progressAction;
@property(nonatomic,strong) NSLayoutConstraint *progressActionHeight;
@property(nonatomic) BOOL updatingProgressPanel,displayedScan,displayedRefresh;
@end
@implementation SAPLyricsSettings
- (void)viewDidLoad {[super viewDidLoad];self.title=SAPT(@"Lyrics");}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];__weak typeof(self) weak=self;
    self.lyricsObserver=[NSNotificationCenter.defaultCenter addObserverForName:@"EeveeOfflineLyricsSettingsChanged" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){[weak refresh];}];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];if(self.lyricsObserver)[NSNotificationCenter.defaultCenter removeObserver:self.lyricsObserver];self.lyricsObserver=nil;
}
- (void)dealloc {if(_lyricsObserver)[NSNotificationCenter.defaultCenter removeObserver:_lyricsObserver];}
- (void)viewDidLayoutSubviews {[super viewDidLayoutSubviews];[self layoutProgressPanel:NO];}
- (void)refresh {
    self.lyrics=SAPLyricsSnapshot();self.scanning=[self.lyrics[@"scan_active"]boolValue];
    self.scanCompleted=[self.lyrics[@"scan_completed"]unsignedIntegerValue];self.scanTotal=[self.lyrics[@"scan_total"]unsignedIntegerValue];
    [self.tableView reloadData];
    [self updateProgressPanel];
}
- (BOOL)busy {return self.scanning || ([self.lyrics[@"batch"][@"active"]boolValue] && ![self.lyrics[@"batch"][@"kind"]isEqual:@"refresh"]);}
// Match Downloaded tracks' active progress panel. Lyrics have only a Cancel action.
- (void)updateProgressPanel {
    if(self.updatingProgressPanel || !self.isViewLoaded)return;
    self.updatingProgressPanel=YES;
    NSDictionary *batch=self.lyrics[@"batch"];
    BOOL refresh=[batch[@"kind"]isEqual:@"refresh"] && !self.scanning;
    if(![self downloadsOn] || (!self.scanning && ![batch[@"active"]boolValue])) {
        if(self.progressHeader && self.tableView.tableHeaderView==self.progressHeader)self.tableView.tableHeaderView=nil;
        self.updatingProgressPanel=NO;return;
    }
    BOOL continuing=self.tableView.tableHeaderView==self.progressHeader && self.displayedScan==self.scanning && self.displayedRefresh==refresh;
    if(!self.progressHeader) {
        self.progressHeader=UIView.new;self.progressHeader.autoresizingMask=UIViewAutoresizingFlexibleWidth;
        const SAPVitrine *look=SAPVitrineLook();
        self.progressPanel=UIView.new;self.progressPanel.backgroundColor=look?look->SGCardBackground():[UIColor colorWithWhite:1 alpha:0.1008];self.progressPanel.translatesAutoresizingMaskIntoConstraints=NO;
        self.progressPanel.layer.cornerRadius=look?*look->SGCardRadius:24;self.progressPanel.layer.cornerCurve=kCACornerCurveContinuous;
        self.progressTitle=UILabel.new;self.progressTitle.font=SAPTitleFont(UIFontTextStyleFootnote);self.progressTitle.textColor=UIColor.labelColor;self.progressTitle.adjustsFontForContentSizeCategory=YES;
        self.progressTitle.numberOfLines=1;self.progressTitle.lineBreakMode=NSLineBreakByTruncatingTail;
        self.progressDetail=UILabel.new;self.progressDetail.font=SAPSubtitleFont(UIFontTextStyleCaption1);self.progressDetail.textColor=SAPSubtitleColor();self.progressDetail.adjustsFontForContentSizeCategory=YES;
        self.progressDetail.numberOfLines=2;self.progressDetail.lineBreakMode=NSLineBreakByTruncatingTail;
        for(UILabel *label in @[self.progressTitle,self.progressDetail]) {
            label.translatesAutoresizingMaskIntoConstraints=NO;[label setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        }
        self.progressBar=[[UIProgressView alloc]initWithProgressViewStyle:UIProgressViewStyleDefault];self.progressBar.progressTintColor=SAPAccentColor();self.progressBar.translatesAutoresizingMaskIntoConstraints=NO;
        self.progressAction=[UIButton buttonWithType:UIButtonTypeSystem];self.progressAction.translatesAutoresizingMaskIntoConstraints=NO;
        UIButtonConfiguration *button=[UIButtonConfiguration filledButtonConfiguration];button.buttonSize=UIButtonConfigurationSizeSmall;button.baseForegroundColor=UIColor.whiteColor;button.baseBackgroundColor=UIColor.systemGray4Color;button.cornerStyle=UIButtonConfigurationCornerStyleCapsule;
        button.contentInsets=NSDirectionalEdgeInsetsMake(5,10,5,10);button.titleLineBreakMode=NSLineBreakByTruncatingTail;
        button.titleTextAttributesTransformer=^NSDictionary *(NSDictionary *attributes){NSMutableDictionary *result=[attributes mutableCopy];result[NSFontAttributeName]=SAPSubtitleFont(UIFontTextStyleCaption1);return result;};
        self.progressAction.configuration=button;[self.progressAction setTitle:SAPT(@"Cancel") forState:UIControlStateNormal];
        [self.progressAction addTarget:self action:@selector(cancelDownload) forControlEvents:UIControlEventTouchUpInside];
        self.progressAction.titleLabel.numberOfLines=1;self.progressAction.titleLabel.adjustsFontSizeToFitWidth=YES;self.progressAction.titleLabel.minimumScaleFactor=0.6;
        self.progressActionHeight=[self.progressAction.heightAnchor constraintEqualToConstant:30];
        [self.progressHeader addSubview:self.progressPanel];
        for(UIView *child in @[self.progressTitle,self.progressDetail,self.progressBar,self.progressAction])[self.progressPanel addSubview:child];
        [NSLayoutConstraint activateConstraints:@[
            [self.progressPanel.leadingAnchor constraintEqualToAnchor:self.progressHeader.layoutMarginsGuide.leadingAnchor],
            [self.progressPanel.trailingAnchor constraintEqualToAnchor:self.progressHeader.layoutMarginsGuide.trailingAnchor],
            [self.progressPanel.topAnchor constraintEqualToAnchor:self.progressHeader.topAnchor constant:8],
            [self.progressPanel.bottomAnchor constraintEqualToAnchor:self.progressHeader.bottomAnchor constant:-8],
            [self.progressAction.topAnchor constraintEqualToAnchor:self.progressPanel.topAnchor constant:10],
            [self.progressAction.trailingAnchor constraintEqualToAnchor:self.progressPanel.trailingAnchor constant:-14],
            [self.progressAction.widthAnchor constraintEqualToConstant:76],self.progressActionHeight,
            [self.progressTitle.leadingAnchor constraintEqualToAnchor:self.progressPanel.leadingAnchor constant:16],
            [self.progressTitle.trailingAnchor constraintEqualToAnchor:self.progressAction.leadingAnchor constant:-12],
            [self.progressTitle.centerYAnchor constraintEqualToAnchor:self.progressAction.centerYAnchor],
            [self.progressDetail.leadingAnchor constraintEqualToAnchor:self.progressPanel.leadingAnchor constant:16],
            [self.progressDetail.trailingAnchor constraintEqualToAnchor:self.progressPanel.trailingAnchor constant:-16],
            [self.progressDetail.topAnchor constraintEqualToAnchor:self.progressAction.bottomAnchor constant:8],
            [self.progressBar.leadingAnchor constraintEqualToAnchor:self.progressPanel.leadingAnchor constant:16],
            [self.progressBar.trailingAnchor constraintEqualToAnchor:self.progressPanel.trailingAnchor constant:-16],
            [self.progressBar.topAnchor constraintEqualToAnchor:self.progressDetail.bottomAnchor constant:10],
            [self.progressBar.heightAnchor constraintEqualToConstant:4],
            [self.progressBar.bottomAnchor constraintEqualToAnchor:self.progressPanel.bottomAnchor constant:-14]]];
    }
    NSUInteger done=self.scanning?self.scanCompleted:[batch[@"completed"]unsignedIntegerValue];
    NSUInteger total=self.scanning?self.scanTotal:[batch[@"total"]unsignedIntegerValue];
    NSString *title=refresh?SAPT(@"Updating lyrics · %lu / %lu"):SAPT(@"Downloading lyrics · %lu / %lu");
    if(self.scanning)title=SAPT(@"Checking downloads · %lu / %lu");
    self.progressTitle.text=[NSString stringWithFormat:title,(unsigned long)done,(unsigned long)total];
    self.progressDetail.text=self.scanning?SAPT(@"Preparing lyrics download…"):
        SAPLyricsCountsText([NSString stringWithFormat:SAPT(@"Saved %@ · already saved %@ · failed %@ · not found %@"),
            batch[@"saved"]?:@0,batch[@"skipped"]?:@0,batch[@"failed"]?:@0,batch[@"not_found"]?:@0]);
    float fraction=total?MIN(1,(float)done/total):0;
    BOOL animate=continuing && self.progressBar.window!=nil && fraction>self.progressBar.progress && !UIAccessibilityIsReduceMotionEnabled();
    if(!continuing || fraction!=self.progressBar.progress || UIAccessibilityIsReduceMotionEnabled())[self.progressBar setProgress:fraction animated:animate];
    self.displayedScan=self.scanning;
    self.displayedRefresh=refresh;
    [self layoutProgressPanel:YES];self.updatingProgressPanel=NO;
}
- (void)layoutProgressPanel:(BOOL)insert {
    if(!self.progressHeader || (!insert && self.tableView.tableHeaderView!=self.progressHeader))return;
    CGFloat width=self.tableView.bounds.size.width;
    if(width<=0)return;
    UIEdgeInsets margins=self.tableView.layoutMargins;
    UIEdgeInsets headerMargins=UIEdgeInsetsMake(0,MAX(16,margins.left),0,MAX(16,margins.right));
    if(!UIEdgeInsetsEqualToEdgeInsets(headerMargins,self.progressHeader.layoutMargins))self.progressHeader.layoutMargins=headerMargins;
    CGFloat actionHeight=ceil(MAX(30,MAX(self.progressTitle.font.lineHeight,SAPSubtitleFont(UIFontTextStyleCaption1).lineHeight+10)));
    if(fabs(self.progressActionHeight.constant-actionHeight)>.5)self.progressActionHeight.constant=actionHeight;
    CGFloat detailWidth=MAX(1,width-headerMargins.left-headerMargins.right-32);
    if(fabs(self.progressDetail.preferredMaxLayoutWidth-detailWidth)>.5)self.progressDetail.preferredMaxLayoutWidth=detailWidth;
    CGFloat detailHeight=ceil([self.progressDetail sizeThatFits:CGSizeMake(detailWidth,CGFLOAT_MAX)].height);
    CGFloat height=16+10+actionHeight+8+detailHeight+10+4+14;
    CGSize size=CGSizeMake(width,height);BOOL resized=!CGSizeEqualToSize(self.progressHeader.bounds.size,size);
    if(resized)self.progressHeader.frame=(CGRect){CGPointZero,size};
    if(self.tableView.tableHeaderView!=self.progressHeader || resized)self.tableView.tableHeaderView=self.progressHeader;
}
- (void)cancelDownload {
    dispatch_block_t cancel=SAPLyricsCatalogCancel;SAPLyricsCatalogCancel=nil;
    Class cls=SAPLyricsBridge();SEL selector=NSSelectorFromString(@"cancelDownloads");
    if([cls respondsToSelector:selector])((void(*)(id,SEL))objc_msgSend)(cls,selector);
    if(cancel)cancel();
    [self refresh];
}
// Everything except the switch appears only while lyrics downloading is on.
- (BOOL)downloadsOn {return [self.lyrics[@"enabled"]boolValue];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return [self downloadsOn]?2:1;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section==0?([self downloadsOn]?2:1):2;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return section==0?SAPT(@"Downloading"):SAPT(@"Saved lyrics");}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==1)return SAPT(@"Deleting lyrics keeps your music. Removing a downloaded song also removes its saved lyrics.");
    return [NSString stringWithFormat:SAPT(@"Source: %@. Save lyrics alongside music. Turning this off keeps existing lyrics. Karaoke keeps its own switch. One song loads at a time, with at least 1 second between requests to each site; the playing song goes first."),self.lyrics[@"source"]?:@"—"];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==1) {
        if(index.row==0){
            NSUInteger count=[self.lyrics[@"tracks"]unsignedIntegerValue];
            NSString *format=count==1?SAPT(@"Lyrics for %lu song"):SAPT(@"Lyrics for %lu songs");
            NSString *title=[NSString stringWithFormat:format,(unsigned long)count];
            NSUInteger genius=[self.lyrics[@"genius_tracks"]unsignedIntegerValue];
            NSString *detail=genius?[NSString stringWithFormat:SAPT(@"From Genius: %lu"),(unsigned long)genius]:nil;
            UITableViewCell *cell=SAPSettingsCell(table,title,detail,@"music.note.list",UIColor.systemPurpleColor,SAPRowStays);
            SAPEndWithValue(table,cell,[NSByteCountFormatter stringFromByteCount:[self.lyrics[@"bytes"]longLongValue] countStyle:NSByteCountFormatterCountStyleFile]);
            cell.selectionStyle=UITableViewCellSelectionStyleNone;return cell;
        }
        UITableViewCell *cell=SAPSettingsCell(table,SAPT(@"Delete saved lyrics"),nil,@"trash.fill",UIColor.systemRedColor,SAPRowErases);
        cell.userInteractionEnabled=!self.clearing;return cell;
    }
    if(index.row==0) {
        NSString *title=SAPT(@"Download lyrics");
        UITableViewCell *cell=SAPSettingsCell(table,title,nil,@"text.quote",UIColor.systemPurpleColor,SAPRowStays);
        UISwitch *toggle=SAPNewSwitch();toggle.on=[self.lyrics[@"enabled"]boolValue];toggle.enabled=SAPLyricsBridge()!=Nil && !self.clearing;toggle.accessibilityLabel=title;
        [toggle addTarget:self action:@selector(enabledChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;cell.selectionStyle=UITableViewCellSelectionStyleNone;return cell;
    }
    NSString *detail=nil;
    if(![self.lyrics[@"available"]boolValue])detail=[self.lyrics[@"unavailable_reason"]length]?self.lyrics[@"unavailable_reason"]:SAPT(@"Turn on a lyrics source in Vitrine's Lyrics settings first");
    BOOL allSaved=[self.lyrics[@"all_saved"]boolValue];
    BOOL checking=[self.lyrics[@"statistics_loading"]boolValue];
    // Nothing is missing, but some texts came from the Genius fallback: ask the selected provider again.
    NSUInteger genius=[self.lyrics[@"genius_tracks"]unsignedIntegerValue];
    BOOL recheck=allSaved&&genius>0;
    if(![self busy] && checking)detail=SAPT(@"Checking saved lyrics…");
    else if(![self busy] && recheck)detail=[NSString stringWithFormat:SAPT(@"From Genius: %lu"),(unsigned long)genius];
    else if(![self busy] && [self.lyrics[@"library_known"]boolValue] && !allSaved)
        detail=[NSString stringWithFormat:SAPT(@"Missing lyrics for %@ songs"),self.lyrics[@"library_missing"]?:@0];
    NSString *title=recheck?SAPT(@"Re-check lyrics from Genius"):allSaved?([self.lyrics[@"library_total"]unsignedIntegerValue]?SAPT(@"All lyrics are downloaded"):SAPT(@"No downloaded songs")):SAPT(@"Download missing lyrics");
    NSString *icon=recheck?@"arrow.clockwise.circle.fill":allSaved?@"checkmark.circle.fill":@"arrow.down.circle.fill";
    BOOL acts=[self.lyrics[@"enabled"]boolValue]&&[self.lyrics[@"available"]boolValue]&&![self busy]&&!self.clearing&&(!allSaved||recheck)&&!checking;
    UITableViewCell *cell=SAPSettingsCell(table,title,detail,icon,UIColor.systemGreenColor,acts?SAPRowActs:SAPRowStays);
    cell.userInteractionEnabled=acts;
    if(!cell.userInteractionEnabled)cell.selectionStyle=UITableViewCellSelectionStyleNone;
    return cell;
}
- (void)enabledChanged:(UISwitch *)toggle {
    if(!toggle.on && SAPLyricsCatalogCancel){SAPLyricsCatalogCancel();SAPLyricsCatalogCancel=nil;self.scanning=NO;}
    Class cls=SAPLyricsBridge();SEL selector=NSSelectorFromString(@"setDownloadsEnabled:");
    if([cls respondsToSelector:selector])((void(*)(id,SEL,BOOL))objc_msgSend)(cls,selector,toggle.on);
    [UIView transitionWithView:self.tableView duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{[self refresh];} completion:nil];
}
- (void)showError:(NSString *)error {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:SAPT(@"Lyrics") message:SAPT(error) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"OK") style:UIAlertActionStyleCancel handler:nil]];SAPPresentAlert(self,alert);
}
- (void)downloadExisting {
    if([self busy] || self.clearing || ([self.lyrics[@"all_saved"]boolValue] && ![self.lyrics[@"genius_tracks"]unsignedIntegerValue]))return;
    self.scanning=YES;
    if(!SAPLyricsCatalogObserver)SAPLyricsCatalogObserver=[NSNotificationCenter.defaultCenter addObserverForName:@"EeveeOfflineLyricsSettingsChanged" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
        if(SAPLyricsCatalogCancel && ![SAPLyricsSnapshot()[@"scan_active"]boolValue]){dispatch_block_t cancel=SAPLyricsCatalogCancel;SAPLyricsCatalogCancel=nil;cancel();}
    }];
    Class bridge=SAPLyricsBridge();SEL begin=NSSelectorFromString(@"beginLibraryScan");
    if([bridge respondsToSelector:begin])((void(*)(id,SEL))objc_msgSend)(bridge,begin);
    [self refresh];__weak typeof(self) weak=self;
    SAPLyricsCatalogCancel=SAPFetchOfflineLibrary(^(NSUInteger done,NSUInteger total){
        Class cls=SAPLyricsBridge();SEL update=NSSelectorFromString(@"libraryScanProgress:total:");
        if([cls respondsToSelector:update])((void(*)(id,SEL,NSInteger,NSInteger))objc_msgSend)(cls,update,(NSInteger)done,(NSInteger)total);
        [weak refresh];
    },^(NSArray *tracks,NSString *error){
        typeof(self) self=weak;SAPLyricsCatalogCancel=nil;self.scanning=NO;
        if(![SAPLyricsSnapshot()[@"scan_active"]boolValue]){[self refresh];return;}
        if(!tracks){Class cls=SAPLyricsBridge();SEL end=NSSelectorFromString(@"endLibraryScan");if([cls respondsToSelector:end])((void(*)(id,SEL))objc_msgSend)(cls,end);[self refresh];[self showError:error?:SAPT(@"Could not verify downloaded songs")];return;}
        Class cls=SAPLyricsBridge();SEL selector=NSSelectorFromString(@"downloadForTracks:");
        if([cls respondsToSelector:selector])((void(*)(id,SEL,id))objc_msgSend)(cls,selector,tracks);
        [self refresh];
        if(!tracks.count)[self showError:SAPT(@"Spotify reported no downloaded songs")];
    });
}
- (void)deleteAll {
    if(self.clearing)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:SAPT(@"Delete all saved lyrics?") message:SAPT(@"Your music stays. Pending lyrics downloads will stop. You can download lyrics again.") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"Delete lyrics") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        if(SAPLyricsCatalogCancel){SAPLyricsCatalogCancel();SAPLyricsCatalogCancel=nil;self.scanning=NO;}
        self.clearing=YES;[self refresh];Class cls=SAPLyricsBridge();SEL selector=NSSelectorFromString(@"deleteSavedLyricsWithCompletion:");
        if([cls respondsToSelector:selector])((void(*)(id,SEL,id))objc_msgSend)(cls,selector,^(NSString *error){self.clearing=NO;[self refresh];if(error)[self showError:error];});
        else {self.clearing=NO;[self refresh];}
    }]];SAPPresentAlert(self,alert);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(index.section==1 && index.row==1){[self deleteAll];return;}
    if(index.section==0 && index.row==1){[self downloadExisting];return;}
}
@end

// Vitrine's Troubleshooting page: quota/license check, offline devices and Pixie's own diagnostics log.
// Pixie 1.5 fixes the key request argument at build time, so the old request mode row is gone.
@interface SAPTroubleshootingSettings : SAPSettingsTable
@property(nonatomic) BOOL checkingCompatibility;
@end
@implementation SAPTroubleshootingSettings
- (void)viewDidLoad {[super viewDidLoad];self.title=SAPT(@"Troubleshooting");}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 2;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section==0?2:4;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section==0?SAPT(@"Download compatibility"):SAPT(@"Diagnostics");
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section==1)return SAPT(@"Turn on Diagnostics to record each download step. Send the log with a bug report.");
    return SAPDownloadCompatibilityText(self.snapshot[@"compatibility_check"]?:@{});
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(index.section==1) {
        NSString *title=@[SAPT(@"Diagnostics"),SAPT(@"Audio diagnostics"),SAPT(@"Send log"),SAPT(@"Reset log")][index.row];
        NSString *symbol=@[@"slider.horizontal.3",@"waveform.path.ecg",@"square.and.arrow.up",@"trash.fill"][index.row];
        UITableViewCell *cell=SAPSettingsCell(table,title,index.row==3?SAPT(@"Delete the saved log and start a new one"):nil,symbol,
            index.row==3?UIColor.systemGrayColor:UIColor.systemTealColor,(SAPRowTap[]){SAPRowStays,SAPRowOpensPage,SAPRowActs,SAPRowErases}[index.row]);
        if(index.row==0) {
            UISwitch *toggle=SAPNewSwitch();toggle.on=SAPDiagnosticsEnabled();
            toggle.accessibilityLabel=SAPT(@"Diagnostics");toggle.accessibilityIdentifier=@"SpotifyDiagnosticsSwitch";
            [toggle addTarget:self action:@selector(diagnosticsChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;
        }
        return cell;
    }
    if(index.row==1)return SAPSettingsCell(table,SAPT(@"Offline devices"),SAPT(@"See which devices keep offline music"),@"externaldrive.badge.person.crop",UIColor.systemOrangeColor,SAPRowOpensPage);
    return SAPSettingsCell(table,SAPT(@"Refresh quotas and licenses"),self.checkingCompatibility?SAPT(@"Checking…"):SAPT(@"Only reads. Nothing is reset or downloaded."),@"arrow.clockwise",UIColor.systemBlueColor,self.checkingCompatibility?SAPRowStays:SAPRowActs);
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
    SAPPresentAlert(self,confirm);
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
    if(index.row==1){[self.navigationController pushViewController:[SAPOfflineDevicesSettings new] animated:YES];return;}
    self.checkingCompatibility=YES;[self.tableView reloadData];
    [SAPSettingsActions refreshDownloadCompatibility:^(NSDictionary *result){
        self.checkingCompatibility=NO;[self refresh];
        BOOL complete=[result[@"status"]isEqual:@"complete"];
        SAPShowBanner(complete?SAPT(@"Check finished. The results are below."):SAPT(@"Some answers did not arrive. The results below are incomplete."),!complete);
    }];
}
@end

@interface SAPDownloadsSettings : SAPSettingsTable
@property(nonatomic) BOOL changingBackup;
@property(nonatomic,strong) id accessObserver;
@property(nonatomic) BOOL qualityOffer;
@property(nonatomic,strong) id qualityObserver;
@end
@implementation SAPDownloadsSettings
- (void)viewDidLoad {
    [super viewDidLoad];self.title=SAPT(@"Pixie Download Manager");
    [self updateQualityOffer];
    __weak typeof(self) weak=self;
    self.qualityObserver=[NSNotificationCenter.defaultCenter addObserverForName:SAPNativeDownloadQualityOfferDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){[weak updateQualityOffer];}];
    self.accessObserver=[NSNotificationCenter.defaultCenter addObserverForName:SAPOfflineAccessDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){[weak refreshBackup];}];
}
- (void)dealloc {
    if(_qualityObserver)[NSNotificationCenter.defaultCenter removeObserver:_qualityObserver];
    if(_accessObserver)[NSNotificationCenter.defaultCenter removeObserver:_accessObserver];
}
// Offline Backup is the download section's row. Its switch is Spotify's own Offline access, followed live as Spotify's
// settings follow it and changed at once through the same core command; while it is on, the row shows the backup's
// track count (read when the menu opens or the switch turns on) and a tap opens Spotify's backup page.
- (void)refreshBackup {
    [self.tableView reloadData];
    if(SAPOfflineAccessLastState()!=1)return;
    __weak typeof(self) weak=self;
    SAPOfflineBackupRefreshCount(^(__unused NSInteger count){[weak.tableView reloadData];});
}
- (NSString *)backupDetail {
    NSInteger state=SAPOfflineAccessLastState(),count=SAPOfflineBackupLastCount();
    if(self.changingBackup)return SAPT(@"Changing…");
    if(state<0)return SAPT(@"Spotify did not answer");
    if(state==0)return SAPT(@"Off");
    return count<0?SAPT(@"Open in Spotify"):[NSString stringWithFormat:SAPT(@"%@ tracks · open in Spotify"),@(count)];
}
- (void)setBackup:(BOOL)enabled {
    self.changingBackup=YES;[self.tableView reloadData];
    __weak typeof(self) weak=self;
    SAPOfflineAccessSet(enabled,^(BOOL accepted,NSString *error){
        typeof(self) page=weak;if(!page)return;
        page.changingBackup=NO;[page.tableView reloadData];
        if(accepted||page.presentedViewController)return;
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:SAPT(@"Downloads") message:[NSString stringWithFormat:SAPT(@"Spotify did not change Offline access. %@"),error?:@""] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SAPT(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        SAPPresentAlert(page,alert);
    });
}
- (void)backupChanged:(UISwitch *)toggle {
    BOOL requested=toggle.on;[toggle setOn:SAPOfflineAccessLastState()==1 animated:YES];
    if(requested){[self setBackup:YES];return;}
    // Turning Offline access off removes every download, so it is confirmed first: as Vitrine asks before it erases something,
    // or without Vitrine in Spotify's own sheet style.
    __weak typeof(self) weak=self;
    dispatch_block_t confirmed=^{[weak setBackup:NO];};
    const SAPVitrine *look=SAPVitrineLook();
    if(look) {
        look->SGAskToErase(SAPT(@"Turn off offline access?"),SAPT(@"You won't be able to play content when you're offline on this device. All your downloads will be removed."),SAPT(@"Turn off"),confirmed);
        return;
    }
    if(@available(iOS 16.0,*)) {
        SAPOfflineAccessOffSheet *sheet=[SAPOfflineAccessOffSheet new];sheet.confirmed=confirmed;
        sheet.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;sheet.modalPresentationStyle=UIModalPresentationPageSheet;
        UISheetPresentationController *presentation=sheet.sheetPresentationController;
        CGFloat height=[sheet contentHeightForWidth:self.view.window.bounds.size.width?:UIScreen.mainScreen.bounds.size.width];
        presentation.detents=@[[UISheetPresentationControllerDetent customDetentWithIdentifier:@"pixie.offline-access-off" resolver:^CGFloat(__unused id<UISheetPresentationControllerDetentResolutionContext> context){return height;}]];
        presentation.prefersGrabberVisible=YES;
        // The glass material is the sheet's own view; the presentation adds no second background.
        if(@available(iOS 26.1,*))presentation.backgroundEffect=[UIColorEffect effectWithColor:UIColor.clearColor];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:SAPT(@"Turn off offline access?") message:SAPT(@"You won't be able to play content when you're offline on this device. All your downloads will be removed.") preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:SAPT(@"Turn off") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action){confirmed();}]];
    SAPPresentAlert(self,confirm);
}
// The download-quality offer is a real first section with one row in the same style as every other menu row.
// It is shown only while Spotify's download quality is Normal and has never been High; a tap hides it for good.
- (void)updateQualityOffer {
    BOOL offer=SAPShouldOfferNativeDownloadQuality();
    if(offer==self.qualityOffer)return;
    self.qualityOffer=offer;[self.tableView reloadData];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];[self updateQualityOffer];[self refreshBackup];}
- (void)qualityOfferTapped {
    // Persist suppression before native navigation starts; the notification then removes the row.
    SAPDismissNativeDownloadQualityOfferAndOpenSettings();
}
// Topics: 0 download and Offline Backup, 1 download compatibility, 2 export, 3 lyrics, 4 troubleshooting, 5 about.
// While Offline access is off Spotify keeps no downloads, so export is hidden. Saved lyrics stay, so their section
// stays. Lyrics come from the host's sources (Vitrine's Lyrics sources). Troubleshooting is Vitrine's page: quotas,
// offline devices and Pixie's own diagnostics log, so Offline devices is there only, not on this page.
// Topics: 0 Offline Backup, 2 Export, 3 Lyrics, 4 Troubleshooting, 5 About.
// Offline Backup's row is there only when the build patched Spotify for it (SAPOfflineBackupPatched); without the patch
// Pixie never asks Spotify for its state. The section then stays only to show why downloads could not start.
- (NSString *)startupFailure {
    NSDictionary *startup=self.snapshot[@"jailbreak_bootstrap"];
    if(!startup||[startup[@"native_patches_ready"]boolValue])return nil;
    return [NSString stringWithFormat:SAPT(@"Pixie could not initialize downloads (%@). Supported Spotify: %@. Detected: %@. Menu and logs remain available."),startup[@"reason"],@SAP_SPOTIFY_VERSION,startup[@"detected_spotify_version"]];
}
- (NSArray<NSNumber *> *)topics {
    NSMutableArray *topics=[NSMutableArray array];
    if(SAPOfflineBackupPatched()||self.startupFailure)[topics addObject:@0];
    if(SAPOfflineAccessLastState()!=0)[topics addObject:@2];
    if(SAPLyricsBridge())[topics addObject:@3];
    [topics addObjectsFromArray:@[@4,@5]];
    return topics;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return self.topics.count+(self.qualityOffer?1:0);}
- (NSInteger)topic:(NSInteger)section {return self.topics[section].integerValue;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if(self.qualityOffer){if(section==0)return 1;section--;}
    section=[self topic:section];
    if(section==0)return SAPOfflineBackupPatched()?1:0;   // Offline Backup
    if(section==3)return 1;
    if(section==4)return 1;   // Troubleshooting
    return 2;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if(self.qualityOffer){if(section==0)return nil;section--;}
    NSInteger topic=[self topic:section];
    if(topic==0&&!SAPOfflineBackupPatched())return nil;
    return @[SAPT(@"Download and Offline Backup"),@"",SAPT(@"Export"),SAPT(@"Lyrics"),@"",SAPT(@"About")][topic];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(self.qualityOffer){if(section==0)return nil;section--;}
    section=[self topic:section];
    if(section==0) {
        NSString *failure=self.startupFailure;
        if(failure)return failure;
        // Export has its own footer, so this one does not repeat it.
        return [NSString stringWithFormat:@"%@\n\n%@",SAPT(@"Downloads stay in Spotify."),SAPT(@"New tracks show up in Offline Backup after Spotify is restarted. The switch is Spotify's own Offline access.")];
    }
    if(section==2)return SAPT(@"Export downloaded Spotify audio to external apps or Files from Pixie or Spotify’s Share as file option. Choose a destination in the share sheet. The selected format applies to future exports.");
    if(section==3)return SAPT(@"Download lyrics for downloaded songs and manage the saved lyrics.");
    if(section==5) {
        NSString *version=NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
        return [NSString stringWithFormat:SAPT(@"Spotify %@ · Vitrine-Pixie v1.5"),version.length?version:SAPT(@"unknown version")];
    }
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if(self.qualityOffer) {
        if(index.section==0)return SAPSettingsCell(table,SAPT(@"Download quality is Normal"),SAPT(@"Tap to switch to High in Spotify settings"),@"arrow.up.circle.fill",UIColor.systemGreenColor,SAPRowOpensPage);
        index=[NSIndexPath indexPathForRow:index.row inSection:index.section-1];
    }
    index=[NSIndexPath indexPathForRow:index.row inSection:[self topic:index.section]];
    NSString *title,*subtitle=nil,*symbol;UIColor *color;
    if(index.section==0) {
        NSInteger state=SAPOfflineAccessLastState();
        UITableViewCell *cell=SAPSettingsCell(table,SAPT(@"Downloads"),[self backupDetail],@"clock.arrow.circlepath",UIColor.systemIndigoColor,SAPRowStays);
        UISwitch *toggle=SAPNewSwitch();toggle.on=state==1;toggle.enabled=state>=0&&!self.changingBackup;toggle.accessibilityLabel=SAPT(@"Downloads");
        [toggle addTarget:self action:@selector(backupChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;
        cell.selectionStyle=state==1?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
        return cell;
    }
    if(index.section==2) {
        if(index.row==1)return SAPSettingsCell(table,SAPT(@"Downloaded tracks"),SAPT(@"Browse Spotify offline music"),@"music.note.list",UIColor.systemGreenColor,SAPRowOpensPage);
        UITableViewCell *cell=SAPSettingsCell(table,SAPT(@"Use Ogg format"),nil,@"waveform",UIColor.systemBlueColor,SAPRowStays);
        UISwitch *toggle=SAPNewSwitch();toggle.on=[SAPAudioExportFormat()isEqual:@"ogg"];toggle.accessibilityLabel=SAPT(@"Use Ogg format");
        [toggle addTarget:self action:@selector(oggFormatChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;
        cell.selectionStyle=UITableViewCellSelectionStyleNone;return cell;
    }else if(index.section==3) {
        return SAPSettingsCell(table,SAPT(@"Lyrics downloads"),nil,@"arrow.down.circle.fill",UIColor.systemPurpleColor,SAPRowOpensPage);
    }else if(index.section==4) {
        title=SAPT(@"Troubleshooting");subtitle=SAPT(@"Quotas, offline devices and logs");
        symbol=@"wrench.and.screwdriver.fill";color=UIColor.systemGrayColor;
    }else {
        return SAPSettingsCell(table,index.row==0?@"GitHub":SAPT(@"Telegram channel"),index.row==0?@"Glongq/Vitrine-Pixie":@"@glongqforks",
            index.row==0?@"pixie.github":@"paperplane.fill",index.row==0?UIColor.whiteColor:UIColor.systemBlueColor,SAPRowLeaves);
    }
    UITableViewCell *cell=SAPSettingsCell(table,title,subtitle,symbol,color,SAPRowOpensPage);
    return cell;
}
- (void)oggFormatChanged:(UISwitch *)toggle {
    [NSUserDefaults.standardUserDefaults setObject:toggle.on?@"ogg":@"m4a" forKey:@"PixieExportFormat"];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(self.qualityOffer) {
        if(index.section==0){SAP_TRACE("ui","pixie_menu_selection",0,@{@"title":self.title?:@"",@"item":@"download_quality_offer"});[self qualityOfferTapped];return;}
        index=[NSIndexPath indexPathForRow:index.row inSection:index.section-1];
    }
    index=[NSIndexPath indexPathForRow:index.row inSection:[self topic:index.section]];
    SAP_TRACE("ui","pixie_menu_selection",0,@{@"title":self.title?:@"",@"section":@(index.section),@"row":@(index.row)});
    if(index.section==2) {
        if(index.row==1){SAPShowOfflineLibrary(self);return;}
        return;
    }
    if(index.section==3){[self.navigationController pushViewController:[SAPLyricsSettings new] animated:YES];return;}
    if(index.section==4){[self.navigationController pushViewController:[SAPTroubleshootingSettings new] animated:YES];return;}
    if(index.section==5) {
        NSURL *url=[NSURL URLWithString:index.row==0?@"https://github.com/Glongq/Vitrine-Pixie":@"https://t.me/glongqforks"];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];return;
    }
    if(index.section==0) {
        // Spotify's own Offline Backup page is spotify:cached-files; spotify:offline-backup is only its playback context.
        if(SAPOfflineAccessLastState()==1)[UIApplication.sharedApplication openURL:[NSURL URLWithString:@"spotify:cached-files"] options:@{} completionHandler:nil];
        return;
    }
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
    return SAPSettingsCell(table,SAPT(@"Manage downloads"),SAPT(@"Current track, mode and download status"),@"arrow.down.circle.fill",UIColor.systemGreenColor,SAPRowOpensPage);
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
@property(nonatomic) CGFloat baseBottom,appliedBottom,measuredWidth,measuredHeight;
@property(nonatomic,copy) NSString *measuredCategory;
@property(nonatomic) BOOL observing,updating;
- (void)layout;
@end
@implementation SAPSettingsAttachment
// The entry is a non-scrolling table whose height is whatever its rows, section header and footer need. Measure it
// (once per width and text size) instead of reserving a fixed height: a fixed one left a blank gap and pushed
// the group too low whenever its row count changed.
- (CGFloat)entryHeightForWidth:(CGFloat)width {
    NSString *category=self.scroll.traitCollection.preferredContentSizeCategory;
    if(self.measuredHeight>0 && fabs(self.measuredWidth-width)<0.5 && [self.measuredCategory isEqual:category])return self.measuredHeight;
    UITableView *table=self.entry.view;
    table.frame=CGRectMake(0,0,width,800);[table reloadData];[table layoutIfNeeded];
    CGFloat height=ceil(table.contentSize.height);
    if(height<1)return [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody]scaledValueForValue:130];
    self.measuredWidth=width;self.measuredHeight=height;self.measuredCategory=category;return height;
}
- (void)dealloc {
    if(_observing && _scroll)[_scroll removeObserver:self forKeyPath:@"contentSize" context:SAPContentSizeContext];
}
- (void)layout {
    if(self.updating || !self.scroll || !self.host.view.window)return;
    self.updating=YES;
    UIScrollView *scroll=self.scroll;
    CGFloat height=[self entryHeightForWidth:scroll.bounds.size.width];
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
    // Newer EeveeSpotify lists the download manager as a row of its own; do not add a second entry.
    if(dlsym(RTLD_DEFAULT,"EeveePixieDownloadsRowProvided"))return;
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
__attribute__((visibility("default"))) UIViewController *SAPCreateDownloadsSettings(void) {return [SAPDownloadsSettings new];}
// The lyrics page, also created directly by the UI fixtures.
__attribute__((visibility("default"))) UIViewController *SAPCreateLyricsSettings(void) {return [SAPLyricsSettings new];}
// Vitrine's settings rows and sections (tweak/Sources/Settings/SGModPage.h), as far as Pixie uses them.
@protocol SAPVitrineRow <NSObject>
@property(nonatomic,copy) NSString *symbol;
@property(nonatomic,copy) UIViewController *(^page)(void);
@property(nonatomic,copy) NSString *(^value)(void);
@end
@protocol SAPVitrineSection <NSObject>
@property(nonatomic,copy) NSArray<id<SAPVitrineRow>> *rows;
@end
// The section with Vitrine's About row, More, found by that row's symbol as Clover finds it (vendor/clover, Host.m), so
// the two stand beside each other.
static id<SAPVitrineSection> SAPVitrineMore(NSArray<id<SAPVitrineSection>> *sections) {
    for(id<SAPVitrineSection> section in sections)for(id<SAPVitrineRow> row in section.rows)
        if([row.symbol isEqualToString:@"info.circle"] && row.page && row.value)return section;
    return nil;
}
static id SAPVitrinePageInit(id self,SEL selector,NSString *title,NSString *intro,NSArray *sections,NSString *footer) {
    if([title isEqualToString:@"Vitrine"]) {
        id (*pageRow)(NSString *,UIViewController *(^)(void))=dlsym(RTLD_DEFAULT,"SGPageRow");
        id (*withTile)(id,NSString *,UIColor *)=dlsym(RTLD_DEFAULT,"SGWithTile");
        id<SAPVitrineSection> more=SAPVitrineMore(sections);
        if(pageRow && withTile && more) {
            id<SAPVitrineRow> row=pageRow(SAPT(@"Pixie Download Manager"),^UIViewController *{return [SAPDownloadsSettings new];});
            row=withTile(row,@"arrow.down.circle.fill",UIColor.systemGreenColor);
            row.value=^NSString *{return @"1.5";}; // The version at the foot of Pixie's page.
            more.rows=[more.rows arrayByAddingObject:row];
            SAP_TRACE("ui","pixie_rows_added_to_vitrine",0,@{@"added_rows":@1,@"root_title":title});
        }else {
            settingsInstallStatus=more?@"vitrine_row_factories_unavailable":@"vitrine_more_section_unavailable";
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
