// The two lines of a song's row on the album and artist pages, as close as a playlist's and Search's.
//
// Spotify draws these pages' rows with another view (RetrievalRowElementUI) that keeps 4 pt between the title and the line
// under it, where a playlist's row has none (9.1.90, 9.2.10). The two stand in a stack in the middle of the row's 48 pt, so
// each moves half the gap and the row keeps its height. By a transform, which Spotify's stack leaves alone. Local Files
// places its rows itself (AlbumLocalRows.m).
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Album.h"

static const CGFloat kSpotifyGap = 4;

%ctor {
    if (!SGRedesignedUI()) return;
    SGRPassView(NSClassFromString(@"_TtCC36CreativeWorkPlatform_RetrievalRowKit21RetrievalRowElementUI9TitleView"), ^(UIView *title) {
        NSArray<UIView *> *lines = title.superview.subviews;
        if (lines.count < 2 || lines[0] != title || SGRAlbumIsLocalTitle(title)) return;
        CGFloat y = lines[1].hidden ? 0 : kSpotifyGap / 2;
        if (title.transform.ty != y) title.transform = CGAffineTransformMakeTranslation(0, y);
        if (lines[1].transform.ty != -y) lines[1].transform = CGAffineTransformMakeTranslation(0, -y);
    });
}
