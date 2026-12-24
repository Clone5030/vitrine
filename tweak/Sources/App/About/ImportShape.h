#import <Foundation/Foundation.h>

// Whether an imported value is of the kind its key holds, down to what is in a list, and of the kind
// stored now (`current`, nil when unset). The hooks send boolValue to what they find at launch, so a list there would
// crash Spotify before the reset row could be reached.
BOOL SGImportFits(NSString *key, id value, id current);
