// One font for the whole app (Fonts.x), chosen on the Appearance page under either look, and a font file
// of the user's own as one of the choices (FontImport.m).
#import <UIKit/UIKit.h>

#define SGKeyAppFont @"spotifyglass.font"
// The imported family: its files' names in Application Support/Vitrine/Font, and the family name read from them.
// SGKeyAppFontFile is the single file of an import from before families, moved to the list on first use.
#define SGKeyAppFontFiles @"spotifyglass.font.files"
#define SGKeyAppFontName @"spotifyglass.font.name"
#define SGKeyAppFontFile @"spotifyglass.font.file"
// The family iOS carries that was chosen, by its name ("Avenir Next").
#define SGKeyAppFontFamily @"spotifyglass.font.family"

typedef NS_ENUM(NSInteger, SGAppFont) {
    SGAppFontSpotify,   // the default: Spotify's own, untouched, and San Francisco in the redesign
    SGAppFontSystem,    // San Francisco
    SGAppFontRounded,   // SF Rounded
    SGAppFontSerif,     // New York
    SGAppFontMono,      // SF Mono
    SGAppFontCustom,    // the family imported from Files
    SGAppFontFamily,    // a family iOS carries, named by SGKeyAppFontFamily
    SGAppFontSpotifyMix,   // Spotify's own in the redesign, where the default is San Francisco; natively the default
};

SGAppFont SGAppFontChosen(void);
NSArray<NSString *> *SGAppFontNames(void);   // the five built in, by SGAppFont
NSArray<NSString *> *SGAppFontFamilies(void);   // the families this iPhone has of a fixed few, after the built in ones
// The faces in the imported files, each tied to its file; empty when no file is left.
NSArray<UIFontDescriptor *> *SGCustomFontFaces(void);
// The upright face of normal width nearest the weight, so an italic or a condensed file never stands in for plain text.
UIFontDescriptor *SGFontFaceNearest(NSArray<UIFontDescriptor *> *faces, UIFontWeight weight);
// Makes the imported fonts known by name for this process, for code that makes a font again from its name. A file with a face
// named in taken is left out: Spotify registers its own fonts after this, and ends the app when it finds a name in use.
void SGRegisterCustomFont(NSSet<NSString *> *taken);
// The family name the faces share, or nil when they differ, one has none, or there are none.
NSString *SGFontSingleFamily(NSArray<NSString *> *names);

// The drawing over the Font card's choices (App/SGFontPreview.h): a view as tall as its sizeThatFits: says, which sets
// every line in the font `make` answers for its size and weight.
@protocol SGFontPreview <NSObject>
- (void)showFont:(UIFont *(^)(CGFloat size, BOOL bold))make;
@end

@class SGModSection;
SGModSection *SGAppFontSection(UIView<SGFontPreview> *preview);   // the Font card: a preview over the choices, and the note on a font of your own
