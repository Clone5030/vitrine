// The calls PodcastChapters.m makes of SpotifyMetadata.h, without UIKit; main.m answers the request.
#import <Foundation/Foundation.h>
#import "Shared/SpotifyMetadata/SGExtendedMetadata.h"
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error));
