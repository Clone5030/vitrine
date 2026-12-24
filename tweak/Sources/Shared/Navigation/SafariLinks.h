// The Safari extension that opens open.spotify.com links here (extension/SafariLinks), and its settings page.
#import <UIKit/UIKit.h>

BOOL SGSafariLinksInstalled(void);   // the extension is an extra of the build, and signing tools can take it out
// On or Off as Safari has it, nil below iOS 26.2 and until Safari answered. Asking brings a new answer for the next time.
NSString *SGSafariLinksSummary(void);
UIViewController *SGSafariLinksPage(void);
