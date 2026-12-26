// The Search redesign: Spotify's Browse page (the Search tab before anything is typed) kept, with its controllers,
// list and cards, decluttered to the categories on black and restyled from the Kit. No settings of its own. The glass
// search field is the Navbar part's (Redesigned/Navbar/SearchField.x).
//
//     SearchSections.x  an allow list of the page's cells: the category cards stay; the watch feed carousels
//                       (Playlists you can watch, Explore episodes for you), promos and any new kind collapse, and the
//                       cards below move up by the spacing the collapsed ones leave
//     SearchPage.x      the header the way Home has it: a large title, the avatar at the trailing edge, no camera, no
//                       scrim; and the page's layout pass, which measures that spacing
//     SearchCards.x     each category card as Liquid Glass tinted by its own color, at the card radius, giving under a press
//     SearchCovers.x    the covers of the rows and of the carousels' cards at the Kit's radii, an artist's circle left round
//     SearchRecents.x   the cross that removes a recent search, on a glass circle
//     SearchHeader.x    the results page's header (typed and sent with return), iOS < 26: Spotify's grey backing off, a
//                       glass capsule for the field, and the filter chips on glass the way the Library's are
//     SearchFilterGlass.x  the filter chips on glass from iOS 26, in place of Spotify's flat blur
//     SearchResultColor.x  the results page's list washed in the color of its top result's cover (switch "Top result's
//                       color", on until switched off, read at launch)
//     SearchTopCard.x   the first result large, with a Play button, on the page typed into and the results page (switch
//                       "Top result card")
//     SearchResultAlbum.swift  a result's address, picture and album, for the card's Play button, its sharp cover and its
//                       cover that moves (Kit/SGRRestingCovers.h)
//     SearchCompletion.x  the page typed into: Spotify's first suggestion completing the text in the field, the others
//                       as a row of pills (switch "Search completion"). Both switches are on until switched off, read at launch
//
// Every hook installs only while Redesigned UI is on (SGRedesignedUI).
// Threading: main thread only.
#import <UIKit/UIKit.h>

// The page's list (trees/clean/search/01.txt:24).
extern NSString *const SGRSearchListIdentifier;
// The row of filter chips (Songs, Videos, Artists...) in the results header.
#define SGRSearchFiltersIdentifier @"Components.UI.FiltersView"
// The results page's list.
#define SGRSearchResultsIdentifier @"search.results"

// SearchSections.x: measures how far the cards sit below the top of the list because of the sections collapsed above
// them, and moves every cell of the list up by that much. Cheap to call on every layout pass of the page.
void SGRSearchCloseGap(UICollectionView *list);
void SGRSearchSetHostedHeaderGap(UICollectionView *list, CGFloat height);

// Original Browse header camera/Spotify Codes action; optional in Redesigned, off by default.
#define SGRKeySearchSpotifyCodes @"spotifyglass.redesign.search.spotifyCodes"
@class SGModRow;
SGModRow *SGRSearchCodesRow(void);

// SearchResultColor.x: the results page takes the color of its top result.
#define SGRKeySearchResultColor @"spotifyglass.redesign.search.resultColor"
SGModRow *SGRSearchResultColorRow(void);
// Washes the page typed into with the top result's color, nil for none; does nothing with the color switch off.
void SGRSearchWashTyped(UICollectionView *list, UIColor *color);

// SearchTopCard.x: the first result, large.
#define SGRKeySearchTopCard @"spotifyglass.redesign.search.topCard"
SGModRow *SGRSearchTopCardRow(void);
// Whether a list cell shows a suggestion, and whether a list is the one of the page typed into.
BOOL SGRSearchIsSuggestionRow(UICollectionViewCell *cell);
BOOL SGRSearchIsTypedList(UIView *list);

// SearchCompletion.x: the text typed, completed.
#define SGRKeySearchCompletion @"spotifyglass.redesign.search.completion"
SGModRow *SGRSearchCompletionRow(void);
