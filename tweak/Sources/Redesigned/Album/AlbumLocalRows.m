// Album redesign: the rows of a Local Files that comes on the album page's template (AlbumHeader.x), placed as a
// playlist's rows are (Playlist/PlaylistRows.x), so that it and Liked Songs read as one list.
//
// Trees of both pages, 9.2.10 in the simulator, 2026-12-22, a row of 64pt with a title of one line:
//
//                      Liked Songs                 Local Files
//     title            y 12, 22 tall               y 8, 22 tall
//     second line      y 34, 18 tall               y 36, 18 tall
//     its order        badges, artists             "This device only", a dot, badges, artists
//     the dots of ⋯    end at the page margin      7pt short of it
//     cover            rounded by SGRRadiusThumb   Spotify's own corners
//
// The row is a retrieval row: a column of the TitleView and the second line, and in the line the element with "This
// device only", the dot, and a stack that holds the badges and the artists. All of it moves by transforms, which a
// layout of Spotify's stacks leaves alone (AlbumRows.x), and every place is worked out from centers and bounds, which a
// transform does not change, so a second pass finds the same.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Playlist/Playlist.h"
#import "Album.h"

// Between the cover and the text.
static const CGFloat kTextGap = 12;
// What the dots of ⋯ stop short of the page margin by.
static const CGFloat kMoreShift = 7;

static char kPlacedKey, kArtKey, kMoreKey, kLeadKey, kImportKey, kImportGlassKey;

void SGRAlbumMove(UIView *view, CGFloat x, CGFloat y) {
    CGAffineTransform to = CGAffineTransformMakeTranslation(x, y);
    if (!CGAffineTransformEqualToTransform(view.transform, to)) view.transform = to;
}

// Where Spotify laid the view in its superview, whatever this has moved it by.
static CGRect placeOf(UIView *view) {
    CGSize size = view.bounds.size;
    return CGRectMake(view.center.x - size.width / 2, view.center.y - size.height / 2, size.width, size.height);
}

// The room the badges take before the artists, and the gap after them.
static CGFloat leadOf(UIView *artists, BOOL rtl) {
    UIView *stack = artists.superview;
    if (!stack) return 0;
    CGRect place = placeOf(artists);
    return MAX(0, rtl ? stack.bounds.size.width - CGRectGetMaxX(place) : place.origin.x);
}

// The child of `ancestor` that `view` is in, nil when it is not under it.
static UIView *childHolding(UIView *ancestor, UIView *view) {
    while (view && view.superview != ancestor) view = view.superview;
    return view;
}

// The badges to the front of the line, and what was before them over by the room they took. The artists stay.
static void orderLine(UIView *line, UIView *artists, BOOL rtl) {
    UIView *holder = childHolding(line, artists);
    if (!holder) return;
    CGFloat lead = holder.hidden || artists.hidden ? 0 : leadOf(artists, rtl);
    CGRect place = placeOf(holder);
    CGFloat before = rtl ? line.bounds.size.width - CGRectGetMaxX(place) : place.origin.x;
    CGFloat sign = rtl ? -1 : 1;
    for (UIView *v in line.subviews) {
        if (v == holder) continue;
        // The filler after the artists stays as well.
        BOOL first = rtl ? v.center.x > CGRectGetMaxX(place) : v.center.x < place.origin.x;
        SGRAlbumMove(v, first ? sign * lead : 0, 0);
    }
    for (UIView *v in artists.superview.subviews) {
        if (v != artists) SGRAlbumMove(v, lead > 0 ? -sign * before : 0, 0);
    }
}

// The title and the second line with no gap between, the two centered in the row.
static void closeGap(UIView *row, UIView *title, UIView *line, UIView *artists) {
    UIView *column = title.superview;
    UIView *holder = childHolding(line, artists);
    CGFloat text = 0;
    for (UIView *v in line.subviews) {
        if (!v.hidden) text = MAX(text, v.bounds.size.height);
        // The filler after the artists is as tall as the line, which under a title of one line is taller than its text.
        if (v == holder) break;
    }
    if (line.hidden || text <= 0) {
        SGRAlbumMove(title, 0, 0);
        SGRAlbumMove(line, 0, 0);
        return;
    }
    CGFloat height = title.bounds.size.height, scale = MAX(1, row.traitCollection.displayScale);
    CGFloat middle = [row convertPoint:CGPointMake(0, CGRectGetMidY(row.bounds)) toView:column].y;
    CGFloat top = round((middle - (height + text) / 2) * scale) / scale;
    SGRAlbumMove(title, 0, top + height / 2 - title.center.y);
    SGRAlbumMove(line, 0, top + height + text / 2 - line.center.y);
}

BOOL SGRAlbumIsLocalTitle(UIView *title) { return objc_getAssociatedObject(title, &kPlacedKey) != nil; }

CGFloat SGRAlbumPlaceLocalRow(UIView *row, UIView *title, UIView *artists) {
    if (title) objc_setAssociatedObject(title, &kPlacedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL rtl = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    UIView *line = title ? childHolding(title.superview, artists) : nil;
    if (line && line != title) {
        orderLine(line, artists, rtl);
        closeGap(row, title, line, artists);
        objc_setAssociatedObject(artists, &kLeadKey, @(leadOf(artists, rtl)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        // A cell shown again for a file with no artist line.
        for (UIView *v in title.superview.subviews) SGRAlbumMove(v, 0, 0);
    }

    // The element around the button, as the button's own transform is Spotify's to animate a press with.
    UIView *more = SGRFindByIdentifier(row, @"Components.UI.ContextMenuButton*", &kMoreKey).superview;
    if (more) SGRAlbumMove(more, rtl ? -kMoreShift : kMoreShift, 0);

    UIView *art = SGRFindByIdentifier(row, @"Encore.ImageView", &kArtKey);
    if (!art) return 0;
    if (art.layer.cornerRadius != SGRRadiusThumb) {
        art.layer.cornerRadius = SGRRadiusThumb;
        art.layer.cornerCurve = kCACornerCurveContinuous;
        art.clipsToBounds = YES;
    }
    return art.bounds.size.width + kTextGap;
}

BOOL SGRAlbumLocalLineChanged(UIView *artists) {
    NSNumber *was = objc_getAssociatedObject(artists, &kLeadKey);
    if (!was) return NO;   // not a row of Local Files
    [artists.superview layoutIfNeeded];
    BOOL rtl = artists.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    return fabs(was.doubleValue - leadOf(artists, rtl)) > 0.1;
}

// The Import row over the files is an Encore.ListRow with no identifier of its own but its word, which is Spotify's
// language's: its square is told by what it is, a plain view of 48pt with Encore's icon in it, painted #2A2A2A.
BOOL SGRAlbumGlassImport(UICollectionViewCell *cell) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ on = !SGBelowiOS26() && SGHidden(SGRKeyGlassAddButtons); });
    if (!on) return NO;
    [cell.contentView layoutIfNeeded];
    UIView *box = SGFindRemembered(cell, &kImportKey, ^BOOL(UIView *v) {
        // The glass takes the icon's place as the first subview, and the paint is gone by then.
        if (objc_getAssociatedObject(v, &kImportGlassKey)) return YES;
        return [v isMemberOfClass:UIView.class] && fabs(v.bounds.size.width - 48) < 2 && fabs(v.bounds.size.height - 48) < 2
            && v.backgroundColor && SGClassNamed(v.subviews.firstObject.class, @"IconView");
    });
    if (!box) return YES;
    if (box.backgroundColor) box.backgroundColor = nil;
    if (box.layer.cornerRadius != SGRRadiusThumb) {
        box.layer.cornerRadius = SGRRadiusThumb;
        box.layer.cornerCurve = kCACornerCurveContinuous;
    }
    SGRGlassRoundedInside(box, &kImportGlassKey, box.bounds.size, SGRRadiusThumb);
    return YES;
}
