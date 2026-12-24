// What Apple Music's catalog said, kept in Caches/Vitrine/Catalog so that a page opened before has it at once after a
// relaunch and offline: an artist's logo, what is said of an album, or that there is none. A property list an answer,
// named by a hash of its key, 20 MB in all. SGMotionCatalog.m decides what is saved. A podcast episode's SponsorBlock
// segments are kept here too (SGSponsorBlockAPI.m). Foundation only, for the harness (harness/catalog).
#import <Foundation/Foundation.h>

// NSData or a property list's NSDictionary; nil for "there is none", which must be the catalog's own answer.
void SGCatalogSave(NSString *key, id value);
// `parse` makes the answer of what was saved, off the main queue; nil from it is a damaged file, which goes. `done` runs on
// the main queue, with found NO when nothing is saved or it is older than `life` (a week for "there is none").
void SGCatalogRead(NSString *key, NSTimeInterval life, id (^parse)(id value), void (^done)(id value, BOOL found));
