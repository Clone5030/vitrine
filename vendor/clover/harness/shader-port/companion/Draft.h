#import <Foundation/Foundation.h>

// Returns a self-contained Workshop package; never extracts paths from the archive.
NSData *CloverDraftPackage(NSData *zip, NSString **problem);
