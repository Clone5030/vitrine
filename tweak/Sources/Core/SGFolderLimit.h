// A folder of saved files kept under a number of bytes: past it, the files used longest ago go. A file was used when it
// was written or, where its reader says so (SGFileUsed), read, whichever came last. Foundation only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// `spare` keeps a file whatever its age, one that plays or is being written, and is asked just before it would go. Off main.
void SGFolderTrim(NSURL *folder, unsigned long long limit, BOOL (^_Nullable spare)(NSURL *file));
// iOS does not keep the date a file was last read. The date it was written stays as it is.
void SGFileUsed(NSURL *file);

NS_ASSUME_NONNULL_END
