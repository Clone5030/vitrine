// Vitrine DJ's song match: a file the listener may download, with which the DJ puts the songs of a request or a radio
// that go together best first (SGDJMatch.h). One of two, 500,000 or 1,093,603 songs. Without one, or for songs that are not in it, the
// DJ picks as it does otherwise.
//
// Both files score alike. In a blind test of 145 sets (2026-12-23), counted in songs of five that fit: 123 requests
// went from 4.19 to 4.56 with either; 22 radios of artists from 3.09 to 3.59 with 500,000 songs and to 3.34 with all, no
// real difference between the two. So the card shows no meter.
#import <Foundation/Foundation.h>
@class SGModSection;

// `done` with the songs in order (SGDJNearest), or with nil at once when song match is off or has no file, and later when
// the file knows too few of them. `waits`: the listener asked and waits. Main queue.
void SGDJMatch(NSArray<NSString *> *songs, BOOL waits, void (^done)(NSArray<NSString *> *nearest));
// The switch, and the card of the two files under it.
NSArray<SGModSection *> *SGDJMatchSettingsSections(void);
