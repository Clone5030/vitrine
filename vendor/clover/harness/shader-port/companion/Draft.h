#import <Foundation/Foundation.h>

// Returns a self-contained Workshop package; never extracts paths from the archive.
NSData *CloverDraftPackage(NSData *zip, NSString **problem);

// Calls visit for every file in the archive with a safe relative path, macOS's own extras left out. read unpacks that
// file and answers nil when it is damaged or encrypted. NO: not a whole ZIP.
BOOL CloverZipEntries(NSData *zip, void (^visit)(NSString *name, NSUInteger size, NSData *(^read)(void)));
