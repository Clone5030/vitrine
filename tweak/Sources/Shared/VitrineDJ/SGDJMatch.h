// Song match: which of some songs go together best, by a file of numbers for the most common ones (harness/vitrine-dj/song_match.py
// makes it from Embeat's Track2Vec). Nothing about the songs leaves the phone. Foundation and zlib only, so the Mac
// harness builds it as the tweak does.
//
// The file, all little-endian: "VSM1", the number of songs, 64, the step (float), the middle of all songs (64
// floats), then 68 columns of one byte a song, each a length and that many bytes, packed with deflate unless the length is
// the number of songs. The first four are the gaps between the songs' sorted hashes, low byte first; a hash is the
// first four bytes of the SHA-256 of a song's id. The others are the song's 64 numbers, in steps from the middle.
#import <Foundation/Foundation.h>

// Fewer songs than this in the file say too little about where the middle is.
enum { SGDJMatchMinimum = 8 };

// `songs`, spotify:track: addresses, with the nearest to their common middle first. The middle is taken twice, the
// second time without the quarter farthest from it. A song not in the file goes in the middle of the order. Nil when the
// file has fewer than SGDJMatchMinimum of them or cannot be read. Unpacks the file as it goes, 7 to 14 ms on a Mac, and
// keeps the numbers of `songs` alone. Any thread but main.
NSArray<NSString *> *SGDJNearest(NSData *file, NSArray<NSString *> *songs);
