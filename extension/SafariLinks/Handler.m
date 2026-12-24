// The extension is its web files (web/). Safari needs a class to load it by, and nothing ever sends it a message.
#import <Foundation/Foundation.h>

@interface SGSafariLinksHandler : NSObject <NSExtensionRequestHandling>
@end

@implementation SGSafariLinksHandler
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {
    [context completeRequestReturningItems:nil completionHandler:nil];
}
@end
