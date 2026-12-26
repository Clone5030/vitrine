#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "AppIcon.h"

// The names Info.plist declares, sorted, so the list reads the same each time.
static NSArray<NSString *> *iconNames(void) {
    NSDictionary *icons = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleIcons"];
    NSDictionary *alternates = [icons isKindOfClass:NSDictionary.class] ? icons[@"CFBundleAlternateIcons"] : nil;
    if (![alternates isKindOfClass:NSDictionary.class]) return @[];
    return [alternates.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

static NSString *label(NSString *name) {
    return name ? [name stringByReplacingOccurrencesOfString:@"_" withString:@" "] : @"Default";
}

// The icon as its card shows it, nil for one that has no file. add-icons.sh puts an icon's files beside Info.plist
// under its name. The card rounds it.
static UIImage *picture(NSString *name, CGSize size) {
    if (!name) {
        NSDictionary *primary = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleIcons"][@"CFBundlePrimaryIcon"];
        name = [primary[@"CFBundleIconFiles"] lastObject];
    }
    UIImage *icon = name ? [UIImage imageNamed:name] : nil;
    if (!icon) return nil;
    CGRect box = (CGRect){CGPointZero, size};
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.blackColor setFill];   // what iOS puts under an icon that is transparent
        UIRectFill(box);
        [icon drawInRect:box];
    }];
}

// iOS answers with the old icon until it has set the new one, so the ring goes by the card tapped until then. Main thread only.
static NSInteger asked = NSNotFound;
static NSUInteger asks;

static void setIcon(NSString *icon, NSInteger index) {
    asked = index;
    NSUInteger ask = ++asks;
    [UIApplication.sharedApplication setAlternateIconName:icon completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (ask == asks) asked = NSNotFound; });
        if (!error) return;   // iOS says so itself when it worked
        SGLog(@"app icon: %@ not set: %@", label(icon), SGErrorCode(error));
        // A re-signed install, or a call while the app is not frontmost, can be refused; without
        // a word the row looks broken. The handler can run off the main thread.
        dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"The Icon Did Not Change")
                                                                           message:SGL(@"iOS did not let Spotify change the icon. Open Spotify from the Home Screen, then try again.")
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
            SGPresentDark(alert);
            [SGTopController() presentViewController:alert animated:YES completion:nil];
        });
    }];
}

SGModRow *SGAppIconRow(void) {
    NSArray<NSString *> *names = iconNames();
    if (!names.count || !UIApplication.sharedApplication.supportsAlternateIcons) return nil;
    NSMutableArray<NSString *> *choices = [NSMutableArray arrayWithObject:label(nil)];
    for (NSString *name in names) [choices addObject:label(name)];
    NSString *(^nameAt)(NSInteger) = ^NSString *(NSInteger index) { return index > 0 ? names[(NSUInteger)index - 1] : nil; };
    SGModRow *row = SGPictureRow(@"App icon", choices, ^NSInteger {
        if (asked != NSNotFound) return asked;
        NSString *current = UIApplication.sharedApplication.alternateIconName;
        if (!current) return 0;
        NSUInteger at = [names indexOfObject:current];
        return at == NSNotFound ? -1 : (NSInteger)at + 1;   // no ring for one the IPA no longer carries
    }, ^(NSInteger index) { setIcon(nameAt(index), index); },
       ^UIImage *(NSInteger index, CGSize size) { return picture(nameAt(index), size); });
    row.iconPictures = YES;
    row.slowPicture = YES;   // an IPA can carry dozens
    return SGAppliesAtOnce(row);
}
