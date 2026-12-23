#define SHADER_HOST_IMPLEMENTATION
#import "Host.h"
#import <dlfcn.h>

#define HOST_STORAGE(name) __typeof__(&name) shaderHost_##name;
SHADER_HOST_API(HOST_STORAGE)
#undef HOST_STORAGE

static void *hostImage;
static NSString *status;
static NSString *missingAPI;
static BOOL ready;
typedef id __attribute__((ns_returns_retained)) (*PageInit)(id __attribute__((ns_consumed)), SEL,
    NSString *, NSString *, NSArray *, NSString *);
static PageInit originalInit;
static void (*originalAppear)(SGModPage *, SEL, BOOL);
static char shadersRowKey;
static UITableViewCell *(*originalCell)(SGModPage *, SEL, UITableView *, NSIndexPath *);

// Stock hosts only accept SF Symbol names. Replace the finished tile just
// for Clover's two rows, retaining each host's labels, switch and accessories.
static UITableViewCell *cloverCell(SGModPage *page, SEL cmd, UITableView *table, NSIndexPath *path) {
    UITableViewCell *cell = originalCell(page, cmd, table, path);
    UIListContentConfiguration *content = (id)cell.contentConfiguration;
    if (![content isKindOfClass:UIListContentConfiguration.class] ||
        (![content.text isEqualToString:SGCloverName] && ![content.text isEqualToString:SGCloverSwitch])) return cell;
    content.image = SGCloverTile();
    cell.contentConfiguration = content;
    cell.separatorInset = UIEdgeInsetsMake(0, 58, 0, 0);
    return cell;
}

void *ShaderHostSymbol(const char *name) {
    return hostImage ? dlsym(hostImage, name) : NULL;
}

BOOL ShaderHostHook(Class cls, SEL selector, IMP replacement, IMP *previous) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!method) return NO;
    *previous = method_getImplementation(method);
    class_replaceMethod(cls, selector, replacement, method_getTypeEncoding(method));
    return YES;
}

static Ivar typedIvar(id object, const char *name, const char *type) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *actual = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return actual && strncmp(actual, type, strlen(type)) == 0 ? ivar : NULL;
}

id ShaderHostObject(id object, const char *name) {
    Ivar ivar = typedIvar(object, name, "@");
    return ivar ? object_getIvar(object, ivar) : nil;
}

NSInteger ShaderHostInteger(id object, const char *name, NSInteger fallback) {
    Ivar ivar = typedIvar(object, name, @encode(NSInteger));
    if (!ivar) return fallback;
    NSInteger value;
    memcpy(&value, (const char *)(__bridge const void *)object + ivar_getOffset(ivar), sizeof(value));
    return value;
}

CGFloat ShaderHostFloat(id object, const char *name, CGFloat fallback) {
    Ivar ivar = typedIvar(object, name, @encode(CGFloat));
    if (!ivar) return fallback;
    CGFloat value;
    memcpy(&value, (const char *)(__bridge const void *)object + ivar_getOffset(ivar), sizeof(value));
    return value;
}

BOOL ShaderHostBool(id object, const char *name) {
    Ivar ivar = typedIvar(object, name, @encode(BOOL));
    return ivar && *((const BOOL *)((const char *)(__bridge const void *)object + ivar_getOffset(ivar)));
}

NSString *ShaderHostPreferenceString(NSString *key) {
    return [NSUserDefaults.standardUserDefaults stringForKey:key];
}

SGModPage *ShaderHostPage(NSString *title, NSString *intro, NSArray *sections, NSString *footer) {
    return [[NSClassFromString(@"SGModPage") alloc] initWithTitle:title intro:intro sections:sections footer:footer];
}

static NSString *versionOfModRow(SGModRow *row) {
    if (![row.symbol isEqualToString:@"info.circle"] || !row.page || !row.value) return nil;
    NSString *version = row.value();
    return [version isKindOfClass:NSString.class] && version.length ? version : @"unknown version";
}

// Match the root controller and use the Mod descriptor, even when its title is translated.
static id __attribute__((ns_returns_retained))
rootInit(id self __attribute__((ns_consumed)), SEL cmd, NSString *title, NSString *intro,
         NSArray<SGModSection *> *sections, NSString *footer) {
    BOOL retrine = [title isEqualToString:@"Retrine"];
    SGModRow *shaders = nil;
    if (retrine || [title isEqualToString:@"Vitrine"]) {
        for (SGModSection *section in sections) {
            if ([section.rows indexOfObjectPassingTest:^BOOL(SGModRow *row, NSUInteger index, BOOL *stop) {
                return [row.title isEqualToString:SGCloverName] || [row.title isEqualToString:@"Shaders"];
            }] != NSNotFound) break;
            NSString *version = nil;
            for (SGModRow *row in section.rows) if ((version = versionOfModRow(row))) break;
            if (!version) continue;
            NSString *reference = retrine ? @"1.0.2-beta.2" : @"1.0.0-beta.22";
            status = [version isEqualToString:reference] ? nil :
                [NSString stringWithFormat:@"Experimental support: %@ %@. The reference release is %@.",
                    title, version, reference];
            shaders = [NSClassFromString(@"SGModRow") new];
            if (!shaders) break;
            shaders.title = SGCloverName;
            shaders.value = ^NSString *{ return SGCloverVersion; };
            shaders.page = ^{
                NSString *footer = status;
                if (!ready) {
                    NSString *unavailable = [@"Missing host functions: " stringByAppendingString:missingAPI];
                    footer = footer ? [NSString stringWithFormat:@"%@\n\n%@", footer, unavailable] : unavailable;
                }
                return ShaderHostPage(SGCloverName, nil, ready ? SGShaderPortSections() : @[], footer);
            };
            shaders.symbol = SGCloverSymbol;
            shaders.tint = UIColor.systemGreenColor;
            if (status) shaders.subtitle = @"Experimental support";
            section.rows = [section.rows arrayByAddingObject:shaders];
            break;
        }
    }
    // The initializer can return a different object; associate the row with that page.
    id page = originalInit(self, cmd, title, intro, sections, footer);
    if (page && shaders) objc_setAssociatedObject(page, &shadersRowKey, shaders, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return page;
}

static void rootAppear(SGModPage *page, SEL cmd, BOOL animated) {
    SGModRow *shaders = objc_getAssociatedObject(page, &shadersRowKey);
    if (shaders) {
        BOOL vitrine = [page respondsToSelector:@selector(settingsSections)] &&
                       [page respondsToSelector:@selector(replaceSettingsSections:)];
        SEL getter = vitrine ? @selector(settingsSections) : NSSelectorFromString(@"sections");
        NSArray *sections = [page respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(page, getter) : nil;
        for (SGModSection *section in sections) {
            if (![section.rows containsObject:shaders] || section.rows.lastObject == shaders) continue;
            NSMutableArray *rows = [section.rows mutableCopy];
            [rows removeObjectIdenticalTo:shaders];
            [rows addObject:shaders];
            section.rows = rows;
            if (vitrine) [page replaceSettingsSections:sections];
            else [page refreshVisibility];
            break;
        }
    }
    originalAppear(page, cmd, animated);
}

__attribute__((constructor))
static void startCompanion(void) {
    // Other injected dylibs may load before or after this one. Wait until their classes and
    // constructors are in place, but install before the first settings or player presentation.
    dispatch_async(dispatch_get_main_queue(), ^{
        Class page = NSClassFromString(@"SGModPage");
        SEL pageInit = @selector(initWithTitle:intro:sections:footer:);
        Method initializer = page ? class_getInstanceMethod(page, pageInit) : NULL;
        // Pixie can replace the initializer before we run. Its IMP belongs to
        // SpotifyAudioProbe, but the class and host APIs belong to spotifyglass.
        const char *path = initializer ? class_getImageName(page) : NULL;
        if (!path) return;
        hostImage = dlopen(path, RTLD_LAZY | RTLD_NOLOAD | RTLD_FIRST);
        if (!hostImage) SGLog(@"Shaders: cannot open %s: %s", path, dlerror());
        if (!hostImage || ShaderHostSymbol("SGShaderPortSection") || ShaderHostSymbol("SGShaderPortSections")) return;
        NSMutableArray *missing = [NSMutableArray array];
#define HOST_BIND(name) \
        shaderHost_##name = ShaderHostSymbol(#name); \
        if (!shaderHost_##name) [missing addObject:@#name];
        SHADER_HOST_API(HOST_BIND)
#undef HOST_BIND
        ready = !missing.count;
        missingAPI = [missing componentsJoinedByString:@", "];
        if (!ready) SGLog(@"Shaders: %s is missing %@", path, missingAPI);
        ShaderHostHook(page, pageInit, (IMP)rootInit, (IMP *)&originalInit);
        ShaderHostHook(page, @selector(viewWillAppear:), (IMP)rootAppear, (IMP *)&originalAppear);
        ShaderHostHook(page, @selector(tableView:cellForRowAtIndexPath:), (IMP)cloverCell, (IMP *)&originalCell);
        if (!ready) return;
        if (SGShaderPortOn()) SGShaderPortPreloadLibrary();
        ShaderHostInstallPlayer();
        ShaderHostInstallLyrics();
        ShaderHostInstallLockScreen();
    });
}
